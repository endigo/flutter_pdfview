import React, {forwardRef, useImperativeHandle, useRef} from 'react';
import type {ColorValue, ViewProps} from 'react-native';
import NativePdfView, {Commands} from './RNEnginePdfViewNativeComponent';
import NativePdfText from './NativePdfText';

export interface PdfViewProps extends ViewProps {
  source: string;
  page?: number;
  spacing?: number;
  minZoom?: number;
  maxZoom?: number;
  password?: string;
  backgroundColor?: ColorValue;
  onLoad?: (event: {pageCount: number}) => void;
  onPageChanged?: (event: {page: number}) => void;
  onError?: (event: {code: string; message: string}) => void;
  onTap?: (event: {page: number; x: number; y: number}) => void;
}

export interface PdfViewRef {
  setPage(page: number): void;
  setZoom(zoom: number): void;
}

export const PdfView = forwardRef<PdfViewRef, PdfViewProps>(function PdfView(
  {page = 0, password, backgroundColor, style, onLoad, onPageChanged, onError, onTap, ...props},
  ref,
) {
  const view = useRef<React.ComponentRef<typeof NativePdfView>>(null);
  useImperativeHandle(ref, () => ({
    setPage(value) {
      if (view.current) Commands.setPage(view.current, value);
    },
    setZoom(value) {
      if (view.current) Commands.setZoom(view.current, value);
    },
  }), []);

  return (
    <NativePdfView
      {...props}
      ref={view}
      requestedPage={page}
      password={password ?? ''}
      hasPassword={password != null}
      style={[{backgroundColor: '#e5e7eb'}, style, backgroundColor != null && {backgroundColor}]}
      onPdfLoad={e => onLoad?.(e.nativeEvent)}
      onPdfPageChanged={e => onPageChanged?.(e.nativeEvent)}
      onPdfError={e => onError?.(e.nativeEvent)}
      onPdfTap={e => onTap?.(e.nativeEvent)}
    />
  );
});

export function getPageText(source: string, page: number): Promise<string> {
  if (!Number.isSafeInteger(page) || page < 0 || page > 0x7fffffff) {
    return Promise.reject(Object.assign(new RangeError('Invalid page index'), {code: 'argument'}));
  }
  return NativePdfText.getPageText(source, page);
}
