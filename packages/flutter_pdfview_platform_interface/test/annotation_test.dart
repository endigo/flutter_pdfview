import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

const PdfHighlight highlight = PdfHighlight(
  id: 'a',
  pageIndex: 2,
  rects: <Rect>[Rect.fromLTRB(10, 20, 110, 32), Rect.fromLTRB(10, 34, 60.5, 46)],
);
const PdfMarker marker = PdfMarker(id: 'b', pageIndex: 0, position: Offset(50, 60), radius: 5);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PdfAnnotation', () {
    test('survives JSON', () {
      for (final PdfAnnotation annotation in <PdfAnnotation>[highlight, marker]) {
        final Object? json = jsonDecode(jsonEncode(annotation.toMap()));
        expect(PdfAnnotation.fromMap(json! as Map<String, Object?>), annotation);
      }
    });

    test('rejects what is not an annotation', () {
      final List<Map<String, Object?>> maps = <Map<String, Object?>>[
        <String, Object?>{},
        <String, Object?>{...marker.toMap(), 'type': 'stamp'},
        <String, Object?>{...marker.toMap(), 'page': -1},
        <String, Object?>{...marker.toMap(), 'radius': 0},
        <String, Object?>{...marker.toMap()}..remove('id'),
        <String, Object?>{
          ...highlight.toMap(),
          'rects': <Object?>[
            <double>[1, 2, 3],
          ],
        },
      ];
      for (final Map<String, Object?> map in maps) {
        expect(() => PdfAnnotation.fromMap(map), throwsFormatException, reason: '$map');
      }
    });

    test('tells what is at a place', () {
      expect(highlight.contains(const Offset(50, 25)), isTrue);
      expect(highlight.contains(const Offset(60, 40)), isTrue);
      expect(highlight.contains(const Offset(100, 40)), isFalse);
      expect(highlight.contains(const Offset(113, 24)), isFalse);
      expect(highlight.contains(const Offset(113, 24), tolerance: 3), isTrue);
      expect(marker.contains(const Offset(54, 63)), isTrue);
      expect(marker.contains(const Offset(55, 65)), isFalse);
      expect(marker.contains(const Offset(55, 65), tolerance: 3), isTrue);
    });
  });

  group('settings', () {
    test('notice rects the app changed in place', () {
      final List<Rect> rects = <Rect>[const Rect.fromLTRB(0, 0, 10, 10)];
      PdfViewSettings settingsWith() => PdfViewSettings(
        annotations: <PdfAnnotation>[PdfHighlight(id: 'h', pageIndex: 0, rects: rects)],
      );
      final PdfViewSettings before = settingsWith();
      rects[0] = const Rect.fromLTRB(0, 0, 20, 20);
      final Map<String, Object?> updates = before.updatesMap(settingsWith());
      expect(updates, contains('annotations'));
      expect(
        ((updates['annotations']! as List<Object?>).single! as Map<Object?, Object?>)['rects'],
        <Object?>[
          <double>[0, 0, 20, 20],
        ],
      );
      expect(
        () => (before.annotations.single as PdfHighlight).rects.add(Rect.zero),
        throwsUnsupportedError,
      );
    });

    test('send the annotations, and again only when they change', () {
      final List<PdfAnnotation> list = <PdfAnnotation>[highlight];
      final PdfViewSettings before = PdfViewSettings(annotations: list);
      expect(before.toMap()['annotations'], <Object?>[highlight.toMap()]);
      expect(before.updatesMap(PdfViewSettings(annotations: <PdfAnnotation>[highlight])), isEmpty);

      // The same list, changed in place.
      list.add(marker);
      expect(before.updatesMap(PdfViewSettings(annotations: list)), <String, Object?>{
        'annotations': <Object?>[highlight.toMap(), marker.toMap()],
      });
      expect(before.updatesMap(PdfViewSettings()), <String, Object?>{'annotations': <Object?>[]});
    });
  });

  group('getSelectedTextAreas', () {
    const MethodChannel channel = MethodChannel('plugins.endigo.io/pdfview_7');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final MethodChannelPdfViewController controller = MethodChannelPdfViewController(
      7,
      const PdfViewCallbacks(),
    );

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('reads the areas', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'getSelectedTextAreas');
        return <Object?>[
          <String, Object?>{
            'page': 1,
            'rects': <Object?>[
              <double>[1, 2, 3, 4],
            ],
          },
        ];
      });
      expect(await controller.getSelectedTextAreas(), const <PdfTextArea>[
        PdfTextArea(pageIndex: 1, rects: <Rect>[Rect.fromLTRB(1, 2, 3, 4)]),
      ]);
    });

    test('is unsupported without a text layer, and by an older viewer', () async {
      await expectLater(controller.getSelectedTextAreas(), throwsUnsupportedError);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: kPdfTextLayerUnsupportedCode),
      );
      await expectLater(controller.getSelectedTextAreas(), throwsUnsupportedError);
    });
  });
}
