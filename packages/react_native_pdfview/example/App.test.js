const React = require('react');
const {act, create} = require('react-test-renderer');

const mockQuery = jest.fn();
jest.mock('react-native', () => ({
  codegenNativeComponent: name => name,
  codegenNativeCommands: () => ({query: mockQuery}),
  useColorScheme: () => 'light',
  TurboModuleRegistry: {get: () => null, getEnforcing: () => ({})},
  Platform: {OS: 'ios'}, StyleSheet: {create: styles => styles},
  ActivityIndicator: 'Spinner', Pressable: 'Button', ScrollView: 'Scroll', StatusBar: 'Status',
  Text: 'Text', TextInput: 'TextInput', View: 'View',
}));
jest.mock('react-native-safe-area-context', () => ({SafeAreaProvider: 'Provider', SafeAreaView: 'SafeArea'}));
const App = require('./App').default;

global.IS_REACT_ACT_ENVIRONMENT = true;
let tree;
beforeEach(() => {
  act(() => { tree = create(React.createElement(App), {createNodeMock: () => ({})}); });
});
afterEach(() => {
  act(() => tree.unmount());
  jest.clearAllMocks();
});

function press(id) {
  act(() => { tree.root.findByProps({testID: id}).props.onPress(); });
}

function start(action) {
  press('tab-More');
  press(action === 'Show boxes' ? 'demo-Positions' : 'demo-Outline');
  const pdf = tree.root.findByType('RNEnginePdfView').props;
  if (action === 'Load') act(() => pdf.onPdfLoad({nativeEvent: {sourceVersion: pdf.sourceVersion, pageCount: 6}}));
  else press('action-' + action);
  const [, requestId, operation] = mockQuery.mock.lastCall;
  expect(operation).toBe(action === 'Show boxes' ? 'text' : 'outline');
  return (code) => pdf.onPdfResult({nativeEvent: {requestId, code, message: 'Query failed'}});
}

test.each(['Load', 'List', 'Show boxes'])('%s reports errors and ignores cancellation', async action => {
  const cancel = start(action);
  await act(async () => cancel('cancelled'));
  expect(tree.root.findAllByProps({testID: 'error'})).toHaveLength(0);
  const fail = start(action);
  await act(async () => fail('file'));
  expect(tree.root.findByProps({testID: 'error'}).props.children).toContain('Query failed');
  start(action);
  press('tab-Text');
  await new Promise(setImmediate);
});
