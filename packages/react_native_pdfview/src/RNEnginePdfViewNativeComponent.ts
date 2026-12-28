import type {CodegenTypes, HostComponent, ViewProps} from 'react-native';
import {codegenNativeCommands, codegenNativeComponent} from 'react-native';

type Loaded = Readonly<{sourceVersion: CodegenTypes.Int32; pageCount: CodegenTypes.Int32}>;
type Changed = Readonly<{sourceVersion: CodegenTypes.Int32; page: CodegenTypes.Int32}>;
type Failure = Readonly<{sourceVersion: CodegenTypes.Int32; code: string; message: string}>;
type Tap = Readonly<{
  sourceVersion: CodegenTypes.Int32;
  page: CodegenTypes.Int32;
  x: CodegenTypes.Double;
  y: CodegenTypes.Double;
}>;

export interface NativeProps extends ViewProps {
  source: string;
  sourceVersion: CodegenTypes.Int32;
  highlights?: string;
  handles?: string;
  activeMatch?: CodegenTypes.WithDefault<CodegenTypes.Int32, -1>;
  disableSelection?: boolean;
  onPdfSelect?: CodegenTypes.DirectEventHandler<Readonly<{
    sourceVersion: CodegenTypes.Int32;
    action: string;
    page: CodegenTypes.Int32;
    x: CodegenTypes.Double;
    y: CodegenTypes.Double;
  }>>;
  dark?: boolean;
  horizontal?: boolean;
  enablePaging?: boolean;
  rtl?: boolean;
  fitPolicy?: string;
  disableDoubleTapZoom?: boolean;
  onPdfResult?: CodegenTypes.DirectEventHandler<Readonly<{
    requestId: CodegenTypes.Int32;
    value: string;
    code: string;
    message: string;
  }>>;
  requestedPage?: CodegenTypes.WithDefault<CodegenTypes.Int32, 0>;
  spacing?: CodegenTypes.WithDefault<CodegenTypes.Float, 8>;
  minZoom?: CodegenTypes.WithDefault<CodegenTypes.Float, 1>;
  maxZoom?: CodegenTypes.WithDefault<CodegenTypes.Float, 4>;
  password?: string;
  hasPassword?: boolean;
  onPdfProgress?: CodegenTypes.DirectEventHandler<Readonly<{
    sourceVersion: CodegenTypes.Int32;
    loaded: CodegenTypes.Double;
    total: CodegenTypes.Double;
    status: string;
  }>>;
  onPdfLoad?: CodegenTypes.DirectEventHandler<Loaded>;
  onPdfPageChanged?: CodegenTypes.DirectEventHandler<Changed>;
  onPdfError?: CodegenTypes.DirectEventHandler<Failure>;
  onPdfTap?: CodegenTypes.DirectEventHandler<Tap>;
}

interface NativeCommands {
  copyText: (viewRef: React.ElementRef<HostComponent<NativeProps>>, text: string) => void;
  query: (
    viewRef: React.ElementRef<HostComponent<NativeProps>>,
    requestId: CodegenTypes.Int32,
    operation: string,
    page: CodegenTypes.Int32,
    width: CodegenTypes.Int32,
  ) => void;
  goToPoint: (
    viewRef: React.ElementRef<HostComponent<NativeProps>>,
    page: CodegenTypes.Int32,
    x: CodegenTypes.Float,
    y: CodegenTypes.Float,
  ) => void;
  setPage: (
    viewRef: React.ElementRef<HostComponent<NativeProps>>,
    page: CodegenTypes.Int32,
  ) => void;
  setZoom: (
    viewRef: React.ElementRef<HostComponent<NativeProps>>,
    zoom: CodegenTypes.Float,
  ) => void;
}

export const Commands = codegenNativeCommands<NativeCommands>({
  supportedCommands: ['setPage', 'setZoom', 'query', 'goToPoint', 'copyText'],
});

export default codegenNativeComponent<NativeProps>(
  'RNEnginePdfView',
) as HostComponent<NativeProps>;
