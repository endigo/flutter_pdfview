import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lays [text] out from (20, 20) with characters of 10 x 12 points, one line every
/// 20 points. Spaces and line ends draw nothing.
PdfTextPage _layOut(String text) {
  final List<Rect> boxes = <Rect>[];
  int column = 0;
  int line = 0;
  for (final String character in text.split('')) {
    boxes.add(
      character.trim().isEmpty
          ? Rect.zero
          : Rect.fromLTWH(20 + column * 10, 20 + line * 20, 10, 12),
    );
    column = character == '\n' ? 0 : column + 1;
    line += character == '\n' ? 1 : 0;
  }
  return PdfTextPage(text: text, boxes: boxes);
}

Offset _center(int column, {int line = 0}) => Offset(25 + column * 10, 26 + line * 20);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final PdfTextPage text = _layOut("Hello world\nit's fine");

  group('characterAt', () {
    test('finds the character under or just beside a place', () {
      expect(text.characterAt(_center(1)), 1);
      expect(text.characterAt(_center(2, line: 1)), 14);
      expect(text.characterAt(const Offset(19.5, 26)), 0);
      expect(text.characterAt(const Offset(17, 26)), isNull);
      expect(text.characterAt(const Offset(17, 26), slop: 4), 0);
      expect(text.characterAt(const Offset(300, 300)), isNull);
    });

    test('prefers the character under the place over one beside it', () {
      expect(text.characterAt(const Offset(30.5, 26)), 1);
      expect(text.characterAt(const Offset(79, 26), slop: 20), 6);
    });
  });

  group('wordAt', () {
    test('finds words, also with an apostrophe', () {
      expect(text.wordAt(_center(2)), (start: 0, end: 5));
      expect(text.wordAt(_center(8)), (start: 6, end: 11));
      expect(text.wordAt(_center(2, line: 1)), (start: 12, end: 16));
      expect(_layOut('\u{0441}\u{043B}\u{043E}\u{0432}\u{043E}!').wordAt(_center(1)), (
        start: 0,
        end: 5,
      ));
    });

    test('gives a character that is not part of a word on its own', () {
      expect(_layOut('a, b').wordAt(_center(1)), (start: 1, end: 2));
      expect(text.wordAt(const Offset(300, 300)), isNull);
    });

    test('never splits a surrogate pair', () {
      const Rect box = Rect.fromLTWH(10, 0, 10, 10);
      const PdfTextPage emoji = PdfTextPage(
        text: 'a\u{1F600}b',
        boxes: <Rect>[Rect.fromLTWH(0, 0, 10, 10), box, box, Rect.fromLTWH(20, 0, 10, 10)],
      );
      expect(emoji.wordAt(const Offset(15, 5)), (start: 1, end: 3));
    });
  });

  group('rectsOf', () {
    test('joins a line and separates lines', () {
      expect(text.rectsOf(3, 15), const <Rect>[
        Rect.fromLTWH(50, 20, 80, 12),
        Rect.fromLTWH(20, 40, 30, 12),
      ]);
      expect(text.rectsOf(5, 6), isEmpty);
      expect(text.rectsOf(-5, 1000), hasLength(2));
    });

    test('separates lines of one character', () {
      expect(_layOut('a\nb').rectsOf(0, 3), hasLength(2));
    });

    test('separates lines next to each other, as in text that is turned', () {
      const PdfTextPage turned = PdfTextPage(
        text: 'A\nB',
        boxes: <Rect>[Rect.fromLTWH(20, 20, 12, 8), Rect.zero, Rect.fromLTWH(34, 20, 12, 8)],
      );
      expect(turned.rectsOf(0, 3), <Rect>[turned.boxes.first, turned.boxes.last]);
    });

    test('joins lines that run down or up the page', () {
      PdfTextPage sideways(double step) => PdfTextPage(
        text: 'ab cd\nef',
        boxes: <Rect>[
          for (final (double column, int row) in <(double, int)>[(0, 0), (0, 1)])
            Rect.fromLTWH(100 + column, 200 + row * step, 12, 10),
          Rect.zero,
          for (final int row in <int>[3, 4]) Rect.fromLTWH(100, 200 + row * step, 12, 10),
          Rect.zero,
          for (final int row in <int>[0, 1]) Rect.fromLTWH(80, 200 + row * step, 12, 10),
        ],
      );
      expect(sideways(10).rectsOf(0, 8), const <Rect>[
        Rect.fromLTRB(100, 200, 112, 250),
        Rect.fromLTRB(80, 200, 92, 220),
      ]);
      expect(sideways(-10).rectsOf(0, 8), const <Rect>[
        Rect.fromLTRB(100, 160, 112, 210),
        Rect.fromLTRB(80, 190, 92, 210),
      ]);
    });
  });

  group('packed text', () {
    test('has the boxes of its edges', () {
      final PdfTextPage packed = PdfTextPage.packed(
        text: 'ab',
        edges: Float32List.fromList(<double>[1, 2, 3, 4, 5, 6, 7, 8]),
      );
      expect(packed.boxes, const <Rect>[Rect.fromLTRB(1, 2, 3, 4), Rect.fromLTRB(5, 6, 7, 8)]);
      expect(() => packed.boxes[0] = Rect.zero, throwsUnsupportedError);
      expect(() => packed.boxes.clear(), throwsUnsupportedError);
    });

    test('needs four edges for each code unit', () {
      expect(() => PdfTextPage.packed(text: 'ab', edges: Float32List(4)), throwsFormatException);
    });
  });

  test('page positions are equal by value', () {
    // ignore: prefer_const_constructors, to compare two instances.
    final PdfPagePosition position = PdfPagePosition(pageIndex: 1, position: Offset(2, 3));
    expect(position, const PdfPagePosition(pageIndex: 1, position: Offset(2, 3)));
    expect(position.hashCode, const PdfPagePosition(pageIndex: 1, position: Offset(2, 3)).hashCode);
    expect(position, isNot(const PdfPagePosition(pageIndex: 0, position: Offset(2, 3))));
    expect(position, isNot(const PdfPagePosition(pageIndex: 1, position: Offset(3, 2))));
  });

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('documents channel', () {
    final List<MethodCall> calls = <MethodCall>[];

    Future<PdfPlatformDocument> open({bool hasText = true, Object? Function()? pageText}) {
      calls.clear();
      messenger.setMockMethodCallHandler(kPdfDocumentsChannel, (MethodCall call) async {
        calls.add(call);
        return switch (call.method) {
          'open' => <String, Object?>{
            'id': 7,
            'pageSizes': Float64List.fromList(<double>[595, 842]),
            if (hasText) 'hasText': true,
          },
          'pageText' => pageText!(),
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(kPdfDocumentsChannel, null));
      return MethodChannelFlutterPdfView().openDocument(const PdfDocumentParams(filePath: 'a.pdf'));
    }

    Matcher throwsError(PdfDocumentError error) =>
        throwsA(isA<PdfDocumentException>().having((e) => e.error, 'error', error));

    test('reads the text of a page', () async {
      final PdfPlatformDocument document = await open(
        pageText: () => <String, Object?>{
          'text': 'a',
          'boxes': Float32List.fromList(<double>[1, 2, 3, 4]),
        },
      );
      final PdfTextPage page = await (document as PdfTextPlatformDocument).pageText(3);
      expect(page.text, 'a');
      expect(page.boxes, const <Rect>[Rect.fromLTRB(1, 2, 3, 4)]);
      expect(calls.last.arguments, <String, Object?>{'id': 7, 'pageIndex': 3});
    });

    test('has no text when the native side does not say so', () async {
      expect(await open(hasText: false), isNot(isA<PdfTextPlatformDocument>()));
    });

    test('is unsupported when the native side cannot read text after all', () async {
      for (final Object error in <Object>[
        MissingPluginException(),
        PlatformException(code: 'unsupported'),
      ]) {
        final PdfPlatformDocument document = await open(pageText: () => throw error);
        await expectLater(
          (document as PdfTextPlatformDocument).pageText(0),
          throwsUnsupportedError,
        );
      }
    });

    test('says why a page has no text', () async {
      Object? Function() reply = () => throw PlatformException(code: 'invalidArgument');
      final PdfPlatformDocument document = await open(pageText: () => reply());
      final PdfTextPlatformDocument texts = document as PdfTextPlatformDocument;
      await expectLater(texts.pageText(9), throwsError(PdfDocumentError.invalidArgument));
      reply = () => <String, Object?>{'text': 'ab', 'boxes': Float32List(4)};
      await expectLater(texts.pageText(0), throwsError(PdfDocumentError.internal));
      await document.close();
      calls.clear();
      await expectLater(texts.pageText(0), throwsError(PdfDocumentError.invalidArgument));
      expect(calls, isEmpty);
    });
  });

  group('view channel', () {
    const MethodChannel channel = MethodChannel('plugins.endigo.io/pdfview_9');
    const PdfPagePosition place = PdfPagePosition(pageIndex: 2, position: Offset(30, 40));
    late MethodChannelPdfViewController controller;

    setUp(() => controller = MethodChannelPdfViewController(9, const PdfViewCallbacks()));
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('converts places both ways', () async {
      final List<MethodCall> calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        return call.method == 'viewToPage'
            ? <String, Object?>{'page': 2, 'x': 30.0, 'y': 40}
            : <String, Object?>{'x': -5.5, 'y': 1000};
      });
      expect(await controller.viewToPage(const Offset(1, 2)), place);
      expect(await controller.pageToView(place), const Offset(-5.5, 1000));
      expect(calls.first.arguments, <String, Object?>{'x': 1.0, 'y': 2.0});
      expect(calls.last.arguments, <String, Object?>{'page': 2, 'x': 30.0, 'y': 40.0});
    });

    test('is null where the native side finds nothing', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await controller.viewToPage(Offset.zero), isNull);
      expect(await controller.pageToView(place), isNull);
    });

    test('waits for the moves asked for before', () async {
      final List<String> calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call.method);
        return call.method.startsWith('set') ? true : null;
      });
      final Future<void> moved = Future.wait(<Future<bool>>[
        controller.setPosition(Offset.zero),
        controller.setPosition(const Offset(0, -10)),
        controller.setScale(2),
      ]);
      await controller.viewToPage(Offset.zero);
      await moved;
      expect(calls.last, 'viewToPage');
    });

    test('is unsupported by a native side that does not know the methods', () async {
      await expectLater(controller.viewToPage(Offset.zero), throwsUnsupportedError);
      await expectLater(controller.pageToView(place), throwsUnsupportedError);
    });
  });
}
