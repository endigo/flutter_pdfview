package dev.fpv.pdfview

import kotlin.math.max
import kotlin.math.min

internal data class PageSize(val width: Double, val height: Double)
internal data class PagePoint(val page: Int, val x: Double, val y: Double) {
    val finite get() = x.isFinite() && y.isFinite()
}
internal data class Frame(
    val page: Int, val size: PageSize, val left: Double, val top: Double, val scale: Double
) {
    val width get() = size.width * scale
    val height get() = size.height * scale
}

internal data class LayoutOptions(
    val horizontal: Boolean = false, val paging: Boolean = false,
    val rtl: Boolean = false, val fit: String = "width",
)

internal class Viewport(
    val pages: List<PageSize>,
    val width: Double,
    val height: Double,
    val spacing: Double,
    val options: LayoutOptions = LayoutOptions(),
) {
    private val horizontal = options.horizontal
    private val mainSize = if (horizontal) width else height
    private val fits = pages.map {
        val w = width / it.width
        val h = height / it.height
        when (options.fit) {
            "height" -> h
            "page" -> min(w, h)
            else -> w
        }
    }
    private val starts = DoubleArray(pages.size)
    private val contentWidth: Double
    private val contentHeight: Double
    private var pinned: Int? = null
    var zoom = 1.0
        private set
    var x = 0.0
        private set
    var y = 0.0
        private set
    val maxX get() = max(0.0, contentWidth * zoom - width)
    val maxY get() = max(0.0, contentHeight * zoom - height)
    private val insetX get() = max(0.0, (width - contentWidth * zoom) / 2)
    private val insetY get() = max(0.0, (height - contentHeight * zoom) / 2)
    val offset get() = if (horizontal) x else y

    private fun mirror(index: Int) = if (horizontal && options.rtl) pages.lastIndex - index else index

    init {
        var cursor = 0.0
        var cross = 0.0
        for (slot in pages.indices) {
            val page = mirror(slot)
            val size = pages[page]
            val length = fits[page] * if (horizontal) size.width else size.height
            val extent = if (options.paging) max(mainSize, length) else length
            starts[slot] = cursor + (extent - length) / 2
            cursor += extent + spacing
            cross = max(cross, fits[page] * if (horizontal) size.height else size.width)
        }
        contentWidth = if (horizontal) cursor - spacing else cross
        contentHeight = if (horizontal) cross else cursor - spacing
    }

    fun fitScale(page: Int) = fits[page]

    fun frame(page: Int): Frame {
        val size = pages[page]
        val scale = fits[page]
        val start = starts[mirror(page)]
        val left = if (horizontal) start else (contentWidth - size.width * scale) / 2
        val top = if (horizontal) (contentHeight - size.height * scale) / 2 else start
        return Frame(page, size, left * zoom + insetX - x, top * zoom + insetY - y, scale * zoom)
    }

    private fun slotAt(screen: Double): Int {
        val inset = if (horizontal) insetX else insetY
        val index = starts.binarySearch((screen + offset - inset) / zoom)
        return if (index >= 0) index else max(0, -index - 2)
    }

    fun visible(): List<Frame> = buildList {
        for (index in slotAt(0.0)..slotAt(mainSize)) {
            val f = frame(mirror(index))
            if (f.top < height && f.top + f.height > 0 && f.left < width && f.left + f.width > 0) add(f)
        }
    }

    fun current(frames: List<Frame>) = pinned ?: frames.maxByOrNull {
        if (horizontal) min(width, it.left + it.width) - max(0.0, it.left)
        else min(height, it.top + it.height) - max(0.0, it.top)
    }?.page ?: mirror(slotAt(mainSize / 2))

    fun hit(px: Double, py: Double): PagePoint? {
        val f = frame(mirror(slotAt(if (horizontal) px else py)))
        val dx = px - f.left
        val dy = py - f.top
        if (dx < 0 || dy < 0 || dx >= f.width || dy >= f.height) return null
        return PagePoint(f.page, dx / f.scale, dy / f.scale)
    }

    private fun rest(page: Int, proposed: Double): Double {
        val f = frame(page)
        val start = offset + if (horizontal) f.left else f.top
        val extra = (if (horizontal) f.width else f.height) - mainSize
        val value = if (extra <= 0) start + extra / 2 else proposed.coerceIn(start, start + extra)
        return value.coerceIn(0.0, if (horizontal) maxX else maxY)
    }

    fun settleZoom(page: Int) {
        val target = rest(page, offset)
        if (horizontal) move(target, y) else move(x, target)
        pinned = page
    }

    fun snapped(from: Int, proposed: Double): Double {
        val edge = rest(from, proposed)
        val delta = proposed - edge
        val step = when {
            delta > mainSize * 0.25 -> 1
            delta < -mainSize * 0.25 -> -1
            else -> 0
        }
        val slot = (mirror(from) + step).coerceIn(pages.indices)
        return rest(mirror(slot), edge)
    }

    fun jump(page: Int, point: PagePoint? = null) {
        if (point?.finite == false) return
        val target = page.coerceIn(pages.indices)
        val f = frame(target)
        val left = x + f.left + (point?.let { it.x * f.scale - width / 2 } ?: ((f.width - width) / 2))
        val targetY = ((point?.y ?: 0.0) * f.scale - height / 4).coerceIn(0.0, max(0.0, f.height - height))
        val top = y + f.top + targetY
        if (horizontal) move(rest(target, if (point == null) x + f.left else left), top)
        else move(left, if (options.paging) rest(target, top) else top)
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
        val page = previous.current(previous.visible())
        val old = previous.frame(page)
        zoom = previous.zoom
        if (options != previous.options || options.paging) return jump(page)
        val next = frame(page)
        val scale = next.scale / old.scale
        val left = next.left + (previous.width / 2 - old.left) * scale - width / 2
        val top = next.top + (previous.height / 2 - old.top) * scale - height / 2
        move(left, if (previous.y == 0.0) 0.0 else top)
        pinned = previous.pinned
    }
}
