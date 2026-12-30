const React = require('react');
const {act, create} = require('react-test-renderer');

const mockCommands = {query: jest.fn(), goToPoint: jest.fn(), setPage: jest.fn(), copyText: jest.fn()};
jest.mock('react-native', () => ({
  codegenNativeComponent: name => name,
  codegenNativeCommands: () => mockCommands,
  useColorScheme: () => 'light',
  TurboModuleRegistry: {get: () => null, getEnforcing: () => ({})},
}));
const {PdfView} = require('@endigo/react-native-pdfview');

global.IS_REACT_ACT_ENVIRONMENT = true;
let tree;
afterEach(() => {
  act(() => tree.unmount());
  jest.clearAllMocks();
});

function mount(props = {}) {
  const ref = React.createRef();
  function update(change, mode = 'visible') {
    props = {...props, ...change};
    const reader = React.createElement(PdfView, {source: 'a.pdf', ...props, ref});
    const element = React.createElement(React.Activity, {mode}, reader);
    act(() => {
      if (tree) tree.update(element);
      else tree = create(element, {createNodeMock: () => ({})});
    });
  }
  tree = null;
  update({});
  const native = () => tree.root.findByType('RNEnginePdfView').props;
  function send(event, data) {
    native()['onPdf' + event]({nativeEvent: {sourceVersion: native().sourceVersion, ...data}});
  }
  function answer() {
    const requestId = mockCommands.query.mock.lastCall[1];
    const value = JSON.stringify({text: 'A B', boxes: [0,0,10,12, 10,0,20,12, 20,0,30,12]});
    send('Result', {requestId, value});
  }
  return {ref, native, update, send, answer};
}

test('non-finite points and zoom bounds never reach Fabric', () => {
  const {ref, native} = mount({minZoom: NaN, maxZoom: Infinity});
  for (const x of [NaN, Infinity, -Infinity]) {
    ref.current.goToPoint({page: 0, x, y: 5});
    ref.current.goToPoint({page: 0, x: 5, y: x});
  }
  expect(mockCommands.goToPoint).not.toHaveBeenCalled();
  expect([native().minZoom, native().maxZoom]).toEqual([1, 4]);
});

test('initial page is sampled on open, page changes issue one command', () => {
  const {native, update} = mount({initialPage: 2});
  expect(native().requestedPage).toBe(2);
  update({page: 2});
  update({page: 2});
  update({page: 4});
  update({page: undefined, initialPage: 7});
  expect(mockCommands.setPage.mock.calls.map(call => call[1])).toEqual([2, 4]);
  expect(native().requestedPage).toBe(2);
  update({source: 'b.pdf'});
  expect(native().requestedPage).toBe(7);
});

test('password errors repeat until unlock succeeds', () => {
  const onError = jest.fn();
  const {ref, send, update} = mount({onError, password: 'wrong'});
  send('Error', {code: 'passwordIncorrect', message: 'Incorrect password'});
  act(() => ref.current.unlock('wrong'));
  expect(onError).toHaveBeenCalledTimes(2);
  const onPasswordRequired = jest.fn();
  update({onPasswordRequired});
  act(() => ref.current.unlock('wrong'));
  expect(onPasswordRequired).toHaveBeenCalledTimes(1);
  act(() => ref.current.unlock('correct'));
  send('Load', {pageCount: 2});
  act(() => ref.current.unlock('correct'));
  expect(onPasswordRequired).toHaveBeenCalledTimes(1);
});

test('late events from previous sources and passwords are ignored, even after A-B-A', async () => {
  const callback = jest.fn();
  const {ref, send, update, native} = mount({onLoad: callback, onError: callback,
    onLoadProgress: callback, onPageChanged: callback, onTap: callback});
  const first = native();
  const sourceVersion = first.sourceVersion;
  update({source: 'b.pdf'});
  update({source: 'a.pdf'});
  for (const event of ['Load', 'Error', 'Progress', 'PageChanged', 'Tap', 'Select']) {
    send(event, {sourceVersion, pageCount: 3, action: 'word'});
  }
  first.onPdfLoad({nativeEvent: {sourceVersion, pageCount: 5}});
  expect(mockCommands.query).not.toHaveBeenCalled();
  expect(callback).not.toHaveBeenCalled();
  await expect(ref.current.searchText('A')).rejects.toMatchObject({code: 'notReady'});
  const before = native().sourceVersion;
  update({password: 'retry'});
  send('Load', {sourceVersion: before, pageCount: 1});
  send('Load', {pageCount: 2});
  expect(callback.mock.calls).toEqual([[{pageCount: 2}]]);
});

test('dragging across the page boundary keeps both handles', async () => {
  const selected = jest.fn();
  const {native, send, answer} = mount({onTextSelectionChanged: selected});
  await act(async () => {
    send('Select', {action: 'word', x: 5, y: 6, page: 0});
    answer();
  });
  const handles = native().handles;
  expect(handles).toBeTruthy();
  act(() => send('Select', {action: 'end', x: 5, y: 6, page: 1}));
  expect(native().handles).toBe(handles);
  expect(selected).toHaveBeenCalledTimes(1);
});

test.each([{source: 'b.pdf'}, {password: 'new'}])('notify once when clearing marks for %o', async change => {
  const search = jest.fn(), select = jest.fn();
  const {ref, send, answer, update} = mount({onSearchResultChanged: search, onTextSelectionChanged: select});
  send('Load', {pageCount: 1});
  await act(async () => {
    const finding = ref.current.searchText('A');
    answer();
    await finding;
    send('Select', {action: 'word', x: 5, y: 6, page: 0});
    answer();
  });
  update(change);
  update({source: 'c.pdf'});
  expect(search).toHaveBeenCalledTimes(2);
  expect(search).toHaveBeenLastCalledWith({matches: [], current: -1, truncated: false});
  expect(select).toHaveBeenCalledTimes(2);
  expect(select).toHaveBeenLastCalledWith(null);
});

