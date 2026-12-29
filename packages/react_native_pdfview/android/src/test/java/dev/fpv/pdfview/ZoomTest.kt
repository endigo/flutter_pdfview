package dev.fpv.pdfview

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs

class ZoomTest {
    private val pages = List(36) { PageSize(612.0, 792.0) }
    private val view = Viewport(pages, 1080.0, 1766.0, 33.0)
    private val touch = TouchTransform(12.0)

    @Test fun movingZoomKeepsPreviewAndFixedDetailKeys() {
        fun keys(zoom: Double): List<Tile> {
            view.zoomAt(zoom, 0.0, 0.0)
            return Tiles.plan(view, view.visible(), 2.0).tiles.filter { it.page == 0 && it.x == 0 && it.y == 0 }
        }
        val initial = keys(1.0)
        assertEquals(2, initial.size)
        for (zoom in listOf(1.2, 1.3, 1.7)) assertEquals(initial, keys(zoom))
    }

    private fun assertAnchor(point: PagePoint, x: Double, y: Double) {
        val hit = view.hit(x, y)!!
        assertEquals(point.page, hit.page)
        assertEquals(point.x, hit.x, 1e-7)
        assertEquals(point.y, hit.y, 1e-7)
    }

    @Test fun slopAndChangesOfPointerCountNeverCatchUpInOneStep() {
        view.jump(2)
        val anchor = view.hit(540.0, 500.0)!!
        touch.begin(1.0, 1.0, 6.0, 540.0, 500.0)
        assertFalse(touch.move(view, 1.0, 6.0, 540.0, 489.0, 0.0))
        assertAnchor(anchor, 540.0, 500.0)
        touch.move(view, 1.0, 6.0, 540.0, 487.0, 0.0)
        assertAnchor(anchor, 540.0, 499.0)

        val pinch = view.hit(400.0, 550.0)!!
        touch.rebase(400.0, 550.0, 60.0)
        assertAnchor(pinch, 400.0, 550.0)
        for (i in 1..100) {
            touch.move(view, 1.0, 6.0, 400.0 + i, 550.0 - i, 60.0 + i)
            assertEquals((60.0 + i) / 60, view.zoom, 1e-10)
            assertAnchor(pinch, 400.0 + i, 550.0 - i)
        }
        touch.rebase(420.0, 450.0, 0.0)
        assertAnchor(pinch, 500.0, 450.0)
        touch.move(view, 1.0, 6.0, 421.0, 445.0, 0.0)
        assertAnchor(pinch, 501.0, 445.0)
    }

    @Test fun overshootResistsAndReturnsToBothLimitsAroundTheLastFocus() {
        view.jump(3)
        for (span in listOf(900.0, 5.0)) {
            val anchor = view.hit(540.0, 650.0)!!
            touch.begin(view.zoom, 1.0, 6.0, 510.0, 650.0)
            touch.rebase(540.0, 650.0, 60.0)
            touch.move(view, 1.0, 6.0, 540.0, 650.0, span)
            val limit = if (span > 60) 6.0 else 1.0
            if (limit == 6.0) assertTrue(view.zoom > 6 && view.zoom < 8)
            else assertTrue(view.zoom < 1 && view.zoom > 0.75)
            touch.rebase(540.0 - span / 2, 650.0, 0.0)
            assertAnchor(anchor, 540.0, 650.0)
            val spring = ZoomMotion(view.zoom, limit, touch.focusX, touch.focusY, spring = true)
            for (ms in 0..260 step 10) {
                val before = abs(view.zoom - limit)
                assertEquals(ms == 260, spring.step(view, ms.toDouble()))
                assertTrue(abs(view.zoom - limit) <= before + 1e-8)
                assertAnchor(anchor, 540.0, 650.0)
            }
            assertEquals(limit, view.zoom, 0.0)
        }
    }

