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
  requestedPage?: CodegenTypes.WithDefault<CodegenTypes.Int32, 0>;
  spacing?: CodegenTypes.WithDefault<CodegenTypes.Float, 8>;
  minZoom?: CodegenTypes.WithDefault<CodegenTypes.Float, 1>;
  maxZoom?: CodegenTypes.WithDefault<CodegenTypes.Float, 4>;
  password?: string;
  hasPassword?: boolean;
  onPdfLoad?: CodegenTypes.DirectEventHandler<Loaded>;
  onPdfPageChanged?: CodegenTypes.DirectEventHandler<Changed>;
  onPdfError?: CodegenTypes.DirectEventHandler<Failure>;
  onPdfTap?: CodegenTypes.DirectEventHandler<Tap>;
}

interface NativeCommands {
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
  supportedCommands: ['setPage', 'setZoom'],
});

export default codegenNativeComponent<NativeProps>(
  'RNEnginePdfView',
) as HostComponent<NativeProps>;
