import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';

const int _viewId = 7001;
const String _channelName = 'plugins.endigo.io/pdfview_$_viewId';
const MethodChannel _channel = MethodChannel(_channelName);
const StandardMethodCodec _codec = StandardMethodCodec();

/// Installs (or clears, when [handler] is null) the mock platform side of the
/// controller's per-view method channel.
void _mock(Future<Object?>? Function(MethodCall call)? handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    _channel,
    handler,
  );
}

/// Pushes [call] into Dart the way the native side does.
Future<void> _emit(MethodCall call, {String channel = _channelName}) {
  return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    channel,
    _codec.encodeMethodCall(call),
    (ByteData? _) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capabilities distinguish AndroidX and older PDFium even without outlines', (
    WidgetTester tester,
  ) async {
    final PDFViewController controller = PDFViewController.test(
      _viewId,
      const PDFView(filePath: 'a'),
    );
    addTearDown(() {
      controller.dispose();
      _mock(null);
    });
    bool legacy = false;
    _mock((MethodCall call) async {
      if (call.method == 'getLayoutFeatures') {
        if (legacy) throw MissingPluginException();
        return <String>['doublePage', 'futureFeature'];
      }
      if (call.method == 'viewToPage') return legacy ? throw MissingPluginException() : null;
      return call.method == 'isTextLayerSupported' && !legacy;
    });
    final PdfCapabilities modern = await controller.getCapabilities();
    expect(modern.supportsSearch && modern.supportsSelection, isTrue);
    expect(modern.supportsOutline, isFalse);
    expect(modern.supportsDoublePage, isTrue);
    expect(modern.supportsHorizontalPaging, isFalse);
    expect(modern.supportsRtl, isFalse);
    expect(modern.supportsPagePositions, isTrue);
    legacy = true;
    final PdfCapabilities pdfium = await controller.getCapabilities();
    expect(pdfium.supportsSearch, isFalse);
    expect(pdfium.supportsOutline, isFalse);
    expect(pdfium.supportsDoublePage, isFalse);
    expect(pdfium.supportsHorizontalPaging, isTrue);
    expect(pdfium.supportsPagePositions, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  group('places in the view and on a page', () {
    const PdfPagePosition place = PdfPagePosition(pageIndex: 1, position: Offset(3, 4));
    late PDFViewController controller;

    setUp(() => controller = PDFViewController.test(_viewId, const PDFView(filePath: 'a')));
    tearDown(() {
      _mock(null);
      controller.dispose();
    });

    test('convert both ways', () async {
      _mock(
        (MethodCall call) async => call.method == 'viewToPage'
            ? <String, Object?>{'page': 1, 'x': 3.0, 'y': 4.0}
            : <String, Object?>{'x': 5.0, 'y': 6.0},
      );
      expect(await controller.isPagePositionSupported(), isTrue);
      expect(await controller.viewToPage(const Offset(5, 6)), place);
      expect(await controller.pageToView(place), const Offset(5, 6));
    });

    test('are unsupported by an engine that does not know them', () async {
      expect(await controller.isPagePositionSupported(), isFalse);
      await expectLater(controller.viewToPage(Offset.zero), throwsUnsupportedError);
      await expectLater(controller.pageToView(place), throwsUnsupportedError);
    });

    test('are supported by a viewer that has no document yet', () async {
      _mock((_) async => throw PlatformException(code: 'INVALID_STATE'));
      expect(await controller.isPagePositionSupported(), isTrue);
    });
  });

  group('PDFViewController deadlock regression', () {
    late PDFViewController controller;

    setUp(() {
      controller = PDFViewController.test(_viewId, const PDFView(filePath: 'test.pdf'));
    });

    tearDown(() {
      _mock(null);
      controller.dispose();
    });

    test('a failing setScale still releases the guard', () async {
      _mock((MethodCall call) async {
        throw PlatformException(code: 'boom', message: 'native failure');
      });

      await expectLater(controller.setScale(2), throwsA(isA<PlatformException>()));

      final List<String> after = <String>[];
      _mock((MethodCall call) async {
        after.add(call.method);
        return call.method == 'getScale' ? 3.0 : true;
      });

      expect(await controller.setScale(3).timeout(const Duration(seconds: 2)), isTrue);
      expect(await controller.getScale().timeout(const Duration(seconds: 2)), 3.0);
      expect(after, <String>['setScale', 'getScale']);
    });
  });

  group('PDFViewController call serialization', () {
    late PDFViewController controller;

    setUp(() {
      controller = PDFViewController.test(_viewId, const PDFView(filePath: 'test.pdf'));
    });

    tearDown(() {
      _mock(null);
      controller.dispose();
    });

    test('a second setPosition only reaches the platform after the first settles', () async {
      final List<String> order = <String>[];
      final Completer<void> gate = Completer<void>();
      int calls = 0;

      _mock((MethodCall call) async {
        if (call.method != 'setPosition') {
          return null;
        }
        calls += 1;
        final int index = calls;
        order.add('platform:$index');
        if (index == 1) {
          await gate.future;
        }
        return true;
      });

      final Future<bool> first = controller.setPosition(const Offset(1, 1));
      final Future<bool> second = controller.setPosition(const Offset(2, 2));

      await pumpEventQueue();
      expect(order, <String>['platform:1'], reason: 'the second call must wait');

      order.add('gate-released');
      gate.complete();

      expect(await first.timeout(const Duration(seconds: 2)), isTrue);
      expect(await second.timeout(const Duration(seconds: 2)), isTrue);
      expect(order, <String>['platform:1', 'gate-released', 'platform:2']);
    });
  });

  group('PDFViewController native callbacks', () {
    late List<String> events;
    late PDFView view;
    late PDFViewController controller;

    setUp(() {
      events = <String>[];
      view = PDFView(
        filePath: 'test.pdf',
        onRender: (int? pages) => events.add('onRender($pages)'),
        onPageChanged: (int? page, int? total) => events.add('onPageChanged($page,$total)'),
        onError: (dynamic error) => events.add('onError($error)'),
        onPageError: (int? page, dynamic error) => events.add('onPageError($page,$error)'),
        onLinkHandler: (String? uri) => events.add('onLinkHandler($uri)'),
        onLoadComplete: (int? pages) => events.add('onLoadComplete($pages)'),
        onDraw: (double x, double y, double scale) => events.add('onDraw($x,$y,$scale)'),
        onTap: () => events.add('onTap'),
        onPageTap: (int page, Offset position) => events.add('onPageTap($page,$position)'),
      );
      controller = PDFViewController.test(_viewId, view);
    });

    tearDown(() {
      controller.dispose();
    });

    test('onRender receives the page count', () async {
      await _emit(const MethodCall('onRender', <String, Object?>{'pages': 7}));
      expect(events, <String>['onRender(7)']);
    });

    test('onPageChanged receives page and total', () async {
      await _emit(const MethodCall('onPageChanged', <String, Object?>{'page': 3, 'total': 9}));
      expect(events, <String>['onPageChanged(3,9)']);
    });

    test('onError receives the error payload', () async {
      await _emit(const MethodCall('onError', <String, Object?>{'error': 'cannot open'}));
      expect(events, <String>['onError(cannot open)']);
    });

    test('onPageError receives page and error', () async {
      await _emit(
        const MethodCall('onPageError', <String, Object?>{'page': 4, 'error': 'bad page'}),
      );
      expect(events, <String>['onPageError(4,bad page)']);
    });

    test('onLinkHandler receives a bare string argument', () async {
      await _emit(const MethodCall('onLinkHandler', 'https://example.com'));
      expect(events, <String>['onLinkHandler(https://example.com)']);
    });

    test('onLoadComplete receives the page count', () async {
      await _emit(const MethodCall('onLoadComplete', <String, Object?>{'pages': 11}));
      expect(events, <String>['onLoadComplete(11)']);
    });

    test('onDraw receives offsets and scale', () async {
      await _emit(
        const MethodCall('onDraw', <String, Object?>{
          'pdfXOffset': 1.5,
          'pdfYOffset': 2.5,
          'pdfScale': 3.5,
        }),
      );
      expect(events, <String>['onDraw(1.5,2.5,3.5)']);
    });

    test('onPageTap receives the page and the place on it', () async {
      await _emit(
        const MethodCall('onPageTap', <String, Object?>{'page': 2, 'x': 10.5, 'y': 20.0}),
      );
      expect(events, <String>['onPageTap(2,Offset(10.5, 20.0))']);
    });

    test('onTap is delivered with null arguments', () async {
      await _emit(const MethodCall('onTap'));
      expect(events, <String>['onTap']);
    });
  });

  group('outline', () {
    test('reads the outline from the native view', () async {
      _mock(
        (MethodCall call) async => switch (call.method) {
          'isOutlineSupported' => true,
          'getOutline' => <Object?>[
            <String, Object?>{'title': 'One', 'pageIndex': 1, 'children': <Object?>[]},
          ],
          _ => null,
        },
      );
      final PDFViewController controller = PDFViewController.test(
        _viewId,
        const PDFView(filePath: 'test.pdf'),
      );
      addTearDown(() {
        controller.dispose();
        _mock(null);
      });
      expect(await controller.isOutlineSupported(), isTrue);
      expect(await controller.getOutline(), const <PdfOutlineEntry>[
        PdfOutlineEntry(title: 'One', pageIndex: 1),
      ]);
    });

    testWidgets('a platform from before outlines is unsupported', (WidgetTester tester) async {
      final FlutterPdfViewPlatform initial = FlutterPdfViewPlatform.instance;
      FlutterPdfViewPlatform.instance = _PlatformWithoutOutline();
      addTearDown(() => FlutterPdfViewPlatform.instance = initial);
      PDFViewController? controller;
      await tester.pumpWidget(
        PDFView(filePath: 'test.pdf', onViewCreated: (PDFViewController c) => controller = c),
      );
      await tester.pumpAndSettle();
      expect(await controller!.isOutlineSupported(), isFalse);
      await expectLater(controller!.getOutline(), throwsUnsupportedError);
      expect(await controller!.getFitScale(), 1, reason: 'no fitted scale of its own');
    });
  });
}

class _PlatformWithoutOutline extends FlutterPdfViewPlatform {
  @override
  Widget buildView({
    Key? key,
    required PdfViewCreationParams creationParams,
    required PdfViewCallbacks callbacks,
    required void Function(PdfViewPlatformController controller) onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
    TextDirection layoutDirection = TextDirection.ltr,
  }) {
    onPlatformViewCreated(_ControllerWithoutOutline());
    return SizedBox(key: key);
  }
}

class _ControllerWithoutOutline implements PdfViewPlatformController {
  @override
  void dispose() {}

  @override
  void updateCallbacks(PdfViewCallbacks callbacks) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
