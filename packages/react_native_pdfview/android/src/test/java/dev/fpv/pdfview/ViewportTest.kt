package dev.fpv.pdfview

import org.junit.Assert.*
import org.junit.Test
import java.util.Random

class ViewportTest {
    private val pages = listOf(PageSize(600.0, 800.0), PageSize(900.0, 600.0), PageSize(300.0, 400.0))
    private val view = Viewport(pages, 900.0, 1000.0, 24.0)

    @Test fun invalidPointsCannotPoisonTheViewport() {
        val before = view.visible()
        for (bad in listOf(Double.NaN, Double.NEGATIVE_INFINITY, Double.POSITIVE_INFINITY)) {
            view.jump(1, PagePoint(1, bad, 200.0))
            view.jump(1, PagePoint(1, 100.0, bad))
            assertEquals(before, view.visible())
            assertEquals(0, view.current(before))
        }
    }

    @Test fun horizontalPagesSnapInBothReadingDirections() {
        for (rtl in listOf(false, true)) {
            val view = Viewport(pages, 600.0, 800.0, 20.0, LayoutOptions(true, true, rtl, "page"))
            view.jump(0)
            val direction = if (rtl) -1 else 1
            assertEquals(0, view.hit(300.0, 400.0)?.page)
            assertEquals(view.x, view.snapped(0, view.x + direction * 100), 0.001)
            val next = view.snapped(0, view.x + direction * 500)
            assertEquals(620.0 * direction, next - view.x, 0.001)
            view.move(next, 0.0)
            assertEquals(1, view.current(view.visible()))
            assertNull(view.hit(300.0, 40.0))
            assertEquals(PagePoint(1, 450.0, 300.0), view.hit(300.0, 400.0))
            view.jump(2)
            assertEquals(2, view.hit(10.0, 100.0)?.page)
        }
    }

    @Test fun fitHeightChangesTileScaleAndExcludesTheMargins() {
        val view = Viewport(pages, 900.0, 400.0, 12.0, LayoutOptions(fit = "height"))
        val frame = view.frame(0)
        assertEquals(300.0, frame.left, 0.001)
        assertNull(view.hit(250.0, 100.0))
        assertEquals(PagePoint(0, 300.0, 400.0), view.hit(450.0, 200.0))
        assertEquals(300, Tiles.plan(view, view.visible()).tiles.single().width)
        view.jump(2)
        assertEquals(2, view.hit(450.0, 200.0)?.page)
    }

    @Test fun thumbnailsRespectAspectRatioAndAllocationBounds() {
        assertEquals(396, imageHeight(PageSize(612.0, 792.0), 306))
        assertNull(imageHeight(pages.first(), 0))
        assertNull(imageHeight(pages.first(), 2049))
        assertNull(imageHeight(PageSize(10.0, 8000.0), 300))
        assertNull(imageHeight(PageSize(512.0, 800.0), 2048))
    }

    @Test fun widthsFitAndGapsAreNotTappable() {
        assertEquals(1200.0, view.frame(0).height, 0.001)
        assertEquals(1224.0, view.frame(1).top, 0.001)
        view.move(0.0, 1100.0)
        assertEquals(listOf(0, 1, 2), view.visible().map { it.page })
        assertEquals(1, view.current(view.visible()))
        assertNull(view.hit(1.0, 110.0))
        assertEquals(PagePoint(1, 400.0, 100.0), view.hit(400.0, 224.0))
    }

    @Test fun movingPinchPreservesThePointBetweenFingers() {
        view.move(0.0, 1224.0)
        val before = view.hit(420.0, 210.0)
        view.zoomAt(3.0, 420.0, 210.0, 340.0, 230.0)
        assertEquals(before, view.hit(340.0, 230.0))
        view.zoomAt(1.0, 340.0, 230.0, 420.0, 210.0)
        assertEquals(1224.0, view.y, 0.00001)
        assertEquals(0.0, view.x, 0.00001)
    }

    @Test fun centeringAndBoundsArePartOfHitTesting() {
        val short = Viewport(listOf(pages[1]), 900.0, 1000.0, 10.0)
        short.zoomAt(0.5, 450.0, 500.0)
        assertNull(short.hit(20.0, 499.0))
        assertEquals(PagePoint(0, 450.0, 300.0), short.hit(450.0, 500.0))
        short.zoomAt(3.0, 450.0, 500.0)
        assertEquals(PagePoint(0, 450.0, 300.0), short.hit(450.0, 500.0))
        short.move(-1.0, 9999.0)
        assertEquals(0.0, short.x, 0.0)
        assertEquals(800.0, short.y, 0.0)
    }

