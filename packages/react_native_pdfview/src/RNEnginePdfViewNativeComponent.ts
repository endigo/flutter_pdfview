import type {CodegenTypes, HostComponent, ViewProps} from 'react-native';
import {codegenNativeCommands, codegenNativeComponent} from 'react-native';

type Loaded = Readonly<{pageCount: CodegenTypes.Int32}>;
type Changed = Readonly<{page: CodegenTypes.Int32}>;
type Failure = Readonly<{code: string; message: string}>;
type Tap = Readonly<{
  page: CodegenTypes.Int32;
  x: CodegenTypes.Double;
  y: CodegenTypes.Double;
}>;

export interface NativeProps extends ViewProps {
  source: string;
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
  supportedCommands: ['setPage', 'setZoom', 'query', 'goToPoint'],
});

export default codegenNativeComponent<NativeProps>(
  'RNEnginePdfView',
) as HostComponent<NativeProps>;
