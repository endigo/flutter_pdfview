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
  {source, colorMode, nightMode, initialPage = 0, page, password, backgroundColor, style, onLoad, onPageChanged, onError,
    enableSelection = true, enableCopy = true, onTextSelectionChanged, onSearchResultChanged,
    onTap, onLoadProgress, onPasswordRequired, onPressLink, enableDoubleTapZoom = true, ...props},
  ref,
) {
  const system = useColorScheme();
  const dark = colorMode === 'system' ? system === 'dark' : colorMode ? colorMode === 'dark' : !!nightMode;
  const view = useRef<React.ComponentRef<typeof NativePdfView>>(null);
  const encoded = useMemo(() => encodeSource(source), [source]);
  const [retry, setRetry] = useState<{document: string; original?: string; password: string}>();
  const secret = retry?.document === encoded && retry.original === password ? retry.password : password;
  useLayoutEffect(() => setRetry(undefined), [encoded, password]);
  const requests = useRef(new Requests()).current;
  useLayoutEffect(() => () => requests.cancel(), [requests, encoded, secret]);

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
  }, encoded, secret);

  const followLink = useCallback(async (link: PdfDestination) => {
    const version = requests.version;
    if (await onPressLink?.(link) === false || version !== requests.version || !view.current) return;
    if (link.page != null && validPage(link.page)) {
      if (link.target) Commands.goToPoint(view.current, link.page, link.target[0], link.target[1]);
      else Commands.setPage(view.current, link.page);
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
      if (value === secret) onPasswordRequired?.({incorrect: true});
      else setRetry({document: encoded, original: password, password: value});
    },
    setPage(value) {
      if (view.current) Commands.setPage(view.current, value);
    },
    setZoom(value) {
      if (view.current && Number.isFinite(value)) Commands.setZoom(view.current, value);
    },
    goToPoint({page: index, x, y}) {
      if (view.current) Commands.goToPoint(view.current, index, x, y);
    },
    getOutline: () => query<PdfOutline[]>('outline'),
    getPageLinks: index => query<PdfLink[]>('links', index),
    followLink,
  }), [dark, text.methods, followLink, query, encoded, password, secret, onPasswordRequired]);

  async function tap(point: PdfPoint) {
    text.methods.clearSelection();
    onTap?.(point);
    try {
      const link = linkAt(await query<PdfLink[]>('links', point.page), point);
      if (link) await followLink(link);
    } catch (error) {
      const problem = error as PdfError;
      if (problem.code !== 'cancelled') onError?.({code: problem.code ?? 'link', message: problem.message});
    }
  }

  return (
    <NativePdfView
      {...props}
      ref={view}
      source={encoded}
      dark={dark}
      disableSelection={!enableSelection}
      highlights={text.highlights}
      activeMatch={text.current}
      handles={text.handles}
      onPdfSelect={e => void text.gesture(e.nativeEvent)}
      requestedPage={page ?? initialPage}
      disableDoubleTapZoom={!enableDoubleTapZoom}
      password={secret ?? ''}
      hasPassword={secret != null}
      style={[{backgroundColor: dark ? '#23262b' : '#e5e7eb'}, style, backgroundColor != null && {backgroundColor}]}
      onPdfLoad={e => {text.count.current = e.nativeEvent.pageCount; onLoad?.(e.nativeEvent);}}
      onPdfPageChanged={e => onPageChanged?.(e.nativeEvent)}
      onPdfProgress={({nativeEvent: e}) => onLoadProgress?.({
        loaded: e.loaded, total: e.total < 0 ? null : e.total, status: e.status as PdfProgress['status'],
      })}
      onPdfError={({nativeEvent: error}) => {
        if (onPasswordRequired && (error.code === 'passwordMissing' || error.code === 'passwordIncorrect')) {
          onPasswordRequired({incorrect: error.code === 'passwordIncorrect'});
        } else onError?.(error);
      }}
      onPdfResult={e => requests.receive(e.nativeEvent)}
      onPdfTap={e => void tap(e.nativeEvent)}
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