    @Test fun jumpPinsShortLastPageEvenIfAllPagesFit() {
        val tall = Viewport(pages, 300.0, 1500.0, 10.0)
        tall.jump(90)
        assertEquals(2, tall.current(tall.visible()))
        tall.move(0.0, 0.0)
        assertEquals(0, tall.current(tall.visible()))
        tall.jump(-1)
        assertEquals(0, tall.current(tall.visible()))
    }

    @Test fun resizeKeepsAnUnscrolledDocumentAtTheTop() {
        val initial = Viewport(pages, 1080.0, 1900.0, 33.0)
        initial.jump(0)
        val inset = Viewport(pages, 1080.0, 1766.0, 33.0)
        inset.restore(initial)
        assertEquals(0.0, inset.frame(0).top, 0.0)
        assertEquals(PagePoint(0, 0.0, 0.0), inset.hit(0.0, 0.0))

        inset.move(0.0, 0.0)
        val wide = Viewport(pages, 1766.0, 1080.0, 33.0)
        wide.restore(inset)
        assertEquals(0.0, wide.y, 0.0)
    }

    @Test fun resizePreservesPageAndPointAtCenter() {
        view.jump(1)
        view.zoomAt(2.0, 450.0, 500.0)
        val rotated = Viewport(pages, 1200.0, 800.0, 32.0)
        rotated.restore(view)
        val before = view.hit(450.0, 500.0)!!
        val after = rotated.hit(600.0, 400.0)!!
        assertEquals(before.page, after.page)
        assertEquals(before.x, after.x, 1e-8)
        assertEquals(before.y, after.y, 1e-8)
    }

    @Test fun fittedPageIsKeptThroughoutPinchAndPan() {
        val fitted = Tiles.plan(view, view.visible()).tiles.single()
        view.zoomAt(4.0, 450.0, 500.0)
        assertEquals(setOf(fitted), Tiles.plan(view, view.visible(), 1.0).tiles)
        val sharp = Tiles.plan(view, view.visible()).tiles
        assertTrue(fitted in sharp)
        assertTrue(sharp.any { !it.preview && it.x == 1024 && it.y == 1024 })
        view.move(view.x + 10, view.y + 10)
        assertEquals(sharp, Tiles.plan(view, view.visible()).tiles)
        view.jump(2)
        assertTrue(Tiles.plan(view, view.visible()).tiles.none { it in sharp })
    }

    @Test fun randomVisibleCropsHaveNoHolesOverlapsOrInvisibleTiles() {
        val random = Random(47)
        repeat(500) {
            view.zoomAt(1.01 + random.nextDouble() * 8, 400.0, 400.0)
            view.move(random.nextDouble() * view.maxX, random.nextDouble() * view.maxY)
            val frames = view.visible()
            val plan = Tiles.plan(view, frames).tiles
            for (frame in frames) {
                val sharp = plan.filter { it.page == frame.page && !it.preview }
                assertTrue(sharp.all {
                    it.width in 1..512 && it.height in 1..512 &&
                        frame.left + it.x < view.width && frame.left + it.x + it.width > 0 &&
                        frame.top + it.y < view.height && frame.top + it.y + it.height > 0
                })
                for (i in 0..10) {
                    val x = (view.width - 1) * i / 10 - frame.left
                    val y = (view.height - 1) * i / 10 - frame.top
                    if (y >= 0 && y < frame.height) {
                        assertEquals(1, sharp.count { x >= it.x && x < it.x + it.width &&
                            y >= it.y && y < it.y + it.height })
                    }
                }
            }
        }
    }

    @Test fun hugePagesRespectBothBudgets() {
        val huge = Viewport(listOf(PageSize(2000.0, 4000.0)), 5000.0, 12000.0, 1.0)
        val plan = Tiles.plan(huge, huge.visible()).tiles
        val cache = TileCache<Unit>()
        cache.update(huge, huge.visible(), huge.zoom)
        for (tile in plan) cache.put(tile, Unit)
        assertFalse(cache.sharp)
        assertTrue(plan.first().preview)
        assertTrue(plan.first().height <= 768)
        assertTrue(plan.sumOf { it.bytes } <= Tiles.CACHE_BYTES)
        assertTrue(plan.all { it.bytes <= 8 * 1024 * 1024 })
    }

    @Test fun edgeAlignedTilesDoNotSpillIntoTheNextBand() {
        val square = Viewport(listOf(PageSize(256.0, 256.0)), 512.0, 512.0, 0.0)
        square.zoomAt(3.0, 256.0, 256.0)
        val tile = Tiles.plan(square, square.visible()).tiles.single { !it.preview }
        assertEquals(Tile(0, 6.0, 512, 512, 512, 512, false), tile)
    }
}
