import 'dart:convert';

import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('reading state round-trips as JSON and keeps bookmarks separate', () {
    final PdfReadingState state = PdfReadingState(
      page: 3,
      preferences: const PdfReaderPreferences(
        pageMode: PdfPageMode.auto,
        horizontal: true,
        rtl: true,
        fitPolicy: FitPolicy.BOTH,
        colorMode: PdfColorMode.sepia,
      ),
    ).toggleBookmark().copyWith(page: 1).toggleBookmark();
    final PdfReadingState restored = PdfReadingState.fromMap(
      jsonDecode(jsonEncode(state.toMap())) as Map<String, Object?>,
    );
    expect(restored.toMap(), state.toMap());
    expect(restored.page, 1);
    expect(restored.progress(5), .4);
    expect(restored.progress(0), 0);
    expect(restored.progress(1), 1);
    expect(restored.toggleBookmark().bookmarks, <int>{3});
    expect(restored.bookmarks, <int>{1, 3});
    expect(restored.preferences.rtl, isTrue);
  });

  test('unknown preferences and malformed bookmarks fall back safely', () {
    final PdfReadingState state = PdfReadingState.fromMap(<String, Object?>{
      'page': -1,
      'bookmarks': <Object>[1, 1, -1, '3'],
      'colorMode': 'unknown',
    });
    expect(state.page, 0);
    expect(state.bookmarks, <int>{1});
    expect(state.preferences.colorMode, PdfColorMode.system);
  });

  testWidgets('scrubbing previews locally and selects one zero-based page', (
    WidgetTester tester,
  ) async {
    final List<int> pages = <int>[];
    Widget host(int count) => MaterialApp(
      home: Scaffold(
        body: PdfPageScrubber(page: 0, pageCount: count, onPageSelected: pages.add),
      ),
    );
    await tester.pumpWidget(host(4));
    final Slider slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(2);
    await tester.pump();
    expect(tester.widget<Slider>(find.byType(Slider)).label, '3 / 4');
    expect(pages, isEmpty);
    slider.onChangeEnd!(2);
    expect(pages, <int>[2]);
    await tester.pumpWidget(host(1));
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
  });

  testWidgets('a zoom percentage scales the supplied reference', (WidgetTester tester) async {
    double? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PdfZoomPresets(baseScale: .5, onSelected: (double value) => selected = value),
        ),
      ),
    );
    await tester.tap(find.byType(PdfZoomPresets));
    await tester.pumpAndSettle();
    await tester.tap(find.text('150%'));
    await tester.pumpAndSettle();
    expect(selected, .75);
  });
}
