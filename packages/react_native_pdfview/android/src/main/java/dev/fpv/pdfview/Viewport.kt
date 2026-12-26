package dev.fpv.pdfview

import kotlin.math.max
import kotlin.math.min

internal data class PageSize(val width: Double, val height: Double)
internal data class PagePoint(val page: Int, val x: Double, val y: Double)
internal data class Frame(
    val page: Int, val size: PageSize, val left: Double, val top: Double, val scale: Double
) {
    val width get() = size.width * scale
    val height get() = size.height * scale
}

internal class Viewport(
    val pages: List<PageSize>,
    val width: Double,
    val height: Double,
    val spacing: Double,
) {
    private val tops = DoubleArray(pages.size)
    private val length: Double
    private var pinned: Int? = null
    var zoom = 1.0
        private set
    var x = 0.0
        private set
    var y = 0.0
        private set
    val maxX get() = max(0.0, width * zoom - width)
    val maxY get() = max(0.0, length * zoom - height)
    private val insetX get() = max(0.0, (width - width * zoom) / 2)
    private val insetY get() = max(0.0, (height - length * zoom) / 2)

    init {
        var top = 0.0
        pages.forEachIndexed { index, page ->
            tops[index] = top
            top += page.height * width / page.width + spacing
        }
        length = top - spacing
    }

    fun frame(page: Int) = Frame(
        page, pages[page], insetX - x, tops[page] * zoom + insetY - y,
        width * zoom / pages[page].width
    )

    private fun pageAt(screenY: Double): Int {
        val index = tops.binarySearch((screenY + y - insetY) / zoom)
        return if (index >= 0) index else max(0, -index - 2)
    }

    fun visible(): List<Frame> = buildList {
        for (index in pageAt(0.0)..pageAt(height)) {
            val f = frame(index)
            if (f.top < height && f.top + f.height > 0) add(f)
        }
    }

    fun current(frames: List<Frame>) = pinned ?: frames.maxByOrNull {
        min(height, it.top + it.height) - max(0.0, it.top)
    }?.page ?: pageAt(height / 2)

    fun hit(px: Double, py: Double): PagePoint? {
        val f = frame(pageAt(py))
        val dx = px - f.left
        val dy = py - f.top
        if (dx < 0 || dy < 0 || dx >= f.width || dy >= f.height) return null
        return PagePoint(f.page, dx / f.scale, dy / f.scale)
    }

    fun jump(page: Int) {
        val target = page.coerceIn(pages.indices)
        move(maxX / 2, tops[target] * zoom)
        pinned = target
    }

    fun move(left: Double, top: Double) {
        pinned = null
        x = left.coerceIn(0.0, maxX)
        y = top.coerceIn(0.0, maxY)
    }

    fun zoomAt(value: Double, fx: Double, fy: Double, toX: Double = fx, toY: Double = fy) {
        val u = (x + fx - insetX) / zoom
        val v = (y + fy - insetY) / zoom
        zoom = value
        move(u * zoom + insetX - toX, v * zoom + insetY - toY)
    }

    fun restore(previous: Viewport) {
        val page = previous.pageAt(previous.height / 2)
        val old = previous.frame(page)
        zoom = previous.zoom
        val scale = width / previous.width
        val left = (previous.x + previous.width / 2 - previous.insetX) * scale + insetX - width / 2
        val top = tops[page] * zoom + (previous.height / 2 - old.top) * scale + insetY - height / 2
        move(left, if (previous.y == 0.0) 0.0 else top)
        pinned = previous.pinned
    }
}
