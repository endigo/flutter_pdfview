import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';
import 'viewer_tester.dart';

const Offset center = Offset(200, 300);

/// Five pages of 400 x 600 in a 400 x 600 view. With two per row and a gap of
/// 8, a page is 196 x 294, a row starts every 302 pixels and the last offset is 298.
void main() {
  Future<void> update(ViewerTester viewer, PdfViewSettings from, PdfViewSettings to) async {
    await viewer.controller!.updateSettings(from.updatesMap(to));
    await viewer.tester.pumpAndSettle();
  }

  List<String> pageEvents(ViewerTester viewer) =>
      viewer.events.where((String event) => event.startsWith('page ')).toList();

  group('two pages', () {
    final PdfViewSettings twoPages = PdfViewSettings(pageMode: PdfPageMode.double);

    testWidgets('the current page is the first of the pair after scrolling', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: twoPages);
      await viewer.scroll(const Offset(0, 302));
      expect(await viewer.page(), 2);
      expect(pageEvents(viewer), <String>['page 0/5', 'page 2/5']);
    });

    testWidgets('setPage, defaultPage and search keep the second page current', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(texts: <int, String>{1: 'alpha'}),
      );
      await viewer.pump(settings: PdfViewSettings(pageMode: PdfPageMode.double, defaultPage: 3));
      expect(await viewer.page(), 3);
      expect(await viewer.position(), const Offset(0, -298));
      await viewer.controller!.setPage(2);
      await tester.pumpAndSettle();
      await viewer.controller!.setPage(1, withAnimation: true);
      await tester.pumpAndSettle();
      await viewer.controller!.setPage(0);
      await tester.pumpAndSettle();
      expect(pageEvents(viewer), <String>['page 3/5', 'page 2/5', 'page 1/5', 'page 0/5']);
      await viewer.search('alpha');
      expect(await viewer.page(), 1);
    });

    testWidgets('a link makes its target page current', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(
        tester,
        engine: FakeEngine(
          links: <int, List<PdfPageLink>>{
            1: const <PdfPageLink>[PdfPageLink(rect: Rect.fromLTWH(0, 0, 400, 600), pageIndex: 3)],
          },
        ),
      );
      await viewer.pump(settings: twoPages);
      await tester.tapAt(const Offset(300, 100));
      await viewer.waitForDoubleTap();
      await tester.pumpAndSettle();
      expect(await viewer.page(), 3);
    });

    testWidgets('a swipe turns the pair', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(
        settings: PdfViewSettings(pageMode: PdfPageMode.double, swipeHorizontal: true),
      );
      await tester.flingFrom(center, const Offset(-150, 0), 1500);
      await tester.pumpAndSettle();
      expect(pageEvents(viewer), <String>['page 0/5', 'page 2/5']);
      await viewer.press(LogicalKeyboardKey.arrowRight);
      expect(await viewer.page(), 4);
      await viewer.press(LogicalKeyboardKey.arrowRight);
      expect(await viewer.page(), 4);
      await viewer.press(LogicalKeyboardKey.arrowLeft);
      expect(await viewer.page(), 2);
    });

    testWidgets('can be turned on and off without moving to another page', (
      WidgetTester tester,
    ) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfViewSettings single = PdfViewSettings(defaultPage: 1);
      await viewer.pump(settings: single);
      await update(viewer, single, twoPages);
      expect(await viewer.position(), Offset.zero);
      expect(await viewer.page(), 1);
      await update(viewer, twoPages, single);
      expect(await viewer.position(), const Offset(0, -608));
      expect(pageEvents(viewer), <String>['page 1/5']);
      expect(viewer.engine.documents, hasLength(1));
    });

    testWidgets('auto follows the width of the view', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: PdfViewSettings(pageMode: PdfPageMode.auto));
      double? scaleOf(int page) => viewer.engine.document.tasks
          .lastWhere((FakeRenderTask task) => task.request.pageIndex == page)
          .request
          .scale;
      Future<void> resize(double width) async {
        tester.view.physicalSize = Size(width, 600);
        await tester.pumpAndSettle();
      }

      expect(scaleOf(0), 1);
      await resize(599);
      expect(scaleOf(0), closeTo(599 / 400, 1e-9));
      await resize(600);
      expect(scaleOf(0), closeTo(592 / 800, 1e-9));
      expect(scaleOf(1), scaleOf(0));
      await resize(599);
      expect(await viewer.page(), 0);
      expect(pageEvents(viewer), <String>['page 0/5']);
    });
  });

  group('a change of the layout during a move', () {
    Future<void> resize(ViewerTester viewer, Size size) async {
      viewer.tester.view.physicalSize = size;
      await viewer.tester.pumpAndSettle();
    }

    testWidgets('an animated setPage still ends on its page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump();
      await viewer.controller!.setPage(3, withAnimation: true);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await resize(viewer, const Size(800, 600));
      expect(await viewer.page(), 3);
      expect(await viewer.position(), const Offset(0, -3 * 1208));
    });

    testWidgets('a page turned by a swipe is not shown halfway', (WidgetTester tester) async {
      for (final bool pageFling in <bool>[true, false]) {
        final ViewerTester viewer = ViewerTester(tester);
        await viewer.pump(settings: PdfViewSettings(swipeHorizontal: true, pageFling: pageFling));
        await tester.flingFrom(center, const Offset(-250, 0), 1500);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        await resize(viewer, const Size(500, 600));
        final int page = (await viewer.page())!;
        expect((await viewer.position()).dx, page * -508, reason: 'pageFling: $pageFling');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a jump survives a new page mode', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      final PdfViewSettings single = PdfViewSettings();
      await viewer.pump(settings: single);
      await viewer.controller!.setPage(2, withAnimation: true);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      await update(viewer, single, PdfViewSettings(pageMode: PdfPageMode.double));
      expect(await viewer.page(), 2);
      expect(await viewer.position(), const Offset(0, -298));
    });
  });

  group('right to left', () {
    final PdfViewSettings horizontal = PdfViewSettings(swipeHorizontal: true);
    final PdfViewSettings rightToLeft = PdfViewSettings(swipeHorizontal: true, rightToLeft: true);

    testWidgets('a swipe to the right turns to the next page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: rightToLeft);
      expect(await viewer.page(), 0);
      await tester.flingFrom(center, const Offset(-150, 0), 1500);
      await tester.pumpAndSettle();
      expect(await viewer.page(), 0);
      await tester.flingFrom(center, const Offset(150, 0), 1500);
      await tester.pumpAndSettle();
      expect(await viewer.page(), 1);
      expect(pageEvents(viewer), <String>['page 0/5', 'page 1/5']);
    });

    testWidgets('the left arrow and the wheel go forward', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: rightToLeft);
      await viewer.press(LogicalKeyboardKey.arrowLeft);
      expect(await viewer.page(), 1);
      await viewer.press(LogicalKeyboardKey.pageDown);
      expect(await viewer.page(), 2);
      await viewer.press(LogicalKeyboardKey.arrowRight);
      expect(await viewer.page(), 1);
      await viewer.scroll(const Offset(0, 60));
      expect(await viewer.page(), 2);
      await viewer.scroll(const Offset(60, 0));
      expect(await viewer.page(), 1);
      await viewer.press(LogicalKeyboardKey.end);
      expect(await viewer.page(), 4);
      await viewer.press(LogicalKeyboardKey.home);
      expect(await viewer.page(), 0);
    });

    testWidgets('a document that scrolls freely ends at the left', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(
        settings: PdfViewSettings(
          swipeHorizontal: true,
          rightToLeft: true,
          pageFling: false,
          pageSnap: false,
        ),
      );
      expect((await viewer.position()).dx, -4 * 408);
      await viewer.scroll(const Offset(0, 100));
      expect((await viewer.position()).dx, -4 * 408 + 100);
      await viewer.press(LogicalKeyboardKey.end);
      expect(await viewer.position(), Offset.zero);
      expect(await viewer.page(), 4);
    });

    testWidgets('can be changed without moving to another page', (WidgetTester tester) async {
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: horizontal);
      await viewer.controller!.setPage(1);
      await update(viewer, horizontal, rightToLeft);
      expect(await viewer.page(), 1);
      expect((await viewer.position()).dx, -3 * 408);
      await update(viewer, rightToLeft, horizontal);
      expect((await viewer.position()).dx, -408);
    });

    testWidgets('assistive technology scrolls the way the pages run', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final ViewerTester viewer = ViewerTester(tester);
      await viewer.pump(settings: rightToLeft);
      final int node = tester.semantics
          .find(find.byWidgetPredicate((Widget w) => w.runtimeType.toString() == 'PageSemantics'))
          .id;
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.scrollRight,
          nodeId: node,
          viewId: tester.view.viewId,
        ),
      );
      await tester.pumpAndSettle();
      expect(await viewer.page(), 1);
      handle.dispose();
    });
  });

  testWidgets('sepia tints the pages without a dark render', (WidgetTester tester) async {
    final ViewerTester viewer = ViewerTester(tester);
    final PdfViewSettings light = PdfViewSettings();
    await viewer.pump(settings: light);
    await update(viewer, light, PdfViewSettings(colorMode: PdfColorMode.sepia));
    expect(viewer.engine.document.tasks.every((FakeRenderTask t) => !t.request.dark), isTrue);
    expect(find.byType(CustomPaint).first, paints..rect(color: kPdfSepiaPaper));
  });
}
