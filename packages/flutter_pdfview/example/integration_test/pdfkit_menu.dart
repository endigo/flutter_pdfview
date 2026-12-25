import 'dart:convert';
import 'dart:ffi';

typedef _Id = Pointer<Void>;
typedef _Text = Pointer<Uint8>;

/// The menu of selected text of the PDFKit viewer on screen.
///
/// A test cannot touch a native view, so this selects text and builds the menu
/// through the Objective-C runtime. That works because Flutter runs Dart on the
/// main thread of iOS.
class PdfKitMenu {
  PdfKitMenu._(this._view);

  /// Finds the viewer. Throws a [StateError] when there is none.
  factory PdfKitMenu.find() {
    final List<_Id> views = _list(
      _send(_send(_class('UIApplication'), 'sharedApplication'), 'windows'),
    );
    while (views.isNotEmpty) {
      final _Id view = views.removeLast();
      if (_string(_classNameOf(view)).contains('FPVPDFView')) return PdfKitMenu._(view);
      views.addAll(_list(_send(view, 'subviews')));
    }
    throw StateError('No PDFKit viewer is on screen.');
  }

  final _Id _view;

  void select({required int page, required int start, required int length}) {
    final _Id pdfPage = _sendInt(_send(_view, 'document'), _selector('pageAtIndex:'), page);
    final _Range range = Struct.create<_Range>()
      ..location = start
      ..length = length;
    final _Id selection = _sendRange(pdfPage, _selector('selectionForRange:'), range);
    _sendId(_view, _selector('setCurrentSelection:'), selection);
  }

  List<String> actionTitles() => <String>[
    for (final _Id action in _actions())
      _string(_send(_send(action, 'title'), 'UTF8String').cast()),
  ];

  void choose(int index) =>
      _sendTwoIds(_actions()[index], _selector('performWithSender:target:'), nullptr, nullptr);

  List<_Id> _actions() {
    _insertedMenu = nullptr;
    _sendId(_view, _selector('buildMenuWithBuilder:'), _builder);
    return _insertedMenu == nullptr ? <_Id>[] : _list(_send(_insertedMenu, 'children'));
  }
}

final class _Range extends Struct {
  @UnsignedLong()
  external int location;
  @UnsignedLong()
  external int length;
}

final DynamicLibrary _process = DynamicLibrary.process();

final _Id Function(_Text) _getClass = _process
    .lookupFunction<_Id Function(_Text), _Id Function(_Text)>('objc_getClass');
final _Id Function(_Text) _registerName = _process
    .lookupFunction<_Id Function(_Text), _Id Function(_Text)>('sel_registerName');
final _Text Function(_Id) _classNameOf = _process
    .lookupFunction<_Text Function(_Id), _Text Function(_Id)>('object_getClassName');
final _Id Function(int) _malloc = _process.lookupFunction<_Id Function(Size), _Id Function(int)>(
  'malloc',
);

final Pointer<NativeType> _msgSend = _process.lookup('objc_msgSend');
final _Id Function(_Id, _Id) _sendNothing = _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id)>>()
    .asFunction();
final _Id Function(_Id, _Id, int) _sendInt = _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id, Long)>>()
    .asFunction();
final _Id Function(_Id, _Id, _Id) _sendId = _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id, _Id)>>()
    .asFunction();
final _Id Function(_Id, _Id, _Id, _Id) _sendTwoIds = _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id, _Id, _Id)>>()
    .asFunction();
final _Id Function(_Id, _Id, _Range) _sendRange = _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id, _Range)>>()
    .asFunction();

_Id _send(_Id receiver, String message) => _sendNothing(receiver, _selector(message));

_Id _class(String name) => _getClass(_cString(name));

_Id _selector(String name) => _registerName(_cString(name));

List<_Id> _list(_Id array) => <_Id>[
  for (int i = 0; i < _send(array, 'count').address; i++)
    _sendInt(array, _selector('objectAtIndex:'), i),
];

/// Never freed: a test makes few of them.
_Text _cString(String text) {
  final List<int> bytes = <int>[...utf8.encode(text), 0];
  final _Text copy = _malloc(bytes.length).cast();
  copy.asTypedList(bytes.length).setAll(0, bytes);
  return copy;
}

String _string(_Text text) {
  int length = 0;
  while (text[length] != 0) {
    length++;
  }
  return utf8.decode(text.asTypedList(length));
}

_Id _insertedMenu = nullptr;

/// A UIMenuBuilder that keeps the menu put after the standard edit menu, and
/// ignores the rest.
final _Id _builder = () {
  final _Id Function(_Id, _Text, int) allocateClass = _process
      .lookupFunction<_Id Function(_Id, _Text, Size), _Id Function(_Id, _Text, int)>(
        'objc_allocateClassPair',
      );
  final void Function(_Id) registerClass = _process
      .lookupFunction<Void Function(_Id), void Function(_Id)>('objc_registerClassPair');
  final bool Function(_Id, _Id, Pointer<NativeType>, _Text) addMethod = _process
      .lookupFunction<
        Bool Function(_Id, _Id, Pointer<NativeType>, _Text),
        bool Function(_Id, _Id, Pointer<NativeType>, _Text)
      >('class_addMethod');

  _Id ignore(_Id self, _Id selector, _Id first, _Id second) => nullptr;
  _Id contextSystem(_Id self, _Id selector) => _send(_class('UIMenuSystem'), 'contextSystem');
  _Id keep(_Id self, _Id selector, _Id menu, _Id sibling) => _insertedMenu = _send(menu, 'retain');

  final _Id type = allocateClass(_class('NSObject'), _cString('MenuBuilderOfTest'), 0);
  void implement(String selector, Pointer<NativeType> body) =>
      addMethod(type, _selector(selector), body, _cString('@@:@@'));
  final Pointer<NativeType> ignored = NativeCallable<_Id Function(_Id, _Id, _Id, _Id)>.isolateLocal(
    ignore,
  ).nativeFunction;
  for (final String selector in <String>[
    'menuForIdentifier:',
    'actionForIdentifier:',
    'commandForAction:propertyList:',
    'replaceMenuForIdentifier:withMenu:',
    'replaceChildrenOfMenuForIdentifier:fromChildrenBlock:',
    'insertSiblingMenu:beforeMenuForIdentifier:',
    'insertChildMenu:atStartOfMenuForIdentifier:',
    'insertChildMenu:atEndOfMenuForIdentifier:',
    'removeMenuForIdentifier:',
  ]) {
    implement(selector, ignored);
  }
  implement(
    'system',
    NativeCallable<_Id Function(_Id, _Id)>.isolateLocal(contextSystem).nativeFunction,
  );
  implement(
    'insertSiblingMenu:afterMenuForIdentifier:',
    NativeCallable<_Id Function(_Id, _Id, _Id, _Id)>.isolateLocal(keep).nativeFunction,
  );
  registerClass(type);
  return _send(type, 'new');
}();
