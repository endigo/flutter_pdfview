import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

void main() {
  testWidgets('exposes the text and links of visible pages', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(
        texts: <int, String>{0: 'First page', 1: 'Second page'},
        links: <int, List<PdfPageLink>>{
          0: const <PdfPageLink>[
            PdfPageLink(rect: Rect.fromLTWH(0, 100, 100, 50), uri: 'https://example.com/a'),
          ],
        },
      ),
    );
    await viewer.pump();
    expect(find.bySemanticsLabel('First page'), findsOneWidget);
    expect(find.bySemanticsLabel('Second page'), findsNothing);
    expect(
      tester.getSemantics(find.bySemanticsLabel('https://example.com/a')),
      isSemantics(isLink: true, hasTapAction: true),
    );
    await viewer.controller!.setPage(1);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Second page'), findsOneWidget);
    expect(find.bySemanticsLabel('First page'), findsNothing);
    handle.dispose();
  });

  testWidgets('many visible pages do not push each other out of memory', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    final ViewerTester viewer = ViewerTester(
      tester,
      engine: FakeEngine(pageSizes: List<Size>.filled(100, const Size(400, 2))),
    );
    await viewer.pump();
    expect(viewer.engine.document.textRequests.length, lessThan(150));
    handle.dispose();
  });

  testWidgets('loads no text without assistive technology', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    await viewer.pump();
    expect(viewer.engine.document.textRequests, isEmpty);
  }, semanticsEnabled: false);
}
