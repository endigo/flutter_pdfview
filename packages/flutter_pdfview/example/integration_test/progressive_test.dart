// A document that shows pages while it is still downloading, with the real engine.
//
//   flutter test integration_test/progressive_test.dart -d <device>

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

/// Whether the Rust engine draws the pages. The others need the whole document.
final bool _isRust =
    const String.fromEnvironment('PDFVIEW_ENGINE') == 'rust' ||
    Platform.isMacOS ||
    Platform.isWindows ||
    Platform.isLinux;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('pages show before the download is complete', (WidgetTester tester) async {
    final Uint8List bytes = (await rootBundle.load('assets/demo.pdf')).buffer.asUint8List();
    final Completer<void> rest = Completer<void>();
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    Future<void> answer(HttpRequest request) async {
      final HttpResponse response = request.response..headers.set('etag', '"1"');
      final RegExpMatch? range = RegExp(
        r'^bytes=(\d+)-(\d+)$',
      ).firstMatch(request.headers.value('range') ?? '');
      if (range != null) {
        final int start = int.parse(range[1]!);
        final int end = int.parse(range[2]!) + 1;
        response
          ..statusCode = 206
          ..headers.set('content-range', 'bytes $start-${end - 1}/${bytes.length}')
          ..contentLength = end - start
          ..add(Uint8List.sublistView(bytes, start, end));
        return response.close();
      }
      response
        ..contentLength = bytes.length
        ..bufferOutput = false
        ..add(Uint8List.sublistView(bytes, 0, 1000));
      await response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      response.add(Uint8List.sublistView(bytes, 1000, 2000));
      await response.flush();
      await rest.future;
      response.add(Uint8List.sublistView(bytes, 2000));
      await response.close();
    }

    server.listen((HttpRequest request) => unawaited(answer(request)));

    int? pages;
    final Set<int> shown = <int>{};
    PDFViewController? controller;
    final List<String> errors = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PDFView(
          source: PdfSource.network(
            Uri.parse('http://127.0.0.1:${server.port}/demo.pdf'),
            progressive: true,
          ),
          onViewCreated: (PDFViewController value) => controller = value,
          onRender: (int? count) => pages = count,
          onPageChanged: (int? page, _) => shown.add(page!),
          onError: (dynamic error) => errors.add('$error'),
          onPageError: (int? page, dynamic error) => errors.add('$page: $error'),
        ),
      ),
    );

    Future<bool> waitFor(bool Function() condition, {int seconds = 30}) async {
      final Stopwatch time = Stopwatch()..start();
      while (!condition() && time.elapsed.inSeconds < seconds) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return condition();
    }

    final Directory directory = await Directory.systemTemp.createTemp('progressive');
    addTearDown(() => directory.delete(recursive: true));
    Future<Uint8List> screenshot(String name) async =>
        File(await controller!.getScreenshot('${directory.path}/$name.png')).readAsBytes();

    final bool isEarly = await waitFor(() => pages != null, seconds: _isRust ? 30 : 5);
    if (_isRust) expect(isEarly, isTrue, reason: 'nothing showed: $errors');
    Uint8List? before;
    if (isEarly) {
      expect(pages, 36);
      final Uint8List blank = await screenshot('blank');
      expect(await controller!.setPage(30), isTrue);
      await waitFor(() => shown.contains(30));
      // The page has to arrive, be drawn, and then stay the same.
      Uint8List last = blank;
      for (int i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        final Uint8List next = await screenshot('page');
        if (i > 4 && listEquals(next, last)) break;
        last = next;
      }
      before = last;
    }

    rest.complete();
    expect(await waitFor(() => pages != null), isTrue, reason: '$errors');
    if (await controller!.isTextLayerSupported()) {
      final List<PdfTextMatch> found = await controller!.searchText('bookmark');
      expect(found, isNotEmpty);
      await controller!.clearSearch();
    }
    if (before != null) {
      await controller!.setPage(30, withAnimation: false);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(await screenshot('after'), before, reason: 'the page looks the same');
    }
    expect(errors, isEmpty);
  });
}
