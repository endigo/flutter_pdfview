import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_layout.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_renderer.dart';
import 'package:flutter_pdfview_rust/src/viewer/tile_cache.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewport_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

class Rig {
  Rig({List<ui.Size>? pageSizes, this.ratio = 2}) : engine = FakeEngine(pageSizes: pageSizes) {
    document = FakeDocument(engine);
    renderer = PageRenderer(
      decodePixels: decoder.call,
      onPageError: (int page, Object error) => errors.add(page),
    )..attach(document, engine.pageSizes);
    viewport.setLayout(
      PageLayout(
        pageSizes: engine.pageSizes,
        viewport: const ui.Size(400, 600),
        fitPolicy: FitPolicy.WIDTH,
        horizontal: false,
        paged: false,
        alignment: PageAlignment.center,
        gap: 8,
      ),
      alignTop: false,
    );
  }

  final FakeEngine engine;
  final double ratio;
  final FakeDecoder decoder = FakeDecoder();
  final ViewportModel viewport = ViewportModel();
  final List<int> errors = <int>[];
  late final FakeDocument document;
  late final PageRenderer renderer;

  void update({bool settled = true, bool dark = false}) =>
      renderer.update(viewport: viewport, devicePixelRatio: ratio, dark: dark, settled: settled);

  Future<void> finish() async {
    for (int i = 0; i < 200 && !renderer.isIdle; i++) {
      await pumpEventQueue(times: 5);
    }
    expect(renderer.isIdle, isTrue);
  }

  Iterable<TileKey> get cached sync* {
    for (int page = 0; page < engine.pageSizes.length; page++) {
      yield* renderer.cache.tilesOf(page).map((Tile tile) => tile.key);
    }
  }
}

