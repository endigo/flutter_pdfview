@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_documents.dart';

void main() {
  final TestWidgetsFlutterBinding binding = TestWidgetsFlutterBinding.ensureInitialized();

  const PdfSource source = PdfSource.asset('a.pdf');

  test('reports what the platform supports', () async {
    FakePlatform.install();
    expect(await PdfDocument.isSupported(), isTrue);
    FakePlatform.install(supported: false);
    expect(await PdfDocument.isSupported(), isFalse);
  });

  group('text', () {
    test('reads a page that exists while the document is open', () async {
      const PdfTextPage text = PdfTextPage(text: 'a', boxes: <Rect>[Rect.fromLTRB(1, 2, 3, 4)]);
      final FakePlatform platform = FakePlatform.install()..text = text;
      final PdfDocument document = await PdfDocument.open(source);
      expect(document.isTextSupported, isTrue);
      expect(await document.pageText(0), text);
      await expectLater(document.pageText(1), failsWith(PdfDocumentError.invalidArgument));
      await expectLater(document.pageText(-1), failsWith(PdfDocumentError.invalidArgument));
      await document.close();
      await expectLater(document.pageText(0), failsWith(PdfDocumentError.invalidArgument));
      expect((platform.documents.single as FakeTextDocument).textRequests, <int>[0]);
    });

    test('is unsupported by an older implementation', () async {
      FakePlatform.install();
      final PdfDocument document = await PdfDocument.open(source);
      expect(document.isTextSupported, isFalse);
      await expectLater(document.pageText(0), throwsUnsupportedError);
    });
  });

  group('open', () {
    test('passes on the source and the password', () async {
      final FakePlatform platform = FakePlatform.install();
      final Uint8List bytes = Uint8List(3);
      Future<Map<String, Object?>> open(PdfSource source) async {
        await PdfDocument.open(source, password: 'secret');
        return platform.opened.last.toMap()..removeWhere((_, Object? value) => value == null);
      }

      expect(await open(const PdfSource.file('/a.pdf')), <String, Object?>{
        'filePath': '/a.pdf',
        'password': 'secret',
      });
      expect(await open(PdfSource.uri(Uri.parse('content://a/1'))), <String, Object?>{
        'filePath': 'content://a/1',
        'password': 'secret',
      });
      expect(await open(source), <String, Object?>{'assetPath': 'a.pdf', 'password': 'secret'});
      expect(await open(PdfSource.bytes(bytes)), <String, Object?>{
        'pdfData': same(bytes),
        'password': 'secret',
      });
    });

    test('tells the pages, and fails as the platform does', () async {
      final FakePlatform platform = FakePlatform.install(
        pageSizes: const <Size>[Size(595, 842), Size(842, 595)],
      );
      final PdfDocument document = await PdfDocument.open(source);
      expect(document.pageCount, 2);
      expect(document.pageSize(1), const Size(842, 595));
      expect(() => document.pageSize(2), throwsRangeError);

      platform.openError = const PdfDocumentException(PdfDocumentError.passwordMissing);
      await expectLater(PdfDocument.open(source), failsWith(PdfDocumentError.passwordMissing));
    });
  });

  group('a network source', () {
    late HttpServer server;
    late List<String?> authorizations;
    int status = HttpStatus.ok;

    setUp(() async {
      HttpOverrides.global = null;
      status = HttpStatus.ok;
      authorizations = <String?>[];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest request) {
        authorizations.add(request.headers.value('authorization'));
        request.response
          ..statusCode = status
          ..write('%PDF')
          ..close();
      });
    });
    tearDown(() => server.close(force: true));

    NetworkPdfSource network({PdfDownloadCache? cache}) => NetworkPdfSource(
      Uri.parse('http://127.0.0.1:${server.port}/a.pdf'),
      headers: const <String, String>{'Authorization': 'Bearer t'},
      cache: cache,
    );

    Future<void> expectDeleted(File file) async {
      for (int i = 0; i < 50 && file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(file.existsSync(), isFalse);
    }

    test('is a temporary file until the document closes', () async {
      final FakePlatform platform = FakePlatform.install();
      final PdfDocument document = await PdfDocument.open(network());
      final File file = File(platform.opened.single.filePath!);
      expect(file.readAsStringSync(), '%PDF');
      expect(authorizations, <String>['Bearer t']);
      await document.close();
      expect(platform.documents.single.closed, isTrue);
      await expectDeleted(file);
    });

    test('leaves no file when the document does not open', () async {
      final FakePlatform platform = FakePlatform.install()
        ..openError = const PdfDocumentException(PdfDocumentError.invalid);
      await expectLater(PdfDocument.open(network()), failsWith(PdfDocumentError.invalid));
      await expectDeleted(File(platform.opened.single.filePath!));
    });

    test('comes from the cache, which keeps its file', () async {
      final FakePlatform platform = FakePlatform.install();
      final PdfDownloadCache cache = PdfDownloadCache();
      final List<PdfDocument> documents = <PdfDocument>[
        await PdfDocument.open(network(cache: cache)),
        await PdfDocument.open(network(cache: cache)),
      ];
      expect(authorizations, hasLength(1));
      final File file = File(platform.opened.last.filePath!);
      expect(platform.opened.first.filePath, file.path);
      for (final PdfDocument document in documents) {
        await document.close();
        await document.close();
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(file.existsSync(), isTrue);
      unawaited(cache.clear());
      await expectDeleted(file);
    });

    test('uses the request headers from the start of open', () async {
      FakePlatform.install();
      final Map<String, String> headers = <String, String>{'Authorization': 'first'};
      final Future<PdfDocument> opening = PdfDocument.open(
        PdfSource.network(network().url, headers: headers),
      );
      headers['Authorization'] = 'next';
      await (await opening).close();
      expect(authorizations, <String>['first']);
    });

    test('clearing during the support check prevents a late cache insertion', () async {
      final FakePlatform platform = FakePlatform.install();
      final PdfDownloadCache cache = PdfDownloadCache();
      addTearDown(cache.clear);
      final Future<PdfDocument> opening = PdfDocument.open(network(cache: cache));
      unawaited(cache.clear());
      final PdfDocument document = await opening;
      final File file = File(platform.opened.single.filePath!);
      expect(file.existsSync(), isTrue);
      await document.close();
      await expectDeleted(file);
    });

    test('clearing a shared download keeps it until the last document closes', () async {
      final FakePlatform platform = FakePlatform.install();
      final PdfDownloadCache cache = PdfDownloadCache();
      final PdfDocument first = await PdfDocument.open(network(cache: cache));
      final PdfDocument second = await PdfDocument.open(network(cache: cache));
      final File file = File(platform.opened.first.filePath!);
      unawaited(cache.clear());
      await first.close();
      expect(file.readAsStringSync(), '%PDF');
      await second.close();
      await expectDeleted(file);
    });

    test('that fails says why', () async {
      FakePlatform.install();
      status = HttpStatus.notFound;
      await expectLater(
        PdfDocument.open(network()),
        throwsA(
          isA<PdfDocumentException>()
              .having((PdfDocumentException e) => e.error, 'error', PdfDocumentError.notFound)
              .having((PdfDocumentException e) => e.message, 'message', contains('404')),
        ),
      );
    });

    test('is not downloaded where documents are unsupported', () async {
      FakePlatform.install(supported: false);
      await expectLater(PdfDocument.open(network()), failsWith(PdfDocumentError.unsupported));
      expect(authorizations, isEmpty);
    });
  });

  group('render asks for', () {
    Future<PdfPageRenderParams> requested(PdfPageRender Function(PdfDocument document) draw) async {
      final FakePlatform platform = FakePlatform.install();
      draw(await PdfDocument.open(source)).cancel();
      return platform.renders.single.params;
    }

    for (final (
          String name,
          ({double? width, double? height, Rect? crop}) arguments,
          (double scale, int x, int y, int width, int height) region,
        )
        in <(String, ({double? width, double? height, Rect? crop}), (double, int, int, int, int))>[
          ('a pixel per point', (width: null, height: null, crop: null), (1, 0, 0, 400, 600)),
          ('a width', (width: 200, height: null, crop: null), (0.5, 0, 0, 200, 300)),
          ('a height', (width: null, height: 1200, crop: null), (2, 0, 0, 800, 1200)),
          ('a box that is too wide', (width: 900, height: 300, crop: null), (0.5, 0, 0, 200, 300)),
          ('a box that is too high', (width: 200, height: 900, crop: null), (0.5, 0, 0, 200, 300)),
          ('whole pixels', (width: 199.6, height: null, crop: null), (0.5, 0, 0, 200, 300)),
          (
            'a box with fractional sides',
            (width: 150.375, height: 225.5625, crop: null),
            (150.375 / 400, 0, 0, 150, 226),
          ),
          ('at least a pixel', (width: 0.1, height: null, crop: null), (1 / 400, 0, 0, 1, 2)),
          (
            'a crop',
            (width: null, height: null, crop: const Rect.fromLTWH(10, 20, 30, 40)),
            (1, 10, 20, 30, 40),
          ),
          (
            'a crop with a width',
            (width: 90, height: null, crop: const Rect.fromLTWH(10, 20, 30, 40)),
            (3, 30, 60, 90, 120),
          ),
          (
            'a crop beyond the page',
            (width: null, height: null, crop: const Rect.fromLTWH(-10, 580, 30, 40)),
            (1, -10, 580, 30, 40),
          ),
        ]) {
      test(name, () async {
        final PdfPageRenderParams params = await requested(
          (PdfDocument document) => document.render(
            0,
            width: arguments.width,
            height: arguments.height,
            crop: arguments.crop,
          ),
        );
        expect((params.scale, params.x, params.y, params.width, params.height), region);
      });
    }

    test('the color mode, and the brightness of the device for system', () async {
      Future<PdfColorMode> mode(PdfColorMode colorMode) async => (await requested(
        (PdfDocument document) => document.render(0, colorMode: colorMode),
      )).colorMode;
      expect(await mode(PdfColorMode.sepia), PdfColorMode.sepia);
      expect(await mode(PdfColorMode.system), PdfColorMode.light);
      binding.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(binding.platformDispatcher.clearPlatformBrightnessTestValue);
      expect(await mode(PdfColorMode.system), PdfColorMode.dark);
    });
  });

  test('render rejects what cannot be drawn, without asking the engine', () async {
    final FakePlatform platform = FakePlatform.install();
    final PdfDocument document = await PdfDocument.open(source);
    for (final PdfPageRender render in <PdfPageRender>[
      document.render(1),
      document.render(-1),
      document.render(0, width: 0),
      document.render(0, height: -5),
      document.render(0, width: double.nan),
      document.render(0, width: double.infinity),
      document.render(0, width: 1e300),
      document.render(0, width: PdfDocument.maxImageSide + 1),
      document.render(0, width: 6000, height: 9000),
      document.render(0, width: 10, crop: const Rect.fromLTRB(-1e308, 0, 1e308, 1)),
      document.render(0, crop: Rect.zero),
      document.render(0, crop: const Rect.fromLTWH(400, 0, 10, 10)),
      document.render(0, crop: const Rect.fromLTWH(0, 0, double.infinity, 10)),
      document.render(0, crop: const Rect.fromLTWH(0, 0, 0.01, 0.01), width: 5000),
    ]) {
      await expectLater(render.image, failsWith(PdfDocumentError.invalidArgument));
      render.cancel();
    }
    expect(platform.renders, isEmpty);
  });

  group('an image', () {
    late LiveImages images;
    late FakePlatform platform;
    late PdfDocument document;

    setUp(() async {
      images = LiveImages();
      platform = FakePlatform.install();
      document = await PdfDocument.open(source);
    });

    test('has the pixels, and outlives the document', () async {
      final PdfPageRender render = document.render(0, width: 4);
      platform.renders.single.finish(const Color(0xFF102030));
      final ui.Image image = (await render.image)!;
      render.cancel();
      await document.close();
      expect((image.width, image.height), (4, 6));
      final ByteData pixels = (await image.toByteData())!;
      expect(pixels.buffer.asUint8List(0, 4), <int>[0x10, 0x20, 0x30, 0xFF]);
      image.dispose();
      expect(images.count, 0);
    });

    test('is null as soon as the render is cancelled', () async {
      final PdfPageRender render = document.render(0);
      render.cancel();
      expect(platform.renders.single.cancelled, isTrue);
      expect(await render.image, isNull);
    });

    test('is null when the document closes, and later ones fail', () async {
      final PdfPageRender render = document.render(0);
      await Future.wait(<Future<void>>[document.close(), document.close()]);
      expect(await render.image, isNull);
      expect(platform.renders.single.cancelled, isTrue);
      await expectLater(document.render(0).image, failsWith(PdfDocumentError.invalidArgument));
    });

    for (final (String name, void Function(PdfPageRender) stop)
        in <(String, void Function(PdfPageRender))>[
          ('cancelling', (PdfPageRender render) => render.cancel()),
          ('closing', (_) => document.close()),
        ]) {
      test('does not leak when $name at any moment', () async {
        int drawn = 0;
        int stopped = 0;
        for (int delay = 0; delay < 40; delay++) {
          document = await PdfDocument.open(source);
          final PdfPageRender render = document.render(0);
          platform.renders.single.finish();
          for (int i = 0; i < delay; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          stop(render);
          final ui.Image? image = await render.image;
          image == null ? stopped++ : drawn++;
          image?.dispose();
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(images.count, 0);
        expect(stopped, isPositive);
        expect(drawn, isPositive);
      });
    }

    test('fails with the error of the platform, and says when it is unexpected', () async {
      final PdfPageRender known = document.render(0);
      platform.renders.last.fail(const PdfDocumentException(PdfDocumentError.unsupported));
      await expectLater(known.image, failsWith(PdfDocumentError.unsupported));

      final PdfPageRender unexpected = document.render(0);
      platform.renders.last.fail(StateError('broken'));
      await expectLater(unexpected.image, failsWith(PdfDocumentError.internal));

      final PdfPageRender short = document.render(0);
      platform.renders.last.finishWith(Uint8List(8));
      await expectLater(short.image, failsWith(PdfDocumentError.internal));
    });

    test('that nobody awaits does not raise an uncaught error', () async {
      document.render(99);
      document.render(0);
      platform.renders.last.fail(const PdfDocumentException(PdfDocumentError.internal));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
  });
}