    @Test fun exponentialAnimationStaysAnchoredAndCanBeInterrupted() {
        val anchor = view.hit(333.0, 410.0)!!
        val motion = ZoomMotion(1.0, 4.0, 333.0, 410.0)
        for (ms in 0..100 step 10) {
            assertFalse(motion.step(view, ms.toDouble()))
            assertAnchor(anchor, 333.0, 410.0)
        }
        assertEquals(2.0, view.zoom, 1e-10)
        touch.begin(view.zoom, 1.0, 6.0, 300.0, 410.0)
        touch.rebase(333.0, 410.0, 66.0)
        touch.move(view, 1.0, 6.0, 333.0, 410.0, 66.0)
        assertEquals(2.0, view.zoom, 1e-10)
        assertAnchor(anchor, 333.0, 410.0)
    }

    @Test fun cacheScalesWithTheViewAndMemoryClassWithoutDroppingVisibleTiles() {
        for (lowRam in listOf(false, true)) {
            val cache = TileCache<Unit>(lowRam)
            repeat(12) { page ->
                view.jump(page)
                cache.update(view, view.visible(), view.zoom)
                for (tile in cache.wanted) cache.put(tile, Unit)
                assertTrue(cache.sharp)
            }
            val pageBytes = cache.wanted.first().bytes
            assertEquals(pageBytes * (if (lowRam) 3 else 4), cache.bytes)
            val small = Viewport(pages, 360.0, 500.0, 12.0)
            cache.update(small, small.visible(), small.zoom)
            assertEquals(0, cache.bytes)
            small.zoomAt(4.0, 180.0, 250.0)
            cache.update(small, small.visible(), small.zoom)
            for (tile in cache.wanted) cache.put(tile, Unit)
            assertTrue(cache.sharp)
            assertEquals(cache.wanted.sumOf { it.bytes }, cache.bytes)
        }
    }

    @Test fun panAndZoomBackKeepTheFittedPagesOnLowRamDevices() {
        val cache = TileCache<Unit>(lowRam = true)
        fun draw() {
            cache.update(view, view.visible(), view.zoom)
            for (tile in cache.wanted) cache.put(tile, Unit)
            for (tile in cache.layers) assertNotNull(cache[tile])
        }
        draw()
        view.jump(1)
        draw()
        view.zoomAt(3.0, 540.0, 883.0)
        draw()
        view.move(view.x + 330, view.y + 315)
        draw()
        view.zoomAt(1.0, 540.0, 883.0)
        cache.update(view, view.visible(), view.zoom)
        assertTrue(cache.sharp)
    }

    @Test fun pressureAndHidingDropHistoryButKeepTheCurrentFrame() {
        val cache = TileCache<Any>()
        fun draw() {
            cache.update(view, view.visible(), view.zoom)
            for (tile in cache.wanted) cache.put(tile, Any())
        }
        draw()
        view.jump(1)
        draw()
        val visible = cache.layers.associateWith { cache[it] }
        val bytes = visible.keys.sumOf { it.bytes }
        assertTrue(cache.bytes > bytes)
        cache.discardHistory()
        assertEquals(bytes, cache.bytes)
        assertTrue(cache.sharp)
        repeat(2) { cache.stop() }
        assertTrue(cache.wanted.isEmpty())
        cache.update(view, view.visible(), view.zoom)
        assertTrue(cache.sharp)
        for ((tile, image) in visible) assertSame(image, cache[tile])
        view.jump(2)
        draw()
        cache.stop()
        assertEquals(cache.layers.sumOf { it.bytes }, cache.bytes)
        cache.clear()
        assertTrue(cache.layers.isEmpty())
        assertEquals(0, cache.bytes)
    }

