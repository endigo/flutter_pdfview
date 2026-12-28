import {TurboModuleRegistry, type TurboModule} from 'react-native';

export interface Spec extends TurboModule {
  read(source: string, page: number, password: string, hasPassword: boolean,
       operation: string, width: number): Promise<string>;
}

export default TurboModuleRegistry.getEnforcing<Spec>('NativePdfText');
