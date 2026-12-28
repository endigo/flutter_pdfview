import React, {forwardRef, useCallback, useImperativeHandle, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {Linking, useColorScheme, type ColorValue, type ViewProps} from 'react-native';
import NativePdfView, {Commands} from './RNEnginePdfViewNativeComponent';
import {useText, type TextMethods, type TextProps} from './useText';
import type {PdfTextPage} from './text';
import {encodeSource, type PdfSource} from './source';
import NativePdfText from './NativePdfText';
import {
  failure, linkAt, Requests, validPage,
  type PdfDestination, type PdfError, type PdfLink, type PdfOutline, type PdfPoint,
} from './reader';

export type {PdfDestination, PdfError, PdfLink, PdfOutline, PdfPoint, PdfRect} from './reader';

export type {PdfSelection, PdfSearchOptions, PdfSearchResult, PdfTextPage} from './text';
export type {PdfSource} from './source';
export type PdfProgress = {
  loaded: number;
  total: number | null;
  status: 'downloading' | 'downloaded' | 'validated' | 'offline';
};

export type PdfImage = {uri: string; width: number; height: number};
export type PdfRenderOptions = {width?: number; dark?: boolean};

export interface PdfViewProps extends ViewProps, TextProps {
  source: PdfSource;
  onLoadProgress?: (event: PdfProgress) => void;
  onPasswordRequired?: (event: {incorrect: boolean}) => void;
  page?: number;
  initialPage?: number;
  nightMode?: boolean;
  colorMode?: 'light' | 'dark' | 'system';
  horizontal?: boolean;
  enablePaging?: boolean;
  rtl?: boolean;
  fitPolicy?: 'width' | 'height' | 'page';
  spacing?: number;
  minZoom?: number;
  maxZoom?: number;
  enableDoubleTapZoom?: boolean;
  password?: string;
  backgroundColor?: ColorValue;
  onLoad?: (event: {pageCount: number}) => void;
  onPageChanged?: (event: {page: number}) => void;
  onError?: (event: PdfError) => void;
  onTap?: (event: PdfPoint) => void;
  onPressLink?: (link: PdfDestination) => boolean | void | Promise<boolean | void>;
}

export interface PdfViewRef extends TextMethods {
  renderPage(page: number, options?: PdfRenderOptions): Promise<PdfImage>;
  unlock(password: string): void;
  setPage(page: number): void;
  setZoom(zoom: number): void;
  goToPoint(point: PdfPoint): void;
  getOutline(): Promise<PdfOutline[]>;
  getPageLinks(page: number): Promise<PdfLink[]>;
  followLink(destination: PdfDestination): Promise<void>;
}

export const PdfView = forwardRef<PdfViewRef, PdfViewProps>(function PdfView(
  {source, colorMode, nightMode, initialPage = 0, page, password, minZoom, maxZoom, backgroundColor, style, onLoad, onPageChanged, onError,
    enableSelection = true, enableCopy = true, onTextSelectionChanged, onSearchResultChanged,
    onTap, onLoadProgress, onPasswordRequired, onPressLink, enableDoubleTapZoom = true, ...props},
  ref,
) {
  const system = useColorScheme();
  const dark = colorMode === 'system' ? system === 'dark' : colorMode ? colorMode === 'dark' : !!nightMode;
  const view = useRef<React.ComponentRef<typeof NativePdfView>>(null);
  const encoded = useMemo(() => encodeSource(source), [source]);
  const first = {encoded, original: password, secret: password, requestedPage: page ?? initialPage};
  const [attempt, setAttempt] = useState({...first, version: 1});
  const {secret, version} = attempt;
  if (attempt.encoded !== encoded) {
    setAttempt({...first, version: version + 1});
  } else if (attempt.original !== password) {
    setAttempt({...attempt, original: password, secret: password, version: version + 1});
  }
  const current = useRef(version);
  const passwordError = useRef<PdfError | null>(null);
  useLayoutEffect(() => {
    if (current.current === version) return;
    current.current = version;
    passwordError.current = null;
  }, [version]);
  const previous = useRef({page, encoded});
  useLayoutEffect(() => {
    if (previous.current.encoded === encoded && previous.current.page !== page && page != null && view.current) {
      Commands.setPage(view.current, page);
    }
    previous.current = {page, encoded};
  }, [page, encoded]);

  const active = (event: {sourceVersion: number}) =>
    event.sourceVersion === version && version === current.current;

  const requests = useRef(new Requests()).current;
  useLayoutEffect(() => () => requests.cancel(), [requests, version]);

  const query = useCallback(<T,>(operation: string, index = 0, width = 0) => {
    return requests.read<T>(id => {
      if (!validPage(index)) throw failure('argument', 'Invalid page index');
      if (!view.current) throw failure('notReady', 'Reader unmounted');
      Commands.query(view.current, id, operation, index, width);
    });
  }, [requests]);

  const text = useText({
    enableSelection, enableCopy, onTextSelectionChanged, onSearchResultChanged, onError,
    load: index => query<PdfTextPage>('text', index),
    show: point => {
      if (view.current) Commands.goToPoint(view.current, point.page, point.x, point.y);
    },
    copy: value => {
      if (view.current) Commands.copyText(view.current, value);
    },
  }, version);

  const report = useCallback((error: PdfError) => {
    if (error.code === 'passwordMissing' || error.code === 'passwordIncorrect') {
      passwordError.current = error;
      if (onPasswordRequired) return onPasswordRequired({incorrect: error.code === 'passwordIncorrect'});
    }
    onError?.(error);
  }, [onError, onPasswordRequired]);

  const followLink = useCallback(async (link: PdfDestination) => {
    const version = requests.version;
    if (await onPressLink?.(link) === false || version !== requests.version || !view.current) return;
    if (link.page != null && validPage(link.page)) {
      if (link.target && link.target.every(Number.isFinite)) {
        Commands.goToPoint(view.current, link.page, link.target[0], link.target[1]);
      } else Commands.setPage(view.current, link.page);
    } else if (link.uri && /^https?:\/\//i.test(link.uri)) {
      try {
        await Linking.openURL(link.uri);
      } catch {
        throw failure('link', 'Could not open the web address');
      }
    }
  }, [onPressLink, requests]);

  useImperativeHandle(ref, () => ({
    ...text.methods,
    renderPage: (index, options = {}) => {
      const width = options.width ?? 240;
      if (!validWidth(width)) return Promise.reject(failure('argument', 'Invalid image width'));
      return query<PdfImage>((options.dark ?? dark) ? 'darkImage' : 'image', index, width);
    },
    unlock(value) {
      if (text.count.current || version !== current.current) return;
      if (value === secret) {
        if (passwordError.current) report(passwordError.current);
      } else {
        setAttempt(open => open.version === version ? {...open, secret: value, version: version + 1} : open);
      }
    },
    setPage(value) {
      if (view.current) Commands.setPage(view.current, value);
    },
    setZoom(value) {
      if (view.current && Number.isFinite(value)) Commands.setZoom(view.current, value);
    },
    goToPoint({page: index, x, y}) {
      if (view.current && validPage(index) && Number.isFinite(x) && Number.isFinite(y)) {
        Commands.goToPoint(view.current, index, x, y);
      }
    },
    getOutline: () => query<PdfOutline[]>('outline'),
    getPageLinks: index => query<PdfLink[]>('links', index),
    followLink,
  }), [dark, text.methods, text.count, followLink, query, secret, version, report]);

  async function tap(point: PdfPoint) {
    const tappedVersion = requests.version;
    text.methods.clearSelection();
    onTap?.(point);
    try {
      const link = linkAt(await query<PdfLink[]>('links', point.page), point);
      if (link && requests.version === tappedVersion) await followLink(link);
    } catch (error) {
      const problem = error as PdfError;
      if (requests.version === tappedVersion && problem.code !== 'cancelled') {
        onError?.({code: problem.code ?? 'link', message: problem.message});
      }
    }
  }

  return (
    <NativePdfView
      {...props}
      ref={view}
      source={encoded}
      sourceVersion={version}
      minZoom={Number.isFinite(minZoom) ? minZoom : 1}
      maxZoom={Number.isFinite(maxZoom) ? maxZoom : 4}
      dark={dark}
      disableSelection={!enableSelection}
      highlights={text.highlights}
      activeMatch={text.current}
      handles={text.handles}
      onPdfSelect={({nativeEvent: e}) => { if (active(e)) void text.gesture(e); }}
      requestedPage={attempt.requestedPage}
      disableDoubleTapZoom={!enableDoubleTapZoom}
      password={secret ?? ''}
      hasPassword={secret != null}
      style={[{backgroundColor: dark ? '#23262b' : '#e5e7eb'}, style, backgroundColor != null && {backgroundColor}]}
      onPdfLoad={({nativeEvent: e}) => {
        if (!active(e)) return;
        passwordError.current = null;
        text.count.current = e.pageCount;
        onLoad?.({pageCount: e.pageCount});
      }}
      onPdfPageChanged={({nativeEvent: e}) => {
        if (!active(e)) return;
        const index = e.page;
        // Fabric can recreate the native view when Activity reveals the same reader.
        setAttempt(open => open.version === version && open.requestedPage !== index
          ? {...open, requestedPage: index} : open);
        onPageChanged?.({page: index});
      }}
      onPdfProgress={({nativeEvent: e}) => {
        if (active(e)) onLoadProgress?.({
          loaded: e.loaded, total: e.total < 0 ? null : e.total, status: e.status as PdfProgress['status'],
        });
      }}
      onPdfError={({nativeEvent: e}) => { if (active(e)) report({code: e.code, message: e.message}); }}
      onPdfResult={e => requests.receive(e.nativeEvent)}
      onPdfTap={({nativeEvent: e}) => { if (active(e)) void tap({page: e.page, x: e.x, y: e.y}); }}
    />
  );
});

function validWidth(width: number) {
  return Number.isInteger(width) && width > 0 && width <= 2048;
}

async function read(source: PdfSource, page: number, password: string | undefined, operation: string, width = 0) {
  if (!validPage(page)) return Promise.reject(failure('argument', 'Invalid page index'));
  if (!NativePdfText) throw failure('notReady', 'Native PDF module is unavailable');
  return NativePdfText.read(encodeSource(source), page, password ?? '', password != null, operation, width);
}

export function getPageText(source: PdfSource, page: number, password?: string): Promise<string> {
  return read(source, page, password, 'plain');
}

export async function getPageTextWithPositions(source: PdfSource, page: number, password?: string): Promise<PdfTextPage> {
  return JSON.parse(await read(source, page, password, 'text'));
}

export async function renderPage(source: PdfSource, page: number,
  {width = 240, dark = false, password}: PdfRenderOptions & {password?: string} = {}): Promise<PdfImage> {
  if (!validWidth(width)) throw failure('argument', 'Invalid image width');
  return JSON.parse(await read(source, page, password, dark ? 'darkImage' : 'image', width));
}