    @Test fun sharpCropsStayUntilTheirReplacementIsReady() {
        val cache = TileCache<Unit>()
        view.zoomAt(2.0, 540.0, 700.0)
        cache.update(view, view.visible(), view.zoom)
        for (tile in cache.wanted) cache.put(tile, Unit)
        val old = cache.layers.filterNot { it.preview }
        assertTrue(cache.sharp && old.isNotEmpty())
        view.zoomAt(2.3, 540.0, 700.0)
        cache.update(view, view.visible(), 2.0)
        assertFalse(cache.sharp)
        assertTrue(cache.layers.containsAll(old))
        cache.update(view, view.visible(), view.zoom)
        assertTrue(cache.layers.containsAll(old))
        for (tile in cache.wanted) {
            cache.put(tile, Unit)
            assertTrue(cache.bytes <= Tiles.CACHE_BYTES)
            for (y in 0..1700 step 20) for (x in 0..1079 step 20) {
                val hit = view.hit(x.toDouble(), y.toDouble())!!
                assertTrue(cache.layers.any { t ->
                    !t.preview && t.page == hit.page &&
                        hit.x * t.scale >= t.x && hit.x * t.scale < t.x + t.width &&
                        hit.y * t.scale >= t.y && hit.y * t.scale < t.y + t.height
                })
            }
        }
        assertTrue(cache.sharp)
        assertTrue(cache.layers.none { it in old })
    }

    @Test fun repeatedChangesOfScaleAndPageStayInsideThePixelBudget() {
        val cache = TileCache<Unit>()
        repeat(120) { step ->
            if (step % 8 == 0) view.jump(step / 8)
            view.zoomAt(1.0 + (step % 7) * 0.81, 490.0, 600.0)
            cache.update(view, view.visible(), view.zoom)
            for (tile in cache.wanted) {
                cache.put(tile, Unit)
                assertTrue(cache.bytes <= Tiles.CACHE_BYTES)
                assertTrue(cache.layers.all { it in cache })
            }
            assertTrue(cache.sharp)
        }
        cache.clear()
        assertEquals(0, cache.bytes)
    }

    @Test fun visibleSharpPixelsSurviveProgressiveReplacementNearTileEdges() {
        val cache = TileCache<Unit>()
        val random = java.util.Random(29)
        repeat(1600) {
            view.zoomAt(2.0 + random.nextDouble() * 3, 480.0, 620.0)
            view.move(view.maxX * random.nextDouble(), view.maxY * random.nextDouble())
            cache.update(view, view.visible(), view.zoom)
            for (tile in cache.wanted) cache.put(tile, Unit)
            view.zoomAt(view.zoom * 1.07, 530.0, 880.0)
            cache.update(view, view.visible(), view.zoom)
            for (tile in cache.wanted.reversed()) {
                cache.put(tile, Unit)
                assertTrue(cache.bytes <= Tiles.CACHE_BYTES)
                for (y in 0..1765 step 53) for (x in 0..1079 step 47) {
                    val p = view.hit(x.toDouble(), y.toDouble()) ?: continue
                    assertTrue("Lost detail at ($x, $y) in trial $it", cache.layers.any { t ->
                        !t.preview && t.page == p.page &&
                            p.x * t.scale >= t.x && p.x * t.scale < t.x + t.width &&
                            p.y * t.scale >= t.y && p.y * t.scale < t.y + t.height
                    })
                }
            }
        }
    }

    @Test fun interruptedSpringCanFinishAtItsLimit() {
        val spring = ZoomMotion(8.0, 6.0, 333.0, 410.0, spring = true)
        assertFalse(spring.step(view, 100.0))
        assertTrue(view.zoom > 6)
        assertTrue(spring.finish(view))
        assertEquals(6.0, view.zoom, 0.0)
    }

    @Test fun pagingKeepsTheZoomedPageAcrossDifferentFocalPoints() {
        for (horizontal in listOf(false, true)) {
            for (end in listOf(380.0, 200.0)) {
                val book = Viewport(List(3) { PageSize(400.0, 400.0) }, 400.0, 400.0, 8.0,
                    LayoutOptions(horizontal = horizontal, paging = true))
                book.jump(1)
                assertTrue(ZoomMotion(1.0, 2.5, 20.0, 20.0).step(book, 200.0))
                assertEquals(1050.0, book.offset, 0.001)
                val out = ZoomMotion(2.5, 1.0, end, end)
                for (ms in 0..200 step 10) out.step(book, ms.toDouble())
                assertEquals(408.0, book.offset, 0.001)
                assertEquals(1, book.current(book.visible()))
            }
        }
    }
}
