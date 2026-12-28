import React, {forwardRef, useCallback, useImperativeHandle, useLayoutEffect, useRef} from 'react';
import {Linking, type ColorValue, type ViewProps} from 'react-native';
import NativePdfView, {Commands} from './RNEnginePdfViewNativeComponent';
import NativePdfText from './NativePdfText';
import {
  failure, linkAt, Requests, validPage,
  type PdfDestination, type PdfError, type PdfLink, type PdfOutline, type PdfPoint,
} from './reader';

export type {PdfDestination, PdfError, PdfLink, PdfOutline, PdfPoint, PdfRect} from './reader';

export interface PdfViewProps extends ViewProps {
  source: string;
  page?: number;
  initialPage?: number;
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

export interface PdfViewRef {
  setPage(page: number): void;
  setZoom(zoom: number): void;
  goToPoint(point: PdfPoint): void;
  getOutline(): Promise<PdfOutline[]>;
  getPageLinks(page: number): Promise<PdfLink[]>;
  followLink(destination: PdfDestination): Promise<void>;
}

export const PdfView = forwardRef<PdfViewRef, PdfViewProps>(function PdfView(
  {source, initialPage = 0, page, password, backgroundColor, style, onLoad, onPageChanged, onError,
    onTap, onPressLink, enableDoubleTapZoom = true, ...props},
  ref,
) {
  const view = useRef<React.ComponentRef<typeof NativePdfView>>(null);
  const requests = useRef(new Requests()).current;
  useLayoutEffect(() => () => requests.cancel(), [requests, source, password]);

  const query = useCallback(<T,>(operation: string, index = 0, width = 0) => {
    return requests.read<T>(id => {
      if (!validPage(index)) throw failure('argument', 'Invalid page index');
      if (!view.current) throw failure('notReady', 'Reader unmounted');
      Commands.query(view.current, id, operation, index, width);
    });
  }, [requests]);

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
  }), [followLink, query]);

  async function tap(point: PdfPoint) {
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
      source={source}
      requestedPage={page ?? initialPage}
      disableDoubleTapZoom={!enableDoubleTapZoom}
      password={password ?? ''}
      hasPassword={password != null}
      style={[{backgroundColor: '#e5e7eb'}, style, backgroundColor != null && {backgroundColor}]}
      onPdfLoad={e => onLoad?.(e.nativeEvent)}
      onPdfPageChanged={e => onPageChanged?.(e.nativeEvent)}
      onPdfError={e => onError?.(e.nativeEvent)}
      onPdfResult={e => requests.receive(e.nativeEvent)}
      onPdfTap={e => void tap(e.nativeEvent)}
    />
  );
});

export function getPageText(source: string, page: number): Promise<string> {
  if (!validPage(page)) return Promise.reject(failure('argument', 'Invalid page index'));
  return NativePdfText.getPageText(source, page);
}
