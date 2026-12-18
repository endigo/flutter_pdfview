// Widget tests for the showcase. The native viewer is mocked: platform view
// creation succeeds and every per-view call answers like a viewer with a text
// layer, so the Flutter side of each screen can be driven here. The real
// viewers are covered by integration_test/.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview_example/src/playground_screen.dart';
import 'package:flutter_pdfview_example/src/reader_screen.dart';
import 'package:flutter_pdfview_example/src/showcase_screen.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<int> viewIds = <int>[];
  final List<MethodCall> viewCalls = <MethodCall>[];

  setUp(() {
    viewIds.clear();
    viewCalls.clear();
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (MethodCall call) async {
      if (call.method != 'create') {
        return null;
      }
      final int id = (call.arguments as Map<Object?, Object?>)['id']! as int;
      viewIds.add(id);
      messenger.setMockMethodCallHandler(MethodChannel('plugins.endigo.io/pdfview_$id'), (
        MethodCall call,
      ) async {
        viewCalls.add(call);
        return switch (call.method) {
          'isTextLayerSupported' => true,
          'searchText' => <Object?>[],
          'getScale' => 1.0,
          'setPage' || 'setScale' => true,
          _ => null,
        };
      });
      return 0;
    });
  });

  tearDown(() {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final int id in viewIds) {
      messenger.setMockMethodCallHandler(MethodChannel('plugins.endigo.io/pdfview_$id'), null);
    }
  });

  final TargetPlatformVariant iOS = TargetPlatformVariant.only(TargetPlatform.iOS);

  group('reader', () {
    Future<void> pumpReader(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ReaderScreen(
            title: 'Doc',
            source: PdfSource.asset('assets/demo-text.pdf'),
            searchHint: 'searchable',
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('after render: page count, slider, zoom and search', (WidgetTester tester) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();

      expect(find.text('Page 1 of 3'), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.byTooltip('Zoom in'), findsOneWidget);

      // The mocked viewer has a text layer, so search is available.
      await tester.tap(find.byTooltip('Find in document'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'searchable'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(viewCalls.where((MethodCall c) => c.method == 'searchText'), hasLength(1));
    }, variant: iOS);

    testWidgets('choosing the current fit keeps the document and its controls', (
      WidgetTester tester,
    ) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Fit width'));
      await tester.pumpAndSettle();

      expect(viewIds, hasLength(1), reason: 'the same fit must not recreate the view');
      expect(find.byType(Slider), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }, variant: iOS);

    testWidgets('go to page rejects pages out of range', (WidgetTester tester) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();

      await tester.tap(find.text('1 / 3'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '9');
      await tester.tap(find.text('Go'));
      await tester.pump();
      expect(find.text('Enter a page from 1 to 3'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '2');
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      final MethodCall setPage = viewCalls.lastWhere((MethodCall c) => c.method == 'setPage');
      expect((setPage.arguments as Map<Object?, Object?>)['page'], 1);
    }, variant: iOS);
  });

  group('reader showcases', () {
    Future<void> open(
      WidgetTester tester,
      ReaderShowcase demo, {
      int pages = 4,
      bool reducedMotion = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reducedMotion),
            child: ShowcaseScreen(demo: demo),
          ),
        ),
      );
      await tester.pump();
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': pages});
      await tester.pumpAndSettle();
    }

    testWidgets('play advances, pause holds, and tapping restores the controls', (
      WidgetTester tester,
    ) async {
      await open(tester, ReaderShowcase.motion);
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 6100));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 1);
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(seconds: 7));
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 1);
      await tester.tap(find.byTooltip('Hide controls'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play').hitTestable(), findsNothing);
      await tester.tap(find.byType(PageView));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play').hitTestable(), findsOneWidget);
    }, variant: iOS);

    testWidgets('right swipe advances the Arabic PDF, picker jumps and arrows respect bounds', (
      WidgetTester tester,
    ) async {
      await open(tester, ReaderShowcase.rtl);
      expect(Directionality.of(tester.element(find.byType(PageView))), TextDirection.rtl);
      expect(
        tester.getCenter(find.byTooltip('الصفحة التالية')).dx,
        lessThan(tester.getCenter(find.byTooltip('الصفحة السابقة')).dx),
      );
      expect(tester.widget<IconButton>(_iconButton('الصفحة السابقة')).onPressed, isNull);
      await tester.drag(find.byType(PageView), const Offset(590, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 1);
      await tester.tap(find.byTooltip('اختر الصفحة'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('1')).dx, greaterThan(tester.getCenter(find.text('2')).dx));
      await tester.tap(find.text('5'));
      await tester.pumpAndSettle();
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 4);
      expect(tester.widget<IconButton>(_iconButton('الصفحة التالية')).onPressed, isNull);
      await tester.tap(find.byTooltip('الصفحة السابقة'));
      await tester.pumpAndSettle();
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 3);
    }, variant: iOS);

    testWidgets('preview seeks only on release and bookmarks survive page changes', (
      WidgetTester tester,
    ) async {
      await open(tester, ReaderShowcase.controls, pages: 5, reducedMotion: true);
      await tester.tap(find.byTooltip('Bookmark page'));
      await tester.pumpAndSettle();
      final Slider slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(2);
      await tester.pump();
      expect(find.text('3 / 5'), findsOneWidget);
      expect(viewCalls.where((MethodCall c) => c.method == 'setPage'), isEmpty);
      slider.onChangeEnd!(2);
      await tester.pumpAndSettle();
      final MethodCall call = viewCalls.lastWhere((MethodCall c) => c.method == 'setPage');
      expect(call.arguments, <String, Object?>{'page': 2, 'withAnimation': false});
      await _nativeCallback(tester, viewIds.single, 'onPageChanged', <String, Object?>{
        'page': 2,
        'total': 5,
      });
      await tester.pump();
      await tester.tap(find.byTooltip('Choose a page'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.bookmark), findsOneWidget);
      await tester.tap(find.byIcon(Icons.bookmark));
      await tester.pumpAndSettle();
      expect(
        viewCalls.lastWhere((MethodCall c) => c.method == 'setPage').arguments,
        <String, Object?>{'page': 0, 'withAnimation': false},
      );
      expect(viewIds, hasLength(1));
    }, variant: iOS);

    testWidgets('one page disables navigation and controls fit a narrow phone', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await open(tester, ReaderShowcase.controls, pages: 1);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(tester.widget<IconButton>(_iconButton('Next page')).onPressed, isNull);
      expect(tester.takeException(), isNull);
    }, variant: iOS);
  });

  group('playground', () {
    testWidgets('going back to the default background recreates the view', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();

      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Black'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Black'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Native view created 1×'), findsOneWidget, reason: 'a color is live');

      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Default'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Default'));
      await tester.pump();
      await tester.pump();
      // Clearing backgroundColor at runtime would keep black on screen.
      expect(find.text('Native view created 2×'), findsOneWidget);
    }, variant: iOS);

    testWidgets('creation-time options recreate the view', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();

      await tester.scrollUntilVisible(
        find.widgetWithText(ChoiceChip, 'BOTH'),
        100,
        // The options list, not the tab view or the chips around it.
        scrollable: find
            .descendant(
              of: find.byKey(const Key('playground-options')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'BOTH'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'BOTH'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Native view created 2×'), findsOneWidget);
    }, variant: iOS);
  });
}

/// Delivers a callback from the mocked native view to Dart.
Future<void> _nativeCallback(
  WidgetTester tester,
  int viewId,
  String method,
  Map<String, Object?> arguments,
) async {
  final ByteData message = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, arguments),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'plugins.endigo.io/pdfview_$viewId',
    message,
    (_) {},
  );
}

Finder _iconButton(String tooltip) =>
    find.byWidgetPredicate((Widget widget) => widget is IconButton && widget.tooltip == tooltip);
