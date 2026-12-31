import 'package:flutter/widgets.dart';
import 'package:flutter_pdfview_rust/src/viewer/scene_painter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'viewer_tester.dart';

void main() {
  testWidgets('a sharp crop hides the preview only while it covers the view', (tester) async {
    final viewer = ViewerTester(tester);
    await viewer.pump(devicePixelRatio: 2);
    await viewer.controller!.setScale(2.5);
    await tester.pumpAndSettle();

    final scene = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<ScenePainter>()
        .single;
    final tiles = scene.renderer.cache.tilesOf(0);
    final preview = tiles.singleWhere((tile) => tile.key.isPreview);
    final crop = tiles.singleWhere((tile) => !tile.key.isPreview);

    Iterable<Object?> images() {
      final canvas = TestRecordingCanvas();
      scene.paint(canvas, ViewerTester.viewSize);
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawImageRect)
          .map((call) => call.invocation.positionalArguments.first);
    }

    expect(images(), [crop.image]);
    scene.viewport.scrollTo(Offset.zero);
    expect(images(), [preview.image, crop.image]);
    await tester.pumpAndSettle();

    scene.viewport.scrollTo(Offset.zero);
    await tester.pumpAndSettle();
    const Offset corner = Offset(20, 20);
    await tester.tapAt(corner);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(corner);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(scene.viewport.zoom, inExclusiveRange(1, 2.5));
    expect(images().last, isNot(preview.image), reason: 'sharper pages stay on top on the way out');
    await tester.pumpAndSettle();
    await viewer.waitForDoubleTap();
  });
}
