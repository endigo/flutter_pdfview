package dev.fpv.pdfview

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

internal data class Tile(
    val page: Int, val scale: Double, val x: Int, val y: Int,
    val width: Int, val height: Int, val preview: Boolean,
) {
    val bytes get() = 4 * width * height
}

internal object Tiles {
    const val CACHE_BYTES = 48 * 1024 * 1024
    private const val EDGE = 1024
    private const val WHOLE_PIXELS = 2 * EDGE * EDGE

    fun plan(view: Viewport, visible: List<Frame>, settled: Boolean): Set<Tile> {
        val wanted = linkedSetOf<Tile>()
        var remaining = CACHE_BYTES
        fun add(tile: Tile) {
            if (tile.bytes <= remaining && wanted.add(tile)) remaining -= tile.bytes
        }
        val current = view.current(visible)
        val frames = visible.sortedBy { it.page != current }
        val sharpen = mutableListOf<Frame>()
        for (frame in frames) {
            val size = frame.size
            val fit = view.width / size.width
            val fitHeight = ceil(size.height * fit)
            val whole = view.width <= 4096 && fitHeight <= 4096 &&
                ceil(view.width) * fitHeight <= WHOLE_PIXELS
            val scale = if (whole) fit else min(fit, 768 / max(size.width, size.height))
            add(Tile(frame.page, scale, 0, 0, pixels(size.width * scale), pixels(size.height * scale), true))
            if (settled && frame.scale > scale) sharpen.add(frame)
        }
        for (frame in sharpen) {
            val width = pixels(frame.width)
            val height = pixels(frame.height)
            val right = min(width, pixels(view.width - frame.left))
            val bottom = min(height, pixels(view.height - frame.top))
            val firstX = max(0, (-frame.left).toInt()) / EDGE * EDGE
            val firstY = max(0, (-frame.top).toInt()) / EDGE * EDGE
            for (y in firstY until bottom step EDGE) {
                for (x in firstX until right step EDGE) {
                    add(Tile(frame.page, frame.scale, x, y, min(EDGE, width - x), min(EDGE, height - y), false))
                }
            }
        }
        return wanted
    }

    private fun pixels(length: Double) = max(1, ceil(length - 0.00001).toInt())
}