void main() {
  test('draws a whole page first, then sharp tiles of what is visible', () async {
    final Rig rig = Rig()..update();
    await rig.finish();
    final List<FakeRenderTask> tasks = rig.document.tasks;
    // 400 x 600 points at two device pixels per point.
    expect(tasks[0].request.pageIndex, 0);
    expect(tasks[0].request.height, 768);
    expect(tasks[0].request.scale, closeTo(768 / 600, 1e-9));
    expect(tasks[1].request.scale, 2);
    expect((tasks[1].request.width, tasks[1].request.height), (800, 1024));
    expect((tasks[2].request.y, tasks[2].request.height), (1024, 176));
    // The next page is only prepared, the ones after it are not touched.
    expect(tasks.map((FakeRenderTask task) => task.request.pageIndex).toSet(), <int>{0, 1});
  });

  test('fits a narrow right edge into the first column within the tile byte budget', () async {
    final Rig rig = Rig(ratio: 2.7)..update();
    await rig.finish();
    final requests = rig.document.tasks
        .map((task) => task.request)
        .where((request) => request.pageIndex == 0 && request.scale == 2.7);
    expect(requests.map((r) => (r.x, r.y, r.width, r.height)), [
      (0, 0, 1080, 970),
      (0, 970, 1080, 650),
    ]);
    rig.renderer.dispose();
  });

  test('a page that is small on screen needs no tiles', () async {
    final Rig rig = Rig(ratio: 1)..update();
    await rig.finish();
    expect(rig.cached.every((TileKey key) => key.isPreview && key.scale == 1), isTrue);
  });

  test('overlaps rendering with a bounded number of uploads', () async {
    final Rig rig = Rig(pageSizes: List<ui.Size>.filled(50, const ui.Size(400, 50)));
    final Completer<void> gate = rig.decoder.gate = Completer<void>();
    rig.update();
    await pumpEventQueue();
    expect(rig.document.tasks, hasLength(PageRenderer.maxConcurrent));
    gate.complete();
    await rig.finish();
    rig.renderer.dispose();
  });

  test('two jumps during a render send only the final destination next', () async {
    final Rig rig = Rig(pageSizes: List<ui.Size>.filled(100, const ui.Size(400, 600)));
    final Completer<void> gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    for (final int page in [20, 50]) {
      rig.viewport.scrollTo(rig.viewport.pageOffset(page));
      rig.update();
    }
    expect(rig.document.tasks.single.cancelled, isTrue);
    gate.complete();
    await rig.finish();
    expect(rig.document.tasks[1].request.pageIndex, 50);
    expect(rig.cached.any((TileKey key) => key.page < 48), isFalse);
    rig.renderer.dispose();
  });

  test('a settled zoom goes straight from the visible preview to its new tiles', () async {
    final Rig rig = Rig();
    final Completer<void> gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    rig.viewport.zoomTo(3, ui.Offset.zero);
    rig.update(settled: false);
    rig.update();
    expect(rig.document.tasks.single.cancelled, isFalse);
    gate.complete();
    await rig.finish();
    expect(rig.document.tasks[1].request.scale, 6);
    rig.renderer.dispose();
  });

  test('finishes visible tiles of the current page before switching pages', () async {
    final Rig rig = Rig();
    rig.viewport.scrollTo(const ui.Offset(0, 450));
    rig.update();
    await rig.finish();
    final requests = rig.document.tasks.map((task) => task.request);
    expect(requests.take(3).map((r) => (r.pageIndex, r.height)), [(1, 768), (1, 1024), (0, 768)]);
    expect(requests.skip(3).any((r) => r.pageIndex == 1 && r.y == 1024), isTrue);
    rig.renderer.dispose();
  });

  test('only visible previews start during a zoom', () async {
    final Rig rig = Rig()..update(settled: false);
    await rig.finish();
    expect(rig.document.tasks.single.request.pageIndex, 0);
    expect(rig.cached.single.isPreview, isTrue);
    rig.renderer.dispose();
  });

  test('renders anew only once a zoom has settled', () async {
    final Rig rig = Rig()..update();
    await rig.finish();
    final int before = rig.document.tasks.length;
    rig.viewport.zoomTo(3, ui.Offset.zero);
    rig.update(settled: false);
    await rig.finish();
    expect(rig.document.tasks, hasLength(before));
    expect(rig.cached.any((TileKey key) => key.scale == 2), isTrue);

    rig.update();
    await rig.finish();
    rig.update();
    expect(rig.document.tasks.length, greaterThan(before));
    // The tiles of the old zoom are gone, the preview is still useful.
    expect(
      rig.cached.where((TileKey key) => !key.isPreview).map((TileKey key) => key.scale).toSet(),
      <double>{6},
    );
    expect(rig.cached.any((TileKey key) => key.isPreview), isTrue);
  });

  test('changing the color mode replaces every image', () async {
    final Rig rig = Rig()..update();
    await rig.finish();
    final int count = rig.cached.length;
    rig.update(dark: true);
    expect(rig.decoder.alive, 0);
    await rig.finish();
    expect(rig.cached.every((TileKey key) => key.dark), isTrue);
    expect(rig.cached, hasLength(count));
    expect(rig.document.tasks.last.request.dark, isTrue);
  });

  test('reports a page that fails once and goes on with the others', () async {
    final Rig rig = Rig()..engine.brokenPages.add(0);
    for (int i = 0; i < 3; i++) {
      rig.update();
      await rig.finish();
    }
    expect(rig.errors, <int>[0]);
    expect(rig.cached.map((TileKey key) => key.page).toSet(), <int>{1});
  });

  test('disposing while images decode leaks none', () async {
    final Rig rig = Rig();
    final Completer<void> gate = rig.decoder.gate = Completer<void>();
    rig.update();
    await pumpEventQueue();
    rig.renderer.dispose();
    gate.complete();
    await pumpEventQueue();
    expect(rig.decoder.images, isNotEmpty);
    expect(rig.decoder.alive, 0);
  });

  test('scrolling through 1000 pages of mixed sizes touches only pages near the view', () async {
    final math.Random random = math.Random(3);
    final Rig rig = Rig(
      pageSizes: List<ui.Size>.generate(
        1000,
        (_) => ui.Size(200 + random.nextInt(800).toDouble(), 200 + random.nextInt(1000).toDouble()),
      ),
    );
    for (final int page in <int>[0, 400, 999, 3]) {
      rig.viewport.scrollTo(rig.viewport.pageOffset(page));
      rig.update();
      await rig.finish();
    }
    final Set<int> pages = <int>{
      for (final FakeRenderTask task in rig.document.tasks) task.request.pageIndex,
    };
    expect(pages.length, lessThan(40));
    expect(rig.document.textRequests, isEmpty);
    rig.renderer.dispose();
    expect(rig.decoder.alive, 0);
  });
}
