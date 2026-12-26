import {TurboModuleRegistry, type TurboModule} from 'react-native';

export interface Spec extends TurboModule {
  getPageText(source: string, page: number): Promise<string>;
}

export default TurboModuleRegistry.getEnforcing<Spec>('NativePdfText');
