import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(utf8.encode(key));
}

void main() {
  const Set<PdfScript> thai = <PdfScript>{PdfScript.thai};
  tearDown(PdfFonts.reset);

  test('registering the same font twice keeps one', () {
    for (int i = 0; i < 2; i++) {
      PdfFonts.register(PdfFont.asset('a.ttf', scripts: thai));
      PdfFonts.register(PdfFont.network(Uri.parse('https://example.com/a.ttf'), scripts: thai));
    }
    expect(PdfFonts.registered, hasLength(2));
    PdfFonts.register(PdfFont.asset('a.ttf', scripts: <PdfScript>{PdfScript.korean}));
    expect(PdfFonts.registered, hasLength(3));
    expect(PdfFonts.registered.first.toString(), 'PdfFont.asset(a.ttf)');
    expect(PdfFonts.registered.elementAt(1).toString(), contains('https://example.com/a.ttf'));
  });

  test('a font needs a script', () {
    expect(() => PdfFont.asset('a.ttf', scripts: <PdfScript>{}), throwsArgumentError);
  });

  test('reads assets, also of a package', () async {
    final PdfFont font = PdfFont.asset('a.ttf', package: 'fonts', scripts: thai, bundle: _Bundle());
    expect(utf8.decode(await font.load()), 'packages/fonts/a.ttf');
  });

  test('downloads a font and reports a refusal', () async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((HttpRequest request) {
      final bool allowed = request.headers.value('x-key') == '1';
      request.response
        ..statusCode = allowed ? 200 : 403
        ..add(<int>[1, 2, 3]);
      request.response.close();
    });
    final Uri url = Uri.parse('http://127.0.0.1:${server.port}/a.ttf');
    final PdfFont font = PdfFont.network(
      url,
      headers: <String, String>{'x-key': '1'},
      scripts: thai,
    );
    expect(await font.load(), <int>[1, 2, 3]);
    await expectLater(PdfFont.network(url, scripts: thai).load(), throwsA(isA<HttpException>()));
  });

  test('stops downloading what is too large for a font', () async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      final HttpResponse response = request.response;
      try {
        await response.addStream(
          Stream<List<int>>.fromIterable(
            Iterable<List<int>>.generate(80, (_) => Uint8List(1 << 20)),
          ),
        );
        await response.close();
      } on IOException {
        // The client stopped.
      }
    });
    final Uri url = Uri.parse('http://127.0.0.1:${server.port}/a.ttf');
    await expectLater(
      PdfFont.network(url, scripts: thai).load(),
      throwsA(
        isA<HttpException>().having(
          (HttpException e) => e.message,
          'message',
          contains('too large'),
        ),
      ),
    );
  });

  test('the engine relies on the order of the scripts', () {
    expect(PdfScript.values.map((PdfScript script) => script.name), <String>[
      'latin',
      'greek',
      'cyrillic',
      'hebrew',
      'arabic',
      'thai',
      'devanagari',
      'simplifiedChinese',
      'traditionalChinese',
      'japanese',
      'korean',
      'other',
    ]);
  });
}
