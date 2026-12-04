// Widget tests for the showcase. The native viewer is mocked: platform view
// creation succeeds and every per-view call answers like a viewer with a text
// layer, so the Flutter side of each screen can be driven here. The real
// viewers are covered by integration_test/.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview_example/main.dart';
import 'package:flutter_pdfview_example/src/playground_screen.dart';
import 'package:flutter_pdfview_example/src/reader_screen.dart';
import 'package:flutter_pdfview_example/src/sources_screen.dart';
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

  group('home', () {
    testWidgets('lists every feature', (WidgetTester tester) async {
      await tester.pumpWidget(const MyApp());

      expect(find.text('flutter_pdfview'), findsOneWidget);
      for (final String title in <String>[
        'Reader',
        'Open from anywhere',
        'Searchable text',
        'Password-protected',
        'Document with links',
        'Landscape pages',
        'Broken file',
      ]) {
        await tester.scrollUntilVisible(find.text(title), 100);
        expect(find.text(title), findsOneWidget, reason: title);
      }
      await tester.scrollUntilVisible(find.text('Playground'), 100);
      expect(find.text('Playground'), findsOneWidget);
    });

    testWidgets('theme toggle cycles system → light → dark → system', (WidgetTester tester) async {
      await tester.pumpWidget(const MyApp());

      for (final String next in <String>['light', 'dark', 'system']) {
        await tester.tap(
          find.byWidgetPredicate(
            (Widget w) => w is IconButton && (w.tooltip ?? '').startsWith('Theme: '),
          ),
        );
        await tester.pump();
        expect(find.byTooltip('Theme: $next'), findsOneWidget);
      }
    });

    testWidgets('opens the reader', (WidgetTester tester) async {
      await tester.pumpWidget(const MyApp());
      await tester.tap(find.text('Reader'));
      // The reader's loading spinner never settles; pump past the transition.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.text('Reading guide'), findsOneWidget);
    }, variant: iOS);
  });

  group('sources', () {
    testWidgets('shows each source with its code', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SourcesScreen()));

      for (final String code in <String>[
        "PDFView(source: PdfSource.asset('assets/demo.pdf'))",
        'PDFView(source: PdfSource.file(file.path))',
        'PDFView(source: PdfSource.uri(pickedUri))',
        'PDFView(source: PdfSource.bytes(bytes))',
      ]) {
        await tester.scrollUntilVisible(
          find.text(code),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text(code), findsOneWidget);
      }
    });

    testWidgets('rejects a URL without a scheme', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: SourcesScreen()));

      await tester.enterText(find.byType(TextField), 'example.com/a.pdf');
      await tester.tap(find.text('Open URL'));
      await tester.pump();
      expect(find.text('Enter a full https:// URL.'), findsOneWidget);
      expect(find.byType(ReaderScreen), findsNothing);
    });
  });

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

    testWidgets('waits for the render before offering page controls', (WidgetTester tester) async {
      await pumpReader(tester);

      expect(find.text('Doc'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byTooltip('Zoom in'), findsNothing);
      expect(find.byType(Slider), findsNothing);
    }, variant: iOS);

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

    testWidgets('a document that cannot open shows the error', (WidgetTester tester) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onError', <String, Object?>{
        'error': 'File not in PDF format or corrupted.',
      });
      await tester.pump();

      expect(find.text('This document could not be opened'), findsOneWidget);
      expect(find.text('File not in PDF format or corrupted.'), findsOneWidget);
    }, variant: iOS);

    testWidgets('choosing the current fit keeps the document and its controls', (
      WidgetTester tester,
    ) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fit width'));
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

  group('playground', () {
    testWidgets('live options update the code without recreating the view', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();
      expect(find.text('Native view created 1×'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'dark'));
      await tester.pump();
      await tester.tap(find.text('Code'));
      await tester.pumpAndSettle();

      expect(find.textContaining('colorMode: PdfColorMode.dark'), findsOneWidget);
      expect(find.text('Native view created 1×'), findsOneWidget);
    }, variant: iOS);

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

    testWidgets('callbacks appear in the event log', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();
      await _nativeCallback(tester, viewIds.single, 'onPageChanged', <String, Object?>{
        'page': 2,
        'total': 5,
      });
      await tester.tap(find.text('Events'));
      await tester.pumpAndSettle();

      expect(find.text('onPageChanged'), findsOneWidget);
      expect(find.text('page 2 of 5'), findsOneWidget);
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
