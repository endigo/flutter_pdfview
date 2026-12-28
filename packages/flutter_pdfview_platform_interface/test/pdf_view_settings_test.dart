import 'dart:ui' show Color;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _Downloading implements PdfPartialDocument {
  @override
  void complete(String filePath) {}

  @override
  Future<void> close() async {}
}

void main() {
  test('a document that is still downloading is not sent to native views', () {
    final PdfPartialDocument document = _Downloading();
    final PdfViewCreationParams params = PdfViewCreationParams(
      partialDocument: document,
      settings: PdfViewSettings(),
    );
    expect(params.partialDocument, same(document));
    expect(params.toMap().keys, isNot(contains('partialDocument')));
  });

  group('PdfViewSettings.toMap', () {
    test('serializes every setting under its wire-format key', () {
      final PdfViewSettings settings = PdfViewSettings(
        enableSwipe: true,
        swipeHorizontal: false,
        pageMode: PdfPageMode.auto,
        rtl: true,
        enableDoubleTap: false,
        animatePageChanges: false,
        showScrollIndicators: true,
        password: 'hunter2',
        nightMode: false,
        colorMode: PdfColorMode.dark,
        autoSpacing: true,
        spacing: 12,
        pageFling: false,
        pageSnap: true,
        enableAntialiasing: false,
        useBestQuality: true,
        enableRenderDuringScale: false,
        thumbnailRatio: 0.8,
        defaultPage: 3,
        fitPolicy: FitPolicy.BOTH,
        pageAlignment: PageAlignment.top,
        preventLinkNavigation: true,
        backgroundColor: const Color(0xFF102030),
        maxZoom: 4,
        minZoom: 1,
        enableTextSelection: false,
        enableCopy: false,
      );

      expect(settings.toMap(), <String, dynamic>{
        'enableSwipe': true,
        'swipeHorizontal': false,
        'pageMode': 'auto',
        'rtl': true,
        'enableDoubleTap': false,
        'animatePageChanges': false,
        'showScrollIndicators': true,
        'password': 'hunter2',
        'nightMode': false,
        'colorMode': 'dark',
        'autoSpacing': true,
        'spacing': 12,
        'pageFling': false,
        'pageSnap': true,
        'enableAntialiasing': false,
        'useBestQuality': true,
        'enableRenderDuringScale': false,
        'thumbnailRatio': 0.8,
        'defaultPage': 3,
        'fitPolicy': 'FitPolicy.BOTH',
        'pageAlignment': 'PageAlignment.top',
        'preventLinkNavigation': true,
        'backgroundColor': 0xFF102030,
        'maxZoom': 4.0,
        'minZoom': 1.0,
        'enableTextSelection': false,
        'enableCopy': false,
        'annotations': <Object?>[],
        'selectionActions': <String>[],
      });
    });

    test('shows one page, left to right, unless told otherwise', () {
      final Map<String, dynamic> map = PdfViewSettings().toMap();
      expect(map['pageMode'], 'single');
      expect(map['rtl'], isFalse);
      expect(map['enableDoubleTap'], isTrue);
      expect(map['animatePageChanges'], isTrue);
    });

    test('rejects an unresolved system color mode', () {
      expect(() => PdfViewSettings(colorMode: PdfColorMode.system), throwsA(isA<AssertionError>()));
    });
  });

  group('PdfViewSettings.updatesMap', () {
    test('reports only the settings that actually differ', () {
      final PdfViewSettings a = PdfViewSettings(enableSwipe: true, pageFling: true, maxZoom: 4);
      final PdfViewSettings b = PdfViewSettings(enableSwipe: false, pageFling: true, maxZoom: 4);
      expect(a.updatesMap(b), <String, dynamic>{'enableSwipe': false});
    });

    test('omits settings the native side cannot update in place', () {
      // swipeHorizontal, defaultPage, fitPolicy, autoSpacing and spacing are
      // creation-time only.
      final PdfViewSettings a = PdfViewSettings(
        swipeHorizontal: false,
        defaultPage: 0,
        fitPolicy: FitPolicy.WIDTH,
        autoSpacing: true,
        spacing: 0,
      );
      final PdfViewSettings b = PdfViewSettings(
        swipeHorizontal: true,
        defaultPage: 7,
        fitPolicy: FitPolicy.HEIGHT,
        autoSpacing: false,
        spacing: 16,
      );
      expect(a.updatesMap(b), isEmpty);
    });

    test('serializes a changed color mode by name', () {
      final PdfViewSettings a = PdfViewSettings(colorMode: PdfColorMode.light);
      final PdfViewSettings b = PdfViewSettings(colorMode: PdfColorMode.dark);
      expect(a.updatesMap(b), <String, dynamic>{'colorMode': 'dark'});
    });

    test('reports a changed page mode and direction', () {
      final PdfViewSettings a = PdfViewSettings();
      final PdfViewSettings b = PdfViewSettings(pageMode: PdfPageMode.double, rtl: true);
      expect(a.updatesMap(b), <String, dynamic>{'pageMode': 'double', 'rtl': true});
      expect(b.updatesMap(b), isEmpty);
    });

    test('sends enableDoubleTap and animatePageChanges when they change', () {
      final PdfViewSettings a = PdfViewSettings();
      final PdfViewSettings b = PdfViewSettings(enableDoubleTap: false, animatePageChanges: false);
      expect(a.updatesMap(b), <String, dynamic>{
        'enableDoubleTap': false,
        'animatePageChanges': false,
      });
      expect(b.updatesMap(a), <String, dynamic>{
        'enableDoubleTap': true,
        'animatePageChanges': true,
      });
    });

    test('color modes keep their index, which apps may have stored', () {
      expect(PdfColorMode.values, <PdfColorMode>[
        PdfColorMode.light,
        PdfColorMode.dark,
        PdfColorMode.system,
        PdfColorMode.sepia,
      ]);
    });

    test('serializes sepia by name', () {
      final PdfViewSettings a = PdfViewSettings();
      final PdfViewSettings b = PdfViewSettings(colorMode: PdfColorMode.sepia);
      expect(a.updatesMap(b), <String, dynamic>{'colorMode': 'sepia'});
    });

    test('sends a new background color as ARGB32', () {
      final PdfViewSettings a = PdfViewSettings(backgroundColor: const Color(0xFF000000));
      final PdfViewSettings b = PdfViewSettings(backgroundColor: const Color(0xFF112233));
      expect(a.updatesMap(b), <String, dynamic>{'backgroundColor': 0xFF112233});
    });

    test('omits a background color cleared back to null', () {
      // Natives keep the previous color; sending null would leave it on screen
      // anyway, so the key is deliberately absent rather than present-with-null.
      final PdfViewSettings a = PdfViewSettings(backgroundColor: const Color(0xFF112233));
      final PdfViewSettings b = PdfViewSettings();
      expect(a.updatesMap(b), isEmpty);
    });
  });

  group('PdfViewCreationParams', () {
    test('merges the document source with the settings', () {
      final PdfViewCreationParams params = PdfViewCreationParams(
        filePath: '/tmp/demo.pdf',
        settings: PdfViewSettings(defaultPage: 2, colorMode: PdfColorMode.light),
      );

      final Map<String, dynamic> map = params.toMap();
      expect(map['filePath'], '/tmp/demo.pdf');
      expect(map['pdfData'], isNull);
      expect(map['assetPath'], isNull);
      expect(map['defaultPage'], 2);
      expect(map['colorMode'], 'light');
    });

    test('sends an asset as its key, for the implementation to resolve', () {
      final Map<String, dynamic> map = PdfViewCreationParams(
        assetPath: 'assets/manual.pdf',
        settings: PdfViewSettings(),
      ).toMap();
      expect(map['assetPath'], 'assets/manual.pdf');
      expect(map['filePath'], isNull);
      expect(map['pdfData'], isNull);
    });
  });
}
