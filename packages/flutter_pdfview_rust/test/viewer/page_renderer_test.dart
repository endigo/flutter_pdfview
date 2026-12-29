import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart' show PdfViewActivity;
import 'package:flutter_pdfview_rust/src/viewer/page_layout.dart';
import 'package:flutter_pdfview_rust/src/viewer/page_renderer.dart';
import 'package:flutter_pdfview_rust/src/viewer/tile_cache.dart';
import 'package:flutter_pdfview_rust/src/viewer/viewport_model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_engine.dart';

class Rig {
  Rig({List<ui.Size>? pageSizes, this.ratio = 2, ui.Size size = const ui.Size(400, 600)})
    : engine = FakeEngine(pageSizes: pageSizes) {
    document = FakeDocument(engine);
    renderer = PageRenderer(
      decodePixels: decoder.call,
      onPageError: (int page, Object error) => errors.add(page),
    )..attach(document, engine.pageSizes);
    viewport.setLayout(
      PageLayout(
        pageSizes: engine.pageSizes,
        viewport: size,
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

  void update({bool settled = true, bool dark = false, bool opening = false}) => renderer.update(
    viewport: viewport,
    devicePixelRatio: ratio,
    dark: dark,
    settled: settled,
    opening: opening,
  );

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

class _ActivityDocument extends FakeDocument implements PdfViewActivity {
  _ActivityDocument(super.engine);

  int updates = 0;

  @override
  void deferIdleWork() => updates++;
}

void main() {
  test('a cached viewport update still defers idle work', () async {
    final rig = Rig();
    addTearDown(rig.renderer.dispose);
    final document = _ActivityDocument(rig.engine);
    rig.renderer.attach(document, rig.engine.pageSizes);
    rig.update();
    await rig.finish();
    final renders = document.tasks.length;
    rig.update();
    expect(document.tasks, hasLength(renders));
    expect(document.updates, 2);
  });

  test('a settled fit sheds old pages and keeps the last turn and the next fit', () async {
    final rig = Rig(ratio: 1);
    addTearDown(rig.renderer.dispose);
    rig.decoder.realSize = true;
    for (int page = 0; page < 4; page++) {
      rig.viewport.scrollTo(rig.viewport.pageOffset(page));
      rig.update();
      await rig.finish();
      rig.update();
    }
    expect(rig.cached.map((key) => key.page), [2, 3]);
    expect(rig.decoder.alive, 2);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await rig.finish();
    expect(rig.cached.map((key) => key.page), [2, 3, 4]);
    rig.viewport.scrollTo(rig.viewport.pageOffset(4));
    rig.update();
    await rig.finish();
    expect(rig.document.tasks.map((task) => task.request.pageIndex), [0, 1, 2, 3, 4]);
  });

  test('opening starts the fitted page immediately', () async {
    final Rig rig = Rig()..update(opening: true);
    await rig.finish();
    final requests = rig.document.tasks.map((task) => task.request);
    expect(requests.map((r) => (r.pageIndex, r.width, r.height)), [(0, 800, 1200)]);
    rig.renderer.dispose();
  });

  test('a slow page never delays another page with a duplicate render', () async {
    final rig = Rig();
    addTearDown(rig.renderer.dispose);
    final gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    gate.complete();
    await rig.finish();
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    rig.update();
    await rig.finish();
    expect(rig.document.tasks.map((task) => task.request.height), [1200, 1200]);
  });

  test('a slow revisit can show a cached thumbnail without a second draw', () async {
    final rig = Rig();
    addTearDown(rig.renderer.dispose);
    rig.decoder.realSize = true;
    var gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    gate.complete();
    await rig.finish();
    rig.renderer.cache.clear();
    gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    expect(rig.cached, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(rig.renderer.cache.tilesOf(0).single.image.height, 192);
    gate.complete();
    await rig.finish();
    expect(rig.document.tasks, hasLength(2));
    expect(rig.renderer.cache.tilesOf(0).single.image.height, 1200);
  });

  Future<Rig> revisitSlowFit(WidgetTester tester) async {
    final rig = Rig();
    rig.decoder.realSize = true;
    final gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    await tester.pump(const Duration(milliseconds: 151));
    gate.complete();
    await tester.pump();
    rig.renderer.cache.clear();
    rig.engine.renderGate = Completer<void>();
    rig.update();
    return rig;
  }

  testWidgets('a pinch keeps the slow-fit thumbnail until the zoom is drawn', (tester) async {
    final rig = await revisitSlowFit(tester);
    await tester.pump(const Duration(milliseconds: 151));
    final tile = rig.renderer.cache.tilesOf(0).single;
    expect(tile.image.height, 192);
    rig.viewport.zoomTo(1.5, const ui.Offset(200, 300));
    rig.update(settled: false);
    expect(rig.renderer.cache.pinned, contains(tile.key));
    rig.engine.renderGate!.complete();
    await tester.pump();
    expect(rig.renderer.cache.tilesOf(0).single, same(tile));
    expect(tile.image.debugDisposed, isFalse);
    rig.update();
    await tester.pump();
    expect(rig.renderer.cache.tilesOf(0).any((t) => !t.key.isPreview), isTrue);
    rig.renderer.dispose();
    expect(tile.image.debugDisposed, isTrue);
  });

  testWidgets('dispose cancels a slow-fit timer before the engine replies', (tester) async {
    final rig = await revisitSlowFit(tester);
    rig.renderer.dispose();
    expect(rig.document.tasks.last.cancelled, isTrue);
  });

  testWidgets('a thumbnail error leaves the sharp image owned by the cache', (tester) async {
    final rig = Rig();
    final sizes = rig.engine.pageSizes.toList();
    rig.renderer.attach(rig.document, sizes);
    rig.decoder.realSize = true;
    final gate = rig.decoder.gate = Completer<void>();
    rig.update();
    await tester.pump(const Duration(milliseconds: 151));
    sizes.clear();
    gate.complete();
    await tester.pump();
    expect(rig.renderer.cache.tilesOf(0).single.image, same(rig.decoder.images.single));
    rig.renderer.dispose();
    expect(rig.decoder.alive, 0);
  });

  testWidgets('a page removed during a slow upload releases its image', (tester) async {
    final rig = Rig();
    rig.decoder.realSize = true;
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    final gate = rig.decoder.gate = Completer<void>();
    rig.update();
    await tester.pump(const Duration(milliseconds: 151));
    rig.renderer.attach(rig.document, rig.engine.pageSizes.take(2).toList());
    gate.complete();
    await tester.pump();
    expect(rig.decoder.images, isNotEmpty);
    expect(rig.decoder.alive, 0);
    expect(rig.renderer.cache.tilesOf(3), isEmpty);
    rig.renderer.dispose();
  });

  test('a jump after an idle fit starts at full resolution', () async {
    final rig = Rig();
    addTearDown(rig.renderer.dispose);
    final gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    await Future<void>.delayed(const Duration(milliseconds: 70));
    gate.complete();
    await rig.finish();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await rig.finish();
    expect(rig.document.tasks.last.request.background, isTrue);
    rig.viewport.scrollTo(rig.viewport.pageOffset(4));
    rig.update();
    await rig.finish();
    final draws = rig.document.tasks.map((task) => task.request).where((r) => r.pageIndex == 4);
    expect(draws.map((r) => r.height), [1200]);
  });

  test('discarding a changed page cancels the pending idle timer', () async {
    final rig = Rig()..update();
    addTearDown(rig.renderer.dispose);
    await rig.finish();
    rig.renderer.forget({1});
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(rig.document.tasks, hasLength(1));
  });

  test('memory pressure keeps visible pages and discards idle work', () async {
    final rig = Rig()..update();
    addTearDown(rig.renderer.dispose);
    await rig.finish();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await rig.finish();
    expect(rig.renderer.cache.tilesOf(1), isNotEmpty);
    rig.renderer.didHaveMemoryPressure();
    expect(rig.renderer.cache.tilesOf(1), isEmpty);
    expect(rig.renderer.cache.tilesOf(0), isNotEmpty);
  });

  test('a pause prepares one page and turning reuses it', () async {
    final rig = Rig()..update();
    addTearDown(rig.renderer.dispose);
    await rig.finish();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await rig.finish();
    expect(rig.document.tasks.map((task) => task.request.pageIndex), [0, 1]);
    expect(rig.document.tasks.last.request.background, isTrue);
    rig.viewport.scrollTo(rig.viewport.pageOffset(1));
    rig.update();
    await rig.finish();
    expect(rig.document.tasks.where((t) => t.request.pageIndex == 1), hasLength(1));
  });

  testWidgets('a prepared page gains priority and a thumbnail timer when shown', (tester) async {
    final rig = Rig();
    rig.decoder.realSize = true;
    rig.viewport.scrollTo(rig.viewport.pageOffset(1));
    final gate = rig.engine.renderGate = Completer<void>();
    rig.update();
    await tester.pump(const Duration(milliseconds: 151));
    gate.complete();
    await tester.pump();
    rig.renderer.cache.clear();
    rig.viewport.scrollTo(rig.viewport.pageOffset(0));
    rig.update();
    await tester.pump();
    rig.engine.renderGate = Completer<void>();
    await tester.pump(const Duration(milliseconds: 201));
    final task = rig.document.tasks.last;
    expect(task.request.background, isTrue);
    expect(task.request.pageIndex, 1);
    rig.viewport.scrollTo(rig.viewport.pageOffset(1));
    rig.update();
    expect(task.promoted, isTrue);
    expect(task.cancelled, isFalse);
    await tester.pump(const Duration(milliseconds: 151));
    expect(rig.renderer.cache.tilesOf(1).single.image.height, 192);
    rig.engine.renderGate!.complete();
    await tester.pump();
    expect(rig.renderer.cache.tilesOf(1).single.image.height, 1200);
    expect(rig.document.tasks, hasLength(3));
    rig.renderer.dispose();
  });

  testWidgets('a cancelled preparation immediately yields its slot to a jump', (tester) async {
    final rig = Rig()..update();
    await tester.pump();
    final gate = rig.engine.renderGate = Completer<void>();
    await tester.pump(const Duration(milliseconds: 201));
    final pending = rig.document.tasks.last;
    expect(pending.request.pageIndex, 1);
    rig.engine.renderGate = null;
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    rig.update();
    await tester.pump();
    expect(pending.cancelled, isTrue);
    expect(rig.renderer.cache.tilesOf(3), isNotEmpty);
    gate.complete();
    await tester.pump();
    expect(rig.renderer.cache.tilesOf(1), isEmpty);
    rig.renderer.dispose();
  });

  test('a jump immediately cancels a speculative draw and skips its upload', () async {
    final rig = Rig()..update();
    addTearDown(rig.renderer.dispose);
    await rig.finish();
    final gate = rig.engine.renderGate = Completer<void>();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final pending = rig.document.tasks.last;
    expect(pending.request.background, isTrue);
    rig.viewport.scrollTo(rig.viewport.pageOffset(4));
    rig.update();
    expect(pending.cancelled, isTrue);
    gate.complete();
    await rig.finish();
    expect(rig.renderer.cache.tilesOf(1), isEmpty);
    expect(rig.errors, isEmpty);
  });

  test('a jump waits for scrolling before prefetching', () async {
    final Rig rig = Rig(ratio: 2.7)..update();
    await rig.finish();
    final gate = rig.decoder.gate = Completer<void>();
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    rig.update();
    await pumpEventQueue();
    final requests = rig.document.tasks.map((task) => task.request);
    expect(requests.map((r) => (r.pageIndex, r.width, r.height)), [
      (0, 1080, 1620),
      (3, 1080, 1620),
    ]);
    gate.complete();
    await rig.finish();
    expect(requests.map((r) => r.pageIndex), [0, 3]);
    rig.viewport.scrollTo(rig.viewport.offset + const ui.Offset(0, 2));
    rig.update();
    await rig.finish();
    expect(requests.map((r) => r.pageIndex), containsAll([2, 4]));
    rig.renderer.dispose();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('tall crops dispatch two adjoining bands at once on ${platform.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final rig = Rig(pageSizes: const [ui.Size(595, 842)], size: const ui.Size(360, 800), ratio: 3)
        ..update();
      await rig.finish();
      final gate = rig.engine.renderGate = Completer<void>();
      rig.viewport.zoomTo(2.5, const ui.Offset(180, 400));
      rig.update();
      final requests = rig.document.tasks.skip(1).map((task) => task.request);
      expect(requests, hasLength(2));
      final top = requests.first;
      final bottom = requests.last;
      expect((top.x, top.width), (bottom.x, bottom.width));
      expect(top.y + top.height, bottom.y);
      expect(top.y, lessThanOrEqualTo(710));
      expect(bottom.y + bottom.height, greaterThanOrEqualTo(3110));
      gate.complete();
      await rig.finish();
      rig.viewport.scrollTo(rig.viewport.maxOffset);
      rig.update();
      await rig.finish();
      expect(requests.where((r) => r.x == top.x && r.y == bottom.y), hasLength(1));
      rig.renderer.dispose();
    }, skip: kIsWeb);
  }

  test('a desktop zoom uses one tile and panning adds only adjacent tiles', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final Rig rig = Rig(
      pageSizes: const [ui.Size(595, 842)],
      size: const ui.Size(360, 800),
      ratio: 3,
    )..update();
    await rig.finish();
    rig.viewport.zoomTo(2.5, const ui.Offset(180, 400));
    rig.update();
    await rig.finish();
    final requests = rig.document.tasks.skip(1).map((task) => task.request);
    final first = requests.single;
    expect(first.scale, closeTo(2700 / 595, 1e-9));
    expect(first.x, lessThanOrEqualTo(810));
    expect(first.y, lessThanOrEqualTo(710));
    expect(first.x + first.width, greaterThanOrEqualTo(1890));
    expect(first.y + first.height, greaterThanOrEqualTo(3110));

    rig.viewport.scrollTo(rig.viewport.maxOffset);
    rig.update();
    await rig.finish();
    final regions = requests
        .map(
          (r) => ui.Rect.fromLTWH(
            r.x.toDouble(),
            r.y.toDouble(),
            r.width.toDouble(),
            r.height.toDouble(),
          ),
        )
        .toList();
    final visible = rig.viewport.maxOffset * 3 & const ui.Size(1080, 2400);
    double covered = 0;
    for (int i = 0; i < regions.length; i++) {
      final ui.Rect part = regions[i].intersect(visible);
      if (!part.isEmpty) covered += part.width * part.height;
      expect(regions.skip(i + 1).any(regions[i].overlaps), isFalse);
    }
    expect(covered, closeTo(1080 * 2400, 0.01));
    rig.renderer.dispose();
  });

  test('large views fall back to bounded tiles', () async {
    final Rig rig = Rig(ratio: 5)..update();
    await rig.finish();
    final requests = rig.document.tasks.map((task) => task.request).where((r) => r.scale == 5);
    expect(requests.length, greaterThan(1));
    expect(rig.document.tasks, hasLength(requests.length));
    expect(requests.every((r) => r.width <= 1024 && r.height <= 1024), isTrue);
    expect(requests.fold<int>(0, (total, r) => total + r.width * r.height), 2000 * 3000);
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

  test('cancelled uploads still count against the pixel budget', () async {
    final Rig rig = Rig(
      pageSizes: const [ui.Size(595, 842)],
      size: const ui.Size(360, 800),
      ratio: 3,
    )..update();
    await rig.finish();
    final gate = rig.decoder.gate = Completer<void>();
    for (final zoom in [2.5, 3.0]) {
      rig.viewport.zoomTo(zoom, const ui.Offset(180, 400));
      rig.update();
      await pumpEventQueue();
    }
    final bands = rig.document.tasks.skip(1).map((task) => task.request);
    expect(bands, isNotEmpty);
    expect(bands.map((r) => r.scale), everyElement(closeTo(2700 / 595, 1e-9)));
    expect(bands.fold<int>(0, (sum, r) => sum + r.width * r.height), 1280 * 2416);
    gate.complete();
    await rig.finish();
    expect(rig.document.tasks.last.request.scale, closeTo(3240 / 595, 1e-9));
    expect(rig.decoder.alive, rig.renderer.cache.length);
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
    rig.update(opening: true);
    rig.viewport.zoomTo(3, ui.Offset.zero);
    rig.update(settled: false);
    rig.update();
    expect(rig.document.tasks.single.cancelled, isFalse);
    gate.complete();
    await rig.finish();
    expect(rig.document.tasks[1].request.scale, 6);
    rig.renderer.dispose();
  });

  test('adjacent pages start on every free worker and a jump replaces the queues', () async {
    final Rig rig = Rig()..update();
    await rig.finish();
    final gate = rig.engine.renderGate = Completer<void>();
    rig.viewport.scrollTo(const ui.Offset(0, 2 * 608 + 450));
    rig.update();
    final tasks = rig.document.tasks;
    // The web has one worker.
    const started = [0, 2, if (!kIsWeb) 3];
    expect(tasks.map((task) => task.request.pageIndex), started);
    rig.viewport.scrollTo(const ui.Offset(0, 30));
    rig.update();
    expect(tasks.skip(1).every((task) => task.cancelled), isTrue);
    gate.complete();
    await rig.finish();
    expect(tasks.map((task) => task.request.pageIndex), [...started, 1]);
    rig.renderer.dispose();
  });

  test('a jump dispatches both visible pages and requests the current page last', () async {
    final rig = Rig(
      pageSizes: List.filled(12, const ui.Size(400, 600)),
      size: const ui.Size(400, 830),
    )..update();
    await rig.finish();
    rig.viewport.scrollTo(rig.viewport.pageOffset(6));
    rig.update();
    await rig.finish();
    final pages = rig.document.tasks.map((task) => task.request.pageIndex);
    expect(pages, [1, 0, 7, 6]);
    rig.viewport.scrollTo(rig.viewport.offset + const ui.Offset(0, 2));
    rig.update();
    await rig.finish();
    expect(pages.last, 8);
    rig.renderer.dispose();
  });

  test('a short jump fills a single gap only after visible pages arrive', () async {
    final rig = Rig(size: const ui.Size(400, 830))..update();
    await rig.finish();
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    rig.update();
    await rig.finish();
    final pages = rig.document.tasks.map((task) => task.request.pageIndex);
    expect(pages, [1, 0, 4, 3]);
    rig.update();
    await rig.finish();
    expect(pages, [1, 0, 4, 3, 2]);
    rig.renderer.dispose();
  }, skip: kIsWeb);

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

  test('a failed fitted jump falls back once and keeps the smaller image', () async {
    final rig = Rig()..update();
    await rig.finish();
    rig.engine.maxRenderPixels = 500000;
    rig.viewport.scrollTo(rig.viewport.pageOffset(3));
    rig.update();
    await rig.finish();
    rig.update();
    await rig.finish();
    final requests = rig.document.tasks.map((task) => task.request).where((r) => r.pageIndex == 3);
    expect(requests.map((r) => (r.width, r.height)), [(800, 1200), (400, 600)]);
    expect(rig.renderer.cache.tilesOf(3).single.key.scale, 1);
    expect(rig.errors.where((page) => page == 3), [3]);
    rig.renderer.dispose();
  });

  test('a failed preview cannot schedule a chain of smaller retries', () async {
    final rig = Rig()..engine.brokenPages.add(0);
    for (int i = 0; i < 3; i++) {
      rig.update();
      await rig.finish();
    }
    expect(rig.document.tasks, hasLength(2));
    expect(rig.errors, [0]);
    rig.renderer.dispose();
  });

  test('reports a page that fails once and goes on with the others', () async {
    final Rig rig = Rig()..engine.brokenPages.add(0);
    rig.viewport.scrollTo(const ui.Offset(0, 100));
    for (int i = 0; i < 3; i++) {
      rig.update();
      await rig.finish();
    }
    expect(rig.errors, <int>[0]);
    expect(rig.cached.map((TileKey key) => key.page).toSet(), <int>{1});
  });

  test('an unexpected decoder error does not block later draws', () async {
    final Rig rig = Rig()..decoder.error = 'no image';
    final List<Object> uncaught = <Object>[];
    runZonedGuarded(rig.update, (Object error, _) => uncaught.add(error));
    await pumpEventQueue();
    expect(uncaught.toSet(), <Object>{'no image'});
    expect(rig.document.tasks.single.releases, 1);
    rig.decoder.error = null;
    rig.update();
    await rig.finish();
    expect(rig.cached.map((TileKey key) => key.page), contains(0));
    expect(rig.document.tasks.last.releases, 1);
    rig.renderer.dispose();
  });

  test('disposing during decode releases the pixels only after the decoder returns', () async {
    final Rig rig = Rig();
    final Completer<void> gate = rig.decoder.gate = Completer<void>();
    rig.update();
    await pumpEventQueue();
    rig.renderer.dispose();
    final task = rig.document.tasks.single;
    expect(task.uploading, isTrue);
    gate.complete();
    await pumpEventQueue();
    expect(task.releases, 1);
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
