import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';

/// Runs a body on iOS, where `PDFView` uses the simplest platform view path.
final TargetPlatformVariant _iOS = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A minimal stand-in for a PDF; the native side is mocked, so any bytes do.
final Uint8List _pdfBytes = Uint8List.fromList('%PDF-1.4 test document'.codeUnits);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Creation params of every platform view created during the current test.
  late List<Map<Object?, Object?>> created;
  late List<int> viewIds;

  setUp(() {
    created = <Map<Object?, Object?>>[];
    viewIds = <int>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (MethodCall call) async {
        if (call.method != 'create') {
          return null;
        }
        final Map<Object?, Object?> args = call.arguments as Map<Object?, Object?>;
        final int id = args['id']! as int;
        viewIds.add(id);
        final Uint8List raw = args['params']! as Uint8List;
        created.add(
          const StandardMessageCodec().decodeMessage(
                ByteData.view(raw.buffer, raw.offsetInBytes, raw.lengthInBytes),
              )!
              as Map<Object?, Object?>,
        );
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel('plugins.endigo.io/pdfview_$id'),
          (MethodCall viewCall) async => null,
        );
        return 0;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      null,
    );
    for (final int id in viewIds) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('plugins.endigo.io/pdfview_$id'),
        null,
      );
    }
  });

  Widget host(PDFView view) => MaterialApp(home: Scaffold(body: view));

  group('PdfSource equality', () {
    test('compares by value', () {
      expect(const PdfSource.file('/a.pdf'), const PdfSource.file('/a.pdf'));
      expect(const PdfSource.file('/a.pdf'), isNot(const PdfSource.file('/b.pdf')));
      expect(const PdfSource.asset('assets/a.pdf'), const PdfSource.asset('assets/a.pdf'));
      expect(const PdfSource.asset('a.pdf'), isNot(const PdfSource.file('a.pdf')));
      expect(PdfSource.uri(Uri.parse('content://x/1')), PdfSource.uri(Uri.parse('content://x/1')));
    });

    test('network sources include their headers', () {
      final Uri url = Uri.parse('https://example.com/a.pdf');
      expect(
        PdfSource.network(url, headers: <String, String>{'a': '1', 'b': '2'}),
        PdfSource.network(url, headers: <String, String>{'b': '2', 'a': '1'}),
      );
      expect(
        PdfSource.network(url, headers: <String, String>{'a': '1', 'b': '2'}).hashCode,
        PdfSource.network(url, headers: <String, String>{'b': '2', 'a': '1'}).hashCode,
      );
      expect(
        PdfSource.network(url),
        isNot(PdfSource.network(url, headers: <String, String>{'a': '1'})),
      );
    });
  });

  group('creation params', () {
    testWidgets('an asset is sent as its key, for the native side to open', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(host(const PDFView(source: PdfSource.asset('assets/manual.pdf'))));
      expect(created, hasLength(1));
      expect(created.single['assetPath'], 'assets/manual.pdf');
      expect(created.single['filePath'], isNull);
      expect(created.single['pdfData'], isNull);
    }, variant: _iOS);

    testWidgets('a URI is sent as a filePath string', (WidgetTester tester) async {
      await tester.pumpWidget(
        host(PDFView(source: PdfSource.uri(Uri.parse('content://media/external/1')))),
      );
      expect(created.single['filePath'], 'content://media/external/1');
      expect(created.single['assetPath'], isNull);
    }, variant: _iOS);
  });

  group('document changes', () {
    testWidgets('moving from filePath to an equal source keeps the view', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(host(const PDFView(filePath: '/docs/a.pdf')));
      await tester.pumpWidget(host(const PDFView(source: PdfSource.file('/docs/a.pdf'))));
      expect(created, hasLength(1));
    }, variant: _iOS);
  });

  group('network', () {
    late HttpServer server;
    late List<HttpHeaders> requests;
    late int status;
    String? cacheControl;
    bool sendLength = false;

    setUp(() async {
      // flutter_test answers every HttpClient request with 400 unless told
      // otherwise; these tests talk to a real local server.
      HttpOverrides.global = null;
      requests = <HttpHeaders>[];
      status = HttpStatus.ok;
      cacheControl = null;
      sendLength = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) {
        requests.add(request.headers);
        request.response.statusCode = status;
        if (status == HttpStatus.ok) {
          if (cacheControl != null) {
            request.response.headers.set(HttpHeaders.cacheControlHeader, cacheControl!);
          }
          if (sendLength) request.response.contentLength = _pdfBytes.length;
          request.response.add(_pdfBytes);
        }
        request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Uri url() => Uri.parse('http://${server.address.host}:${server.port}/doc.pdf');

    /// Lets the real download finish, then rebuilds.
    Future<void> settleDownload(WidgetTester tester) async {
      for (int i = 0; i < 20 && created.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    testWidgets('downloads, then opens the file; the placeholder shows meanwhile', (
      WidgetTester tester,
    ) async {
      final List<(int, int?)> progress = <(int, int?)>[];
      await tester.pumpWidget(
        host(
          PDFView(
            onDownloadProgress: (int received, int? total) => progress.add((received, total)),
            source: PdfSource.network(
              url(),
              headers: <String, String>{'Authorization': 'Bearer t'},
            ),
            placeholder: const Text('loading'),
          ),
        ),
      );
      expect(find.text('loading'), findsOneWidget);
      expect(created, isEmpty);

      await settleDownload(tester);

      expect(created, hasLength(1));
      expect(find.text('loading'), findsNothing);
      final String path = created.single['filePath']! as String;
      final File file = File(path);
      expect(await tester.runAsync(file.readAsBytes), _pdfBytes);
      expect(requests.single.value('authorization'), 'Bearer t');
      expect(progress.last, (_pdfBytes.length, null));

      // The temporary file goes with the view.
      await tester.pumpWidget(host(const PDFView(source: PdfSource.asset('assets/a.pdf'))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(await tester.runAsync(file.exists), isFalse);
    }, variant: _iOS);

    testWidgets('a failed download is reported through onError', (WidgetTester tester) async {
      status = HttpStatus.notFound;
      final List<Object?> errors = <Object?>[];
      await tester.pumpWidget(host(PDFView(source: PdfSource.network(url()), onError: errors.add)));
      for (int i = 0; i < 20 && errors.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(errors, hasLength(1));
      expect(errors.single, isA<HttpException>());
      expect(errors.single.toString(), contains('404'));
      expect(created, isEmpty);
    }, variant: _iOS);

    testWidgets('retry from the error builder reports progress and ignores stale retries', (
      WidgetTester tester,
    ) async {
      status = HttpStatus.badGateway;
      sendLength = true;
      final List<Object?> errors = <Object?>[];
      final List<(int, int?)> progress = <(int, int?)>[];
      late VoidCallback retry;
      await tester.pumpWidget(
        host(
          PDFView(
            source: PdfSource.network(url()),
            placeholder: const Text('placeholder'),
            loadingBuilder: (_, double? fraction) => Text('loading $fraction'),
            errorBuilder: (_, Object error, VoidCallback callback) {
              retry = callback;
              return TextButton(onPressed: callback, child: const Text('Retry'));
            },
            onError: errors.add,
            onDownloadProgress: (int n, int? total) => progress.add((n, total)),
          ),
        ),
      );
      expect(find.text('loading null'), findsOneWidget);
      expect(find.text('placeholder'), findsNothing);
      for (int i = 0; i < 20 && errors.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      expect(errors.single, isA<HttpException>());
      await tester.pump();
      status = HttpStatus.ok;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      retry();
      await settleDownload(tester);
      expect(requests, hasLength(2));
      expect(progress.last, (_pdfBytes.length, _pdfBytes.length));
      expect(created, hasLength(1));
      expect(find.text('Retry'), findsNothing);
    }, variant: _iOS);

    Future<File> openCached(WidgetTester tester, PdfDownloadCache cache, String auth) async {
      await tester.pumpWidget(const SizedBox());
      created.clear();
      await tester.pumpWidget(
        host(
          PDFView(
            source: PdfSource.network(
              url(),
              cache: cache,
              headers: <String, String>{'Authorization': auth},
            ),
          ),
        ),
      );
      await settleDownload(tester);
      return File(created.single['filePath']! as String);
    }

    testWidgets('cache isolates headers, reuses files and keeps an open view alive on clear', (
      WidgetTester tester,
    ) async {
      final PdfDownloadCache cache = PdfDownloadCache(maxEntries: 1);
      final File first = await openCached(tester, cache, 'a');
      expect((await openCached(tester, cache, 'a')).path, first.path);
      expect(requests, hasLength(1));
      final File second = await openCached(tester, cache, 'b');
      expect(second.path, isNot(first.path));
      expect(requests, hasLength(2));
      unawaited(cache.clear());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      expect(await tester.runAsync(first.exists), isFalse);
      expect(await tester.runAsync(second.exists), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      expect(await tester.runAsync(second.exists), isFalse);
    }, variant: _iOS);

    testWidgets('no-store and TTL expiration require fresh downloads', (WidgetTester tester) async {
      final PdfDownloadCache cache = PdfDownloadCache(duration: const Duration(seconds: 3));
      cacheControl = 'private, no-store';
      await openCached(tester, cache, 'a');
      cacheControl = null;
      await openCached(tester, cache, 'a');
      await tester.pump(const Duration(seconds: 4));
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(3));
      unawaited(cache.clear());
    }, variant: _iOS);

    testWidgets('max-age shortens a lifetime that is not whole seconds', (
      WidgetTester tester,
    ) async {
      // max-age=1 must win over 1500 ms: they used to be compared as 1 s and 1 s.
      final PdfDownloadCache cache = PdfDownloadCache(duration: const Duration(milliseconds: 1500));
      cacheControl = 'max-age=1';
      await openCached(tester, cache, 'a');
      await tester.pump(const Duration(milliseconds: 500));
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(1), reason: 'still within max-age');
      await tester.pump(const Duration(milliseconds: 750));
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(2), reason: 'past max-age, 1250 ms after the download');
      unawaited(cache.clear());
    }, variant: _iOS);

    testWidgets('a shorter cache lifetime wins over a longer max-age', (WidgetTester tester) async {
      final PdfDownloadCache cache = PdfDownloadCache(duration: const Duration(milliseconds: 500));
      cacheControl = 'public, max-age=60';
      await openCached(tester, cache, 'a');
      await tester.pump(const Duration(milliseconds: 250));
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(1));
      await tester.pump(const Duration(milliseconds: 400));
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(2));
      unawaited(cache.clear());
    }, variant: _iOS);

    testWidgets('a zero, negative or unreadable max-age is not cached', (
      WidgetTester tester,
    ) async {
      final PdfDownloadCache cache = PdfDownloadCache();
      final List<String> headers = <String>[
        'max-age=0',
        'max-age=-5',
        'max-age=soon',
        'max-age',
        'max-age=1=2',
      ];
      for (final String header in headers) {
        cacheControl = header;
        await openCached(tester, cache, 'a');
        await openCached(tester, cache, 'a');
      }
      expect(requests, hasLength(headers.length * 2));
      cacheControl = 'max-age="30"';
      await openCached(tester, cache, 'a');
      await openCached(tester, cache, 'a');
      expect(requests, hasLength(headers.length * 2 + 1), reason: 'a quoted number is accepted');
      unawaited(cache.clear());
    }, variant: _iOS);
  });
}