test('Activity delivers a hidden load and keeps search ready across reveals', async () => {
  const onLoad = jest.fn();
  const {ref, send, update, answer, native} = mount({onLoad});
  update({}, 'hidden');
  expect(ref.current).toBeNull();
  send('Load', {pageCount: 1});
  update({});
  expect(onLoad).toHaveBeenCalledWith({pageCount: 1});
  await act(async () => {
    const finding = ref.current.searchText('A');
    answer();
    expect((await finding).matches).toHaveLength(1);
  });
  const marks = native().highlights;
  update({}, 'hidden');
  update({});
  expect(native().highlights).toBe(marks);
  await act(async () => {
    const finding = ref.current.searchText('B');
    answer();
    expect((await finding).matches).toHaveLength(1);
  });
});

test('Activity preserves a load completed before hiding', async () => {
  const {ref, update, send} = mount();
  send('Load', {pageCount: 1});
  update({}, 'hidden');
  update({});
  await act(async () => {
    await expect(ref.current.searchText('')).resolves.toMatchObject({matches: []});
  });
});

test('Activity delivers hidden errors and remembers a failed password on reveal', () => {
  const onError = jest.fn(), onPasswordRequired = jest.fn();
  const {ref, send, update} = mount({password: 'wrong', onError, onPasswordRequired});
  update({}, 'hidden');
  send('Error', {code: 'passwordIncorrect', message: 'Incorrect password'});
  update({});
  act(() => ref.current.unlock('wrong'));
  expect(onPasswordRequired.mock.calls).toEqual([[{incorrect: true}], [{incorrect: true}]]);
  update({source: 'b.pdf'});
  act(() => ref.current.unlock('wrong'));
  expect(onPasswordRequired).toHaveBeenCalledTimes(2);
  update({}, 'hidden');
  send('Error', {code: 'file', message: 'Missing'});
  update({});
  expect(onError).toHaveBeenCalledWith({code: 'file', message: 'Missing'});
});

test('a password-only retry keeps the initial target and honors newer page commands', () => {
  const {native, ref, update, send} = mount({initialPage: 2});
  update({page: 3});
  ref.current.goToPoint({page: 4, x: 100, y: 250});
  send('Error', {code: 'passwordMissing', message: 'Password required'});
  act(() => ref.current.unlock('wrong'));
  expect(native().requestedPage).toBe(2);
  expect(mockCommands.goToPoint.mock.calls.map(call => call.slice(1))).toEqual([[4, 100, 250]]);
  expect(mockCommands.setPage.mock.calls.map(call => call[1])).toEqual([3]);
  update({password: 'new', initialPage: 7, page: 5});
  expect(native().requestedPage).toBe(2);
  expect(mockCommands.setPage.mock.calls.map(call => call[1])).toEqual([3, 5]);
  update({source: 'b.pdf', page: undefined});
  expect(native().requestedPage).toBe(7);
});

test('a native view recreated by Activity starts at the last reported page', () => {
  const {send, native, update} = mount({initialPage: 1});
  send('Load', {pageCount: 4});
  act(() => send('PageChanged', {page: 3}));
  update({}, 'hidden');
  update({});
  expect(native().requestedPage).toBe(3);
  expect(mockCommands.setPage).not.toHaveBeenCalled();
  update({source: 'b.pdf'});
  expect(native().requestedPage).toBe(1);
});

test('a resolved link reply is ignored if the document changes before navigation', async () => {
  const onPressLink = jest.fn();
  const {send, update} = mount({onPressLink});
  function tapLink() {
    send('Tap', {page: 0, x: 5, y: 6});
    const requestId = mockCommands.query.mock.lastCall[1];
    send('Result', {requestId, value: JSON.stringify([{page: 2, rect: [0, 0, 10, 10]}])});
  }
  tapLink();
  update({source: 'b.pdf'});
  await act(async () => {});
  expect(onPressLink).not.toHaveBeenCalled();
  expect(mockCommands.setPage).not.toHaveBeenCalled();
  await act(async () => tapLink());
  expect(onPressLink).toHaveBeenCalledTimes(1);
  expect(mockCommands.setPage.mock.lastCall[1]).toBe(2);
});

test('reset listeners see neither a selection to copy nor a match to visit', async () => {
  const search = jest.fn(), select = jest.fn();
  const {ref, send, answer, update} = mount({onSearchResultChanged: search, onTextSelectionChanged: select});
  send('Load', {pageCount: 1});
  await act(async () => {
    const finding = ref.current.searchText('A');
    answer();
    await finding;
    send('Select', {action: 'word', x: 5, y: 6, page: 0});
    answer();
  });
  const reader = ref.current;
  mockCommands.goToPoint.mockClear();
  search.mockImplementationOnce(() => reader.copySelection());
  select.mockImplementationOnce(() => [reader.copySelection(), reader.nextMatch().matches.length]);
  update({source: 'b.pdf'});
  expect(search.mock.results[1].value).toBe(false);
  expect(select.mock.results[1].value).toEqual([false, 0]);
  expect(mockCommands.copyText).not.toHaveBeenCalled();
  expect(mockCommands.goToPoint).not.toHaveBeenCalled();
});
