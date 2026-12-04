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

    test('bytes compare by content, not identity', () {
      expect(
        PdfSource.bytes(Uint8List.fromList(<int>[1, 2, 3])),
        PdfSource.bytes(Uint8List.fromList(<int>[1, 2, 3])),
      );
      expect(
        PdfSource.bytes(Uint8List.fromList(<int>[1, 2, 3])),
        isNot(PdfSource.bytes(Uint8List.fromList(<int>[1, 2, 4]))),
      );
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

    testWidgets('file and bytes sources match the older parameters', (WidgetTester tester) async {
      await tester.pumpWidget(host(const PDFView(source: PdfSource.file('/docs/a.pdf'))));
      await tester.pumpWidget(host(PDFView(key: UniqueKey(), source: PdfSource.bytes(_pdfBytes))));
      expect(created[0]['filePath'], '/docs/a.pdf');
      expect(created[1]['pdfData'], _pdfBytes);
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

    testWidgets('a different source loads the new document', (WidgetTester tester) async {
      await tester.pumpWidget(host(const PDFView(source: PdfSource.asset('assets/a.pdf'))));
      await tester.pumpWidget(host(const PDFView(source: PdfSource.asset('assets/b.pdf'))));
      await tester.pump();
      expect(created, hasLength(2));
      expect(created.last['assetPath'], 'assets/b.pdf');
    }, variant: _iOS);
  });

  group('network', () {
    late HttpServer server;
    late List<HttpHeaders> requests;
    late int status;

    setUp(() async {
      // flutter_test answers every HttpClient request with 400 unless told
      // otherwise; these tests talk to a real local server.
      HttpOverrides.global = null;
      requests = <HttpHeaders>[];
      status = HttpStatus.ok;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) {
        requests.add(request.headers);
        request.response.statusCode = status;
        if (status == HttpStatus.ok) {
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
      await tester.pumpWidget(
        host(
          PDFView(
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
  });
}
