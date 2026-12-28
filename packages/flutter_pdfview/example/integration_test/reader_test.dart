// Reader and download checks that run independently of annotation tests.
// flutter test integration_test/reader_test.dart -d <device>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_example/src/reader_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'viewer_frames.dart';

Future<void> _wait(WidgetTester tester, bool Function() done, String reason) async {
  final DateTime deadline = DateTime.now().add(viewerTimeout);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail(reason);
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Which opt-in engine the example was built with; see text_layer_test.dart.
const String engine = String.fromEnvironment('PDFVIEW_ENGINE', defaultValue: 'androidx');

final bool isPdfKit = Platform.isIOS && engine != 'rust';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('retry, partial progress, cache reuse and eviction on a real viewer', (
    WidgetTester tester,
  ) async {
    final Uint8List bytes = (await rootBundle.load('assets/demo.pdf')).buffer.asUint8List();
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final PdfDownloadCache cache = PdfDownloadCache();
    final Completer<void> finish = Completer<void>();
    int requests = 0;
    server.listen((HttpRequest request) async {
      final HttpResponse response = request.response;
      final int number = ++requests;
      if (number == 1) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        // Use a real, multi-chunk PDF and hold back its second half until
        // the loading widget has actually painted the first half.
        response.bufferOutput = false;
        response.contentLength = bytes.length;
        final int half = bytes.length ~/ 2;
        response.add(bytes.sublist(0, half));
        await response.flush();
        if (number == 2) await finish.future;
        response.add(bytes.sublist(half));
      }
      await response.close();
    });
    addTearDown(() async {
      if (!finish.isCompleted) finish.complete();
      unawaited(cache.clear());
      await server.close(force: true);
    });

    final Uri url = Uri.parse('http://127.0.0.1:${server.port}/guide.pdf');
    int? pages;
    final List<Object?> errors = <Object?>[];
    final List<int> received = <int>[];
    int? reportedTotal;
    Future<void> open() async {
      pages = null;
      received.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PDFView(
              key: UniqueKey(),
              source: PdfSource.network(url, cache: cache),
              onDownloadProgress: (int n, int? total) {
                reportedTotal = total;
                received.add(n);
              },
              loadingBuilder: (_, double? progress) =>
                  Text(progress == null ? 'Waiting' : 'Downloading'),
              errorBuilder: (_, Object error, VoidCallback retry) =>
                  TextButton(onPressed: retry, child: const Text('Retry')),
              onRender: (int? count) => pages = count,
              onError: errors.add,
            ),
          ),
        ),
      );
    }

    Future<void> expectOpen() async {
      await _wait(tester, () => pages != null || errors.isNotEmpty, 'PDF did not open');
      expect(errors, isEmpty);
      expect(pages, 36);
    }

    await open();
    await _wait(tester, () => find.text('Retry').evaluate().isNotEmpty, 'no retry after HTTP 503');
    expect(errors.single.toString(), contains('503'));
    errors.clear();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await _wait(tester, () => requests == 2, 'retry did not send a second request');
    await _wait(
      tester,
      () => find.text('Downloading').evaluate().isNotEmpty || errors.isNotEmpty,
      'missing partial progress',
    );
    expect(errors, isEmpty);
    expect(reportedTotal, bytes.length);
    expect(received.last, inInclusiveRange(1, bytes.length - 1));
    finish.complete();
    await expectOpen();
    expect(received.last, bytes.length);
    await open();
    await expectOpen();
    expect(received, isEmpty);
    expect(requests, 2);
    unawaited(cache.clear());
    await open();
    await expectOpen();
    expect(requests, 3);
  });

  testWidgets('a page scrub and zoom preset move the native viewer', (WidgetTester tester) async {
    PDFViewController? controller;
    int? pages;
    int? page;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: <Widget>[
              Expanded(
                child: PDFView(
                  source: const PdfSource.asset('assets/demo.pdf'),
                  onViewCreated: (PDFViewController c) => controller = c,
                  onRender: (int? count) => pages = count,
                  onPageChanged: (int? p, _) => page = p,
                ),
              ),
              PdfPageScrubber(
                page: 0,
                pageCount: 36,
                onPageSelected: (int index) => controller!.setPage(index),
              ),
              PdfZoomPresets(
                onSelected: (double factor) async =>
                    controller!.setScale(factor * await controller!.getFitScale()),
              ),
            ],
          ),
        ),
      ),
    );
    await _wait(tester, () => controller != null && pages != null, 'no rendered guide');
    expect(pages, 36);
    final PdfCapabilities caps = await controller!.getCapabilities();
    expect(caps.supportsSearch, await controller!.isTextLayerSupported());
    expect(caps.supportsOutline, await controller!.isOutlineSupported());
    expect(caps.supportsHorizontalPaging, !Platform.isAndroid || engine != 'androidx');
    expect(caps.supportsDoublePage, !Platform.isAndroid || engine != 'pdfium');
    expect(caps.supportsRtl, !Platform.isAndroid || engine == 'rust');
    await tester.tap(find.byType(PdfPageScrubber));
    await _wait(tester, () => page != null && page! > 0, 'scrubbing did not turn the page');
    await tester.pump(const Duration(milliseconds: 400));
    expect(await controller!.getCurrentPage(), inInclusiveRange(17, 18));
    await tester.tap(find.byType(PdfZoomPresets));
    await tester.pumpAndSettle();
    await tester.tap(find.text('200%'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    final double fit = await controller!.getFitScale();
    expect(fit, isPdfKit ? isNot(1) : 1);
    expect(await controller!.getScale(), closeTo(2 * fit, .05 * fit));
  });

  testWidgets('100% is the fit of the resized view, not the old one', (WidgetTester tester) async {
    PDFViewController? controller;
    int? pages;
    final ValueNotifier<double> width = ValueNotifier<double>(1);
    addTearDown(width.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<double>(
            valueListenable: width,
            builder: (_, double factor, _) => Align(
              alignment: Alignment.topLeft,
              child: FractionallySizedBox(
                widthFactor: factor,
                child: PDFView(
                  source: const PdfSource.asset('assets/demo.pdf'),
                  fitPolicy: FitPolicy.WIDTH,
                  onViewCreated: (PDFViewController c) => controller = c,
                  onRender: (int? count) => pages = count,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _wait(tester, () => controller != null && pages != null, 'no rendered guide');
    await tester.pump(const Duration(milliseconds: 500));
    final double wide = await controller!.getFitScale();
    expect(await controller!.getScale(), closeTo(wide, .03 * wide), reason: 'opens fitted');
    await controller!.setScale(2 * wide);
    await tester.pump(const Duration(milliseconds: 500));

    // Like a rotation: the view narrows, with no new onRender.
    width.value = .6;
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final double narrow = await controller!.getFitScale();
    if (isPdfKit) {
      expect(narrow, inInclusiveRange(.45 * wide, .75 * wide), reason: 'PDFKit fitted again');
      expect(
        await controller!.getScale(),
        closeTo(2 * narrow, .1 * narrow),
        reason: 'the zoom stays relative to the fit, so getScale does not tell the fit',
      );
    } else {
      expect(narrow, 1);
    }
    await controller!.setScale(narrow);
    await tester.pump(const Duration(milliseconds: 500));
    expect(await controller!.getScale(), closeTo(narrow, .03 * narrow));
  });

  testWidgets('reader reopens with the saved page, progress, bookmark and theme', (
    WidgetTester tester,
  ) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String key = 'test.reader.${DateTime.now().microsecondsSinceEpoch}';
    addTearDown(() => prefs.remove(key));
    Future<void> open(PdfReadingState initial) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderScreen(
            key: UniqueKey(),
            title: 'Guide',
            source: const PdfSource.asset('assets/demo.pdf'),
            initial: initial,
            onChanged: (PdfReadingState state) async {
              await prefs.setString(key, jsonEncode(state.toMap()));
            },
          ),
        ),
      );
      await _wait(
        tester,
        () => find.byType(PdfPageScrubber).evaluate().isNotEmpty,
        'no reader controls',
      );
      await tester.pumpAndSettle();
    }

    await open(
      PdfReadingState(preferences: const PdfReaderPreferences(colorMode: PdfColorMode.sepia)),
    );
    await tester.tap(find.byTooltip('Next page'));
    await _wait(
      tester,
      () => find.text('Page 2 of 36').evaluate().isNotEmpty,
      'page did not advance',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bookmark page'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await prefs.reload();
    final PdfReadingState state = PdfReadingState.fromMap(
      jsonDecode(prefs.getString(key)!) as Map<String, Object?>,
    );
    expect(state.page, 1);
    expect(state.bookmarks, <int>{1});
    await open(state);
    expect(find.text('6%'), findsOneWidget);
    expect(tester.widget<PDFView>(find.byType(PDFView)).colorMode, PdfColorMode.sepia);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Remove bookmark'), findsOneWidget);
  });
}
