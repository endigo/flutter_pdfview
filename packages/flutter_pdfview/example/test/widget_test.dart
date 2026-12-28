// Widget tests for the showcase. The native viewer is mocked: platform view
// creation succeeds and every per-view call answers like a viewer with a text
// layer, so the Flutter side of each screen can be driven here. The real
// viewers are covered by integration_test/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview_example/src/annotate_screen.dart';
import 'package:flutter_pdfview_example/src/demo_documents.dart';
import 'package:flutter_pdfview_example/src/demo_fonts.dart';
import 'package:flutter_pdfview_example/src/form_screen.dart';
import 'package:flutter_pdfview_example/src/home_screen.dart';
import 'package:flutter_pdfview_example/src/page_text_screen.dart';
import 'package:flutter_pdfview_example/src/pages_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_pdfview_example/src/display_settings.dart';
import 'package:flutter_pdfview_example/src/playground_screen.dart';
import 'package:flutter_pdfview_example/src/reader_screen.dart';
import 'package:flutter_pdfview_example/src/showcase_screen.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<int> viewIds = <int>[];
  final List<MethodCall> viewCalls = <MethodCall>[];
  List<Object?>? outline;
  double scale = 1;
  double fitScale = 1;

  setUp(() {
    scale = 1;
    fitScale = 1;
    viewIds.clear();
    viewCalls.clear();
    outline = null;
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
          'getSelectedTextAreas' => <Object?>[
            <String, Object?>{
              'page': 0,
              'rects': <Object?>[
                <double>[10, 20, 110, 32],
              ],
            },
          ],
          'isOutlineSupported' => outline != null,
          'getOutline' => outline,
          'getScale' => scale,
          'getFitScale' => fitScale,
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

  test('the fonts of the demo are in the app', () async {
    addTearDown(PdfFonts.reset);
    registerDemoFonts();
    expect(PdfFonts.registered, hasLength(3));
    for (final PdfFont font in PdfFonts.registered) {
      expect(await font.load(), isNotEmpty, reason: '$font');
    }
  });

  testWidgets('a selection becomes a highlight, and a tap removes it', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: AnnotateScreen()));
    await tester.pump();
    final int view = viewIds.single;
    List<Object?> sent() {
      final MethodCall call = viewCalls.lastWhere((MethodCall c) => c.method == 'updateSettings');
      return (call.arguments as Map<Object?, Object?>)['annotations']! as List<Object?>;
    }

    Future<void> tapPage(double x, double y) async {
      await _nativeCallback(tester, view, 'onPageTap', <String, Object?>{
        'page': 0,
        'x': x,
        'y': y,
      });
      await tester.pumpAndSettle();
    }

    await _nativeCallback(tester, view, 'onTextSelectionChanged', <String, Object?>{'text': 'a'});
    await tester.pump();
    await tester.tap(find.text('Highlight'));
    await tester.pumpAndSettle();
    expect(sent(), hasLength(1));
    expect(viewCalls.map((MethodCall c) => c.method), contains('clearSelection'));

    await tester.tap(find.text('Tap to mark'));
    await tester.pumpAndSettle();
    await tapPage(300, 300);
    expect(sent(), hasLength(2));

    await tapPage(50, 25);
    expect(sent(), hasLength(1), reason: 'the highlight is gone, and no marker took its place');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(sent(), hasLength(2));
    expect(
      <Object?>[for (final Object? mark in sent()) (mark! as Map<Object?, Object?>)['type']],
      <Object?>['highlight', 'marker'],
      reason: 'back below the marker added after it',
    );
  }, variant: iOS);

  group('text of a page', () {
    Future<void> pumpScreen(WidgetTester tester, {required bool hasText}) async {
      const MethodChannel documents = MethodChannel('plugins.endigo.io/pdf_documents');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        documents,
        (MethodCall call) async => switch (call.method) {
          'open' => <String, Object?>{
            'id': 1,
            'pageSizes': Float64List.fromList(<double>[400, 600, 400, 600]),
            'hasText': hasText,
          },
          'pageText' => <String, Object?>{
            'text': 'ab c${(call.arguments as Map<Object?, Object?>)['pageIndex']}',
            'boxes': Float32List.fromList(<double>[
              for (int i = 0; i < 5; i++) ...<double>[i * 10, 0, i * 10 + 10, 12],
            ]),
          },
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(documents, null),
      );
      await tester.pumpWidget(
        const MaterialApp(home: PageTextScreen(document: DemoDocuments.searchable)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a tap marks the word on the page and in the text', (WidgetTester tester) async {
      await pumpScreen(tester, hasText: true);
      expect(find.text('ab c0', findRichText: true), findsOneWidget);
      List<PdfAnnotation> marks() => tester.widget<PDFView>(find.byType(PDFView)).annotations;
      expect(marks(), isEmpty);

      Future<void> tapPage(int page, double x) async {
        await _nativeCallback(tester, viewIds.single, 'onPageTap', <String, Object?>{
          'page': page,
          'x': x,
          'y': 5.0,
        });
        await tester.pumpAndSettle();
      }

      await tapPage(0, 15);
      expect((marks().single as PdfHighlight).rects, const <Rect>[Rect.fromLTRB(0, 0, 20, 12)]);
      await tapPage(1, 35);
      expect(find.text('ab c1', findRichText: true), findsOneWidget);
      expect(marks().single.pageIndex, 1);
      expect((marks().single as PdfHighlight).rects, const <Rect>[Rect.fromLTRB(30, 0, 50, 12)]);
      await tapPage(1, 300);
      expect(marks(), isEmpty);
    }, variant: iOS);

    testWidgets('says when the engine cannot read text', (WidgetTester tester) async {
      await pumpScreen(tester, hasText: false);
      expect(find.textContaining('cannot read the text'), findsOneWidget);
    }, variant: iOS);
  });

  testWidgets('the form screen offers Highlight, which marks the selection', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: FormScreen()));
    await tester.pump();
    expect(
      find.textContaining('cannot show widgets on pages'),
      findsOneWidget,
      reason: 'the native viewer of iOS has no page widgets',
    );
    final int view = viewIds.single;
    await _nativeCallback(tester, view, 'onSelectionAction', <String, Object?>{
      'index': 0,
      'title': 'Highlight',
      'text': 'searchable',
      'areas': <Object?>[
        <String, Object?>{
          'page': 0,
          'rects': <Object?>[
            <double>[140, 60, 290, 84],
          ],
        },
      ],
    });
    await tester.pump();
    final MethodCall update = viewCalls.lastWhere((MethodCall c) => c.method == 'updateSettings');
    final List<Object?> marks =
        (update.arguments as Map<Object?, Object?>)['annotations']! as List<Object?>;
    expect(PdfAnnotation.fromMap(marks.single! as Map<Object?, Object?>), isA<PdfHighlight>());
  }, variant: iOS);

  group('page grid', () {
    late List<MethodCall> documentCalls;

    void mockDocuments(Object? Function(MethodCall call)? reply) {
      documentCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.endigo.io/pdf_documents'),
        reply == null
            ? null
            : (MethodCall call) async {
                documentCalls.add(call);
                return reply(call);
              },
      );
    }

    tearDown(() => mockDocuments(null));

    Future<void> pumpGrid(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PagesScreen(document: DemoDocuments.guide)));
      await tester.pump();
    }

    testWidgets('a tap on a page opens the reader there', (WidgetTester tester) async {
      mockDocuments(
        (MethodCall call) => switch (call.method) {
          'open' => <String, Object?>{
            'id': 1,
            'pageSizes': Float64List.fromList(<double>[
              for (int page = 0; page < 8; page++) ...<double>[595, 842],
            ]),
          },
          _ => null,
        },
      );
      await pumpGrid(tester);
      expect(find.byType(PdfPageThumbnail), findsNWidgets(8));
      expect(documentCalls.where((MethodCall call) => call.method == 'render'), hasLength(8));

      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 2);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(documentCalls.last.method, 'close');
    }, variant: iOS);

    testWidgets('pages open with the keyboard, and retry is a button of its own', (
      WidgetTester tester,
    ) async {
      mockDocuments(
        (MethodCall call) => switch (call.method) {
          'open' => <String, Object?>{
            'id': 1,
            'pageSizes': Float64List.fromList(<double>[595, 842, 595, 842]),
          },
          'render' => throw PlatformException(code: 'internal'),
          _ => null,
        },
      );
      await pumpGrid(tester);
      await tester.pump();
      expect(find.bySemanticsLabel('Page 2'), findsOneWidget);
      expect(find.semantics.byPredicate((node) => node.tooltip == 'Draw page 2 again'), findsOne);

      Focus.of(tester.element(find.text('2'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 1);
    }, variant: iOS);

    testWidgets('closes a late open when the grid changes document', (WidgetTester tester) async {
      final Completer<Object?> first = Completer<Object?>();
      Map<String, Object> opened(int id) => <String, Object>{
        'id': id,
        'pageSizes': Float64List.fromList(<double>[400, 600]),
      };
      mockDocuments((call) {
        if (call.method != 'open') return null;
        return (call.arguments as Map<Object?, Object?>)['assetPath'] == DemoDocuments.guide.asset
            ? first.future
            : opened(2);
      });
      await pumpGrid(tester);
      await tester.pumpWidget(const MaterialApp(home: PagesScreen(document: DemoDocuments.links)));
      await tester.pump();
      first.complete(opened(1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      List<int?> ids(String method) => <int?>[
        for (final call in documentCalls)
          if (call.method == method) (call.arguments as Map<Object?, Object?>)['id']! as int,
      ];
      expect(ids('render'), <int>[2]);
      expect(ids('close'), <int>[1, 2]);
    }, variant: iOS);

    testWidgets('handles close errors after disposal', (WidgetTester tester) async {
      mockDocuments(
        (call) => switch (call.method) {
          'open' => <String, Object?>{
            'id': 1,
            'pageSizes': Float64List.fromList(<double>[400, 600]),
          },
          'close' => throw PlatformException(code: 'internal'),
          _ => null,
        },
      );
      await pumpGrid(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(documentCalls.last.method, 'close');
    }, variant: iOS);

    testWidgets('says when the engine cannot draw pages', (WidgetTester tester) async {
      mockDocuments((_) => throw MissingPluginException());
      await pumpGrid(tester);
      await tester.pump();
      expect(find.textContaining('cannot draw pages without a viewer'), findsOneWidget);
    }, variant: iOS);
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

    testWidgets('reopening a book restores the page, bookmarks and display choices', (
      WidgetTester tester,
    ) async {
      const String key = 'reader.assets/demo.pdf';
      SharedPreferences.setMockInitialValues(<String, Object>{
        key: jsonEncode(
          PdfReadingState(
            page: 1,
            preferences: const PdfReaderPreferences(colorMode: PdfColorMode.sepia),
          ).toMap(),
        ),
      });
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(themeMode: ThemeMode.system, onCycleTheme: () {}),
        ),
      );
      Future<void> openReader() async {
        await tester.scrollUntilVisible(
          find.text('Reader'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Reader'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await _nativeCallback(tester, viewIds.last, 'onRender', <String, Object?>{'pages': 4});
        await tester.pumpAndSettle();
      }

      await openReader();
      final PDFView pdf = tester.widget<PDFView>(find.byType(PDFView));
      expect(pdf.defaultPage, 1);
      expect(pdf.colorMode, PdfColorMode.sepia);
      expect(find.text('50%'), findsOneWidget);
      await _nativeCallback(tester, viewIds.last, 'onPageChanged', <String, Object?>{
        'page': 2,
        'total': 4,
      });
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bookmark page'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openReader();
      expect(tester.widget<PDFView>(find.byType(PDFView)).defaultPage, 2);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Bookmarks (1)'), findsOneWidget);
      expect(find.text('Remove bookmark'), findsOneWidget);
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

    testWidgets(
      'the zoom buttons go the right way from a fitted page',
      (WidgetTester tester) async {
        // On iOS the scale of a pair that fits can be well below 1.
        final bool iOS = defaultTargetPlatform == TargetPlatform.iOS;
        scale = fitScale = iOS ? 0.5 : 1;
        await pumpReader(tester);
        await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
        await tester.pump();
        for (final String button in <String>['Zoom in', 'Zoom out']) {
          await tester.tap(find.byTooltip(button));
          await tester.pump();
        }
        expect(
          viewCalls
              .where((MethodCall c) => c.method == 'setScale')
              .map((MethodCall c) => (c.arguments as Map<Object?, Object?>)['scale']),
          iOS ? <double>[0.75, 0.5] : <double>[1.5, 1],
        );
      },
      variant: const TargetPlatformVariant(<TargetPlatform>{
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets('zoom presets follow the fit after the view turns', (WidgetTester tester) async {
      // PDFKit refits on rotation without another onRender, and keeps the
      // reader's zoom relative to the new fit: getScale is not the fit.
      fitScale = 0.8;
      scale = 1.6;
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      Future<double> choose(String percent) async {
        await tester.tap(find.byTooltip('Zoom presets'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(percent).last);
        await tester.pumpAndSettle();
        final MethodCall call = viewCalls.lastWhere((MethodCall c) => c.method == 'setScale');
        return (call.arguments as Map<Object?, Object?>)['scale']! as double;
      }

      expect(await choose('100%'), closeTo(0.8, 1e-9));
      tester.view.physicalSize = const Size(2400, 1080);
      addTearDown(tester.view.resetPhysicalSize);
      fitScale = 0.5;
      scale = 1.0;
      await tester.pump();
      expect(await choose('100%'), closeTo(0.5, 1e-9), reason: 'the new fit, not the old one');
      expect(await choose('150%'), closeTo(0.75, 1e-9));
    }, variant: iOS);

    Map<Object?, Object?> lastUpdate() =>
        viewCalls.lastWhere((MethodCall c) => c.method == 'updateSettings').arguments
            as Map<Object?, Object?>;

    testWidgets('display settings change in place, and keep the page when they cannot', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await _nativeCallback(tester, viewIds.single, 'onPageChanged', <String, Object?>{
        'page': 2,
        'total': 3,
      });
      await tester.pump();

      await tester.tap(find.byTooltip('Display settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Double'));
      await tester.pumpAndSettle();
      expect(lastUpdate(), <String, Object?>{'pageMode': 'double'});
      expect(find.text('Double'), findsOneWidget, reason: 'the current choice is named');
      await tester.tap(find.text('Right to left'));
      await tester.pumpAndSettle();
      expect(lastUpdate(), <String, Object?>{'rtl': true});
      await tester.tap(find.byTooltip('Sepia'));
      await tester.pumpAndSettle();
      expect(lastUpdate(), <String, Object?>{'colorMode': 'sepia'});
      await tester.tap(find.byTooltip('Width'));
      await tester.pumpAndSettle();
      expect(viewIds, hasLength(1), reason: 'none of these recreates the view');
      expect(find.byType(Slider), findsOneWidget);

      await tester.tap(find.byTooltip('Horizontal'));
      // The reader shows a spinner until the document is open again.
      await tester.pump();
      await tester.pump();
      expect(viewIds, hasLength(2));
      final PDFView view = tester.widget<PDFView>(find.byType(PDFView));
      expect(view.swipeHorizontal, isTrue);
      expect(view.defaultPage, 2);
      expect((view.pageMode, view.rtl), (PdfPageMode.double, true));
      await _nativeCallback(tester, viewIds.last, 'onRender', <String, Object?>{'pages': 3});
      await tester.pumpAndSettle();
      expect(find.text('Page 3 of 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: iOS);

    testWidgets('display settings the engine does not have are disabled, with the reason', (
      WidgetTester tester,
    ) async {
      final List<DisplaySettings> changes = <DisplaySettings>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DisplaySettingsPanel(settings: const DisplaySettings(), onChanged: changes.add),
          ),
        ),
      );
      expect(find.text('Android’s default engine scrolls vertically only.'), findsOneWidget);
      expect(find.text('This Android engine shows pages from left to right.'), findsOneWidget);
      await tester.tap(find.byTooltip('Horizontal'));
      await tester.tap(find.text('Right to left'));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      await tester.tap(find.byTooltip('Double'));
      expect(changes.single.pageMode, PdfPageMode.double);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('contents list the outline and jump to its pages', (WidgetTester tester) async {
      outline = <Object?>[
        const PdfOutlineEntry(
          title: 'Animals',
          children: <PdfOutlineEntry>[PdfOutlineEntry(title: 'Birds', pageIndex: 2)],
        ).toMap(),
      ];
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      await tester.tap(find.byTooltip('Contents'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Animals'));
      await tester.pumpAndSettle();
      expect(find.text('Birds'), findsOneWidget, reason: 'a heading without a page stays open');
      await tester.tap(find.text('Birds'));
      await tester.pumpAndSettle();
      expect(find.text('Birds'), findsNothing);
      final MethodCall setPage = viewCalls.lastWhere((MethodCall c) => c.method == 'setPage');
      expect((setPage.arguments as Map<Object?, Object?>)['page'], 2);
    }, variant: iOS);

    testWidgets('contents tell a missing outline from a missing feature', (
      WidgetTester tester,
    ) async {
      await pumpReader(tester);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      expect(find.byTooltip('This engine cannot read contents'), findsOneWidget);
      outline = <Object?>[];
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      expect(find.byTooltip('This document has no contents'), findsOneWidget);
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

    Future<void> openSpread(
      WidgetTester tester,
      Size size, {
      ReaderShowcase demo = ReaderShowcase.spread,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: ShowcaseScreen(demo: demo)));
      await tester.pumpAndSettle();
    }

    List<int> shownPages(WidgetTester tester) => tester
        .widgetList<PDFView>(find.byType(PDFView))
        .map((PDFView view) => view.defaultPage)
        .toList();

    testWidgets('a tablet shows two pages, and folding keeps the place', (
      WidgetTester tester,
    ) async {
      await openSpread(tester, const Size(1280, 800));
      expect(shownPages(tester), <int>[0], reason: 'the cover is on its own');
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2]);
      expect(find.text('Pages 2–3 of 5'), findsOneWidget);
      final Rect left = tester.getRect(find.byType(PDFView).first);
      final Rect right = tester.getRect(find.byType(PDFView).last);
      expect((left.right, right.left), (634, 646), reason: 'a small space in the middle');
      expect(left.width, moreOrLessEquals(right.width));
      expect(left.height, moreOrLessEquals(right.height));

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1]);
      await tester.drag(find.byType(PageView), const Offset(-380, 0));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[2]);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2], reason: 'page 3 is still in view');
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[3, 4]);
      expect(tester.widget<IconButton>(_iconButton('Next')).onPressed, isNull);

      await tester.tap(find.byTooltip('Pair the cover with page 2'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[2, 3]);
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[4]);
      expect(tester.takeException(), isNull);
    }, variant: iOS);

    testWidgets('pages stay clear of a hinge, also off center', (WidgetTester tester) async {
      const Rect hinge = Rect.fromLTWH(260, 0, 30, 720);
      tester.view.displayFeatures = const <DisplayFeature>[
        DisplayFeature(
          bounds: Rect.fromLTWH(270, 0, 20, 20),
          type: DisplayFeatureType.cutout,
          state: DisplayFeatureState.unknown,
        ),
        DisplayFeature(
          bounds: hinge,
          type: DisplayFeatureType.hinge,
          state: DisplayFeatureState.postureHalfOpened,
        ),
      ];
      await openSpread(tester, const Size(560, 720));
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2], reason: 'narrow, but split in two');
      final Rect left = tester.getRect(find.byType(PDFView).first);
      final Rect right = tester.getRect(find.byType(PDFView).last);
      expect((left.right, right.left), (hinge.left, hinge.right));
      expect(
        left.width,
        moreOrLessEquals(right.width),
        reason: 'the sides differ, the pages do not',
      );
    }, variant: iOS);

    testWidgets('pages stay clear of an inset on one side', (WidgetTester tester) async {
      // The status bar of a foldable iPhone is in the top right corner.
      tester.view.padding = const FakeViewPadding(right: 84);
      await openSpread(tester, const Size(466, 678));
      final Rect page = tester.getRect(find.byType(PDFView));
      expect(page.right, lessThanOrEqualTo(466 - 84));
      expect(tester.getCenter(find.text('Page 1 of 5')).dx, moreOrLessEquals(page.center.dx));

      tester.view.physicalSize = const Size(669, 951);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      final Rect left = tester.getRect(find.byType(PDFView).first);
      final Rect right = tester.getRect(find.byType(PDFView).last);
      expect((left.right, right.left), (328.5, 340.5));
      expect(right.right, lessThanOrEqualTo(669 - 84));
      expect(left.width, moreOrLessEquals(right.width));
      expect(tester.getCenter(find.text('Pages 2–3 of 5')).dx, moreOrLessEquals(334.5));
    }, variant: iOS);

    testWidgets('a horizontal fold or a cutout does not split a phone', (
      WidgetTester tester,
    ) async {
      tester.view.displayFeatures = const <DisplayFeature>[
        DisplayFeature(
          bounds: Rect.fromLTWH(0, 422, 390, 0),
          type: DisplayFeatureType.fold,
          state: DisplayFeatureState.postureFlat,
        ),
        DisplayFeature(
          bounds: Rect.fromLTWH(180, 0, 30, 30),
          type: DisplayFeatureType.cutout,
          state: DisplayFeatureState.unknown,
        ),
      ];
      await openSpread(tester, const Size(390, 844));
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1]);
    }, variant: iOS);

    testWidgets('a page flips by button, tap and drag, and the PDF pages come back', (
      WidgetTester tester,
    ) async {
      await openSpread(tester, const Size(1280, 800), demo: ReaderShowcase.flip);
      expect(shownPages(tester), <int>[0]);
      await tester.tap(find.byTooltip('Next'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(shownPages(tester), isEmpty, reason: 'pictures stand in during a turn');
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2]);
      expect(find.text('Pages 2–3 of 5'), findsOneWidget);

      await tester.timedDragFrom(
        const Offset(900, 400),
        const Offset(-200, 0),
        const Duration(seconds: 2),
      );
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2], reason: 'a short, slow drag falls back');
      await tester.flingFrom(const Offset(900, 400), const Offset(-200, 0), 1000);
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[3, 4]);
      expect(tester.widget<IconButton>(_iconButton('Next')).onPressed, isNull);

      await tester.tapAt(const Offset(1000, 400));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[3, 4], reason: 'there is no page after the last');
      await tester.tapAt(const Offset(300, 400));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[1, 2]);

      // A second tap during a turn counts too.
      await tester.tapAt(const Offset(300, 400));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(const Offset(1000, 400));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tapAt(const Offset(1000, 400));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[3, 4]);
      await tester.tap(find.byTooltip('Previous'));
      await tester.pumpAndSettle();

      // Folding in the middle of a turn opens the page it was going to.
      await tester.tap(find.byTooltip('Next'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[3]);
      await tester.drag(find.byType(GestureDetector).first, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(shownPages(tester), <int>[2]);
      expect(tester.takeException(), isNull);
    }, variant: iOS);

    testWidgets('reduced motion opens the next page at once', (WidgetTester tester) async {
      await open(tester, ReaderShowcase.flip, reducedMotion: true);
      await tester.tap(find.byTooltip('Next'));
      await tester.pump();
      expect(shownPages(tester), isNot(contains(0)));
      expect(shownPages(tester), contains(1));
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
    Future<void> tapChip(WidgetTester tester, String label) async {
      final Finder chip = find.widgetWithText(ChoiceChip, label);
      await tester.scrollUntilVisible(
        chip,
        100,
        // The options list, not the tab view or the chips around it.
        scrollable: find
            .descendant(
              of: find.byKey(const Key('playground-options')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('going back to the default background recreates the view', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();

      await tapChip(tester, 'Black');
      expect(find.text('Native view created 1×'), findsOneWidget, reason: 'a color is live');

      await tapChip(tester, 'Default');
      // Clearing backgroundColor at runtime would keep black on screen.
      expect(find.text('Native view created 2×'), findsOneWidget);
    }, variant: iOS);

    testWidgets('creation-time options recreate the view', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PlaygroundScreen()));
      await tester.pump();

      await tapChip(tester, 'BOTH');

      expect(find.text('Native view created 2×'), findsOneWidget);
    }, variant: iOS);
  });

  group('reader downloads', () {
    late HttpServer server;
    late int requests;
    late int status;
    final List<int> pdf = utf8.encode('%PDF-1.4 reader download');

    setUp(() async {
      // flutter_test answers every HttpClient request with 400 unless told otherwise.
      HttpOverrides.global = null;
      requests = 0;
      status = HttpStatus.ok;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) {
        requests++;
        request.response.statusCode = status;
        if (status == HttpStatus.ok) {
          request.response.contentLength = pdf.length;
          request.response.add(pdf);
        }
        request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    Uri url() => Uri.parse('http://${server.address.host}:${server.port}/doc.pdf');

    Future<void> pumpNetworkReader(WidgetTester tester, {PdfDownloadCache? cache}) =>
        tester.pumpWidget(
          MaterialApp(
            home: ReaderScreen(
              title: 'Remote',
              source: PdfSource.network(url(), cache: cache),
            ),
          ),
        );

    /// Lets the real request finish and rebuilds until [done].
    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (int i = 0; i < 40 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(done(), isTrue);
    }

    Finder spinner() => find.byType(CircularProgressIndicator);

    testWidgets('one indicator stays from the download to the first render', (
      WidgetTester tester,
    ) async {
      await pumpNetworkReader(tester);
      expect(spinner(), findsOneWidget);
      await settle(tester, () => viewIds.isNotEmpty);
      await tester.pump();
      // Downloaded and handed to the viewer, which has not drawn yet.
      expect(spinner(), findsOneWidget);
      expect(tester.widget<CircularProgressIndicator>(spinner()).value, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(spinner(), findsOneWidget, reason: 'a slow native open still shows loading');
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      expect(spinner(), findsNothing);
    }, variant: iOS);

    testWidgets('a cached document shows loading until it renders', (WidgetTester tester) async {
      final PdfDownloadCache cache = PdfDownloadCache();
      addTearDown(cache.clear);
      await pumpNetworkReader(tester, cache: cache);
      await settle(tester, () => viewIds.isNotEmpty);
      await _nativeCallback(tester, viewIds.last, 'onRender', <String, Object?>{'pages': 3});
      await tester.pumpWidget(const SizedBox());

      await pumpNetworkReader(tester, cache: cache);
      expect(spinner(), findsOneWidget);
      await settle(tester, () => viewIds.length == 2);
      await tester.pump();
      expect(requests, 1, reason: 'opened from the cache');
      expect(spinner(), findsOneWidget);
      await _nativeCallback(tester, viewIds.last, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      expect(spinner(), findsNothing);
    }, variant: iOS);

    testWidgets('a failed download shows Retry without a spinner, and Retry loads', (
      WidgetTester tester,
    ) async {
      status = HttpStatus.serviceUnavailable;
      await pumpNetworkReader(tester);
      await settle(tester, () => find.text('Retry').evaluate().isNotEmpty);
      expect(spinner(), findsNothing);
      expect(find.textContaining('503'), findsOneWidget);

      status = HttpStatus.ok;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(find.text('Retry'), findsNothing);
      expect(spinner(), findsOneWidget);
      await settle(tester, () => viewIds.isNotEmpty);
      await tester.pump();
      expect(spinner(), findsOneWidget);
      await _nativeCallback(tester, viewIds.single, 'onRender', <String, Object?>{'pages': 3});
      await tester.pump();
      expect(spinner(), findsNothing);
      expect(requests, 2);
    }, variant: iOS);

    testWidgets('a password prompt replaces the spinner', (WidgetTester tester) async {
      await pumpNetworkReader(tester);
      await settle(tester, () => viewIds.isNotEmpty);
      await tester.pump();
      await _nativeCallback(tester, viewIds.single, 'onPasswordRequired', <String, Object?>{});
      await tester.pumpAndSettle();
      expect(spinner(), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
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
