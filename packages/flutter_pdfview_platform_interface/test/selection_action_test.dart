import 'package:flutter/services.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

const int _viewId = 11;
final MethodChannel _channel = MethodChannel('plugins.endigo.io/pdfview_$_viewId');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('selection actions', () {
    test('travel as titles, and again only when they change', () {
      final PdfViewSettings settings = PdfViewSettings(
        selectionActions: <String>['Highlight', 'Define'],
      );
      expect(settings.toMap()['selectionActions'], <String>['Highlight', 'Define']);
      expect(
        settings.updatesMap(PdfViewSettings(selectionActions: <String>['Highlight', 'Define'])),
        isEmpty,
      );
      expect(
        settings.updatesMap(PdfViewSettings(selectionActions: <String>['Define'])),
        <String, dynamic>{
          'selectionActions': <String>['Define'],
        },
      );
    });

    test('are copied, so that a list changed in place is seen as different', () {
      final List<String> titles = <String>['Highlight'];
      final PdfViewSettings before = PdfViewSettings(selectionActions: titles);
      titles.add('Define');
      expect(before.updatesMap(PdfViewSettings(selectionActions: titles)), <String, dynamic>{
        'selectionActions': titles,
      });
    });

    test('come back as an index, a title and a selection', () async {
      final List<(int, String, PdfSelection)> chosen = <(int, String, PdfSelection)>[];
      final MethodChannelPdfViewController controller = MethodChannelPdfViewController(
        _viewId,
        PdfViewCallbacks(
          onSelectionAction: (int index, String title, PdfSelection selection) =>
              chosen.add((index, title, selection)),
        ),
      );
      addTearDown(controller.dispose);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onSelectionAction', <String, Object?>{
            'index': 1,
            'title': 'Define',
            'text': 'brave',
            'areas': <Object?>[
              <String, Object?>{
                'page': 2,
                'rects': <Object?>[
                  <double>[10, 20, 60, 32],
                ],
              },
            ],
          }),
        ),
        (_) {},
      );
      expect(chosen, <(int, String, PdfSelection)>[
        (
          1,
          'Define',
          const PdfSelection(
            text: 'brave',
            areas: <PdfTextArea>[
              PdfTextArea(pageIndex: 2, rects: <Rect>[Rect.fromLTRB(10, 20, 60, 32)]),
            ],
          ),
        ),
      ]);
    });

    test('a selection without text is not one', () {
      expect(
        () => PdfSelection.fromMap(<String, Object?>{'areas': <Object?>[]}),
        throwsFormatException,
      );
      expect(PdfSelection.fromMap(<String, Object?>{'text': 'a'}).areas, isEmpty);
    });
  });

  group('page widgets', () {
    test('only implementations that say so show them', () {
      expect(MethodChannelFlutterPdfView(), isNot(isA<PdfPageWidgetsPlatform>()));
    });
  });
}
