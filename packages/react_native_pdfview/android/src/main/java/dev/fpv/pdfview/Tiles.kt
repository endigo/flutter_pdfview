package dev.fpv.pdfview

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

internal fun imageHeight(size: PageSize, width: Int): Int? {
    if (width !in 1..2048) return null
    val height = ceil(size.height * width / size.width).toInt()
    return height.takeIf { it in 1..4096 && it * width <= 4 * 1024 * 1024 }
}

internal data class Tile(
    val page: Int, val scale: Double, val x: Int, val y: Int,
    val width: Int, val height: Int, val preview: Boolean,
) {
    val bytes get() = 4 * width * height

    fun overlaps(other: Tile): Boolean {
        val ratio = other.scale / scale
        return x * ratio < other.x + other.width && (x + width) * ratio > other.x &&
            y * ratio < other.y + other.height && (y + height) * ratio > other.y
    }

    fun visible(frame: Frame, view: Viewport): Boolean {
        val ratio = frame.scale / scale
        return frame.left + x * ratio < view.width && frame.left + (x + width) * ratio > 0 &&
            frame.top + y * ratio < view.height && frame.top + (y + height) * ratio > 0
    }
}

internal data class TilePlan(val tiles: Set<Tile> = emptySet(), val complete: Boolean = false)

internal object Tiles {
    const val CACHE_BYTES = 48 * 1024 * 1024
    private const val EDGE = 512
    private const val WHOLE_PIXELS = 2 * 1024 * 1024

    fun plan(view: Viewport, visible: List<Frame>, renderZoom: Double = view.zoom): TilePlan {
        val wanted = linkedSetOf<Tile>()
        var remaining = CACHE_BYTES
        var complete = true
        fun add(tile: Tile) {
            if (tile.bytes > remaining) complete = false
            else if (wanted.add(tile)) remaining -= tile.bytes
        }
        val current = view.current(visible)
        val frames = visible.sortedBy { it.page != current }
        val sharpen = mutableListOf<Frame>()
        for (frame in frames) {
            val size = frame.size
            val fit = view.fitScale(frame.page)
            val fitWidth = ceil(size.width * fit)
            val fitHeight = ceil(size.height * fit)
            val whole = fitWidth <= 4096 && fitHeight <= 4096 &&
                fitWidth * fitHeight <= WHOLE_PIXELS
            val scale = if (whole) fit else min(fit, 768 / max(size.width, size.height))
            add(Tile(frame.page, scale, 0, 0, pixels(size.width * scale), pixels(size.height * scale), true))
            if (fit * renderZoom > scale) sharpen.add(frame)
        }
        val ratio = renderZoom / view.zoom
        for (frame in sharpen) {
            val scale = view.fitScale(frame.page) * renderZoom
            val width = pixels(frame.size.width * scale)
            val height = pixels(frame.size.height * scale)
            val right = min(width, pixels((view.width - frame.left) * ratio))
            val bottom = min(height, pixels((view.height - frame.top) * ratio))
            val firstX = max(0, (-frame.left * ratio).toInt()) / EDGE * EDGE
            val firstY = max(0, (-frame.top * ratio).toInt()) / EDGE * EDGE
            for (y in firstY until bottom step EDGE) {
                for (x in firstX until right step EDGE) {
                    add(Tile(frame.page, scale, x, y, min(EDGE, width - x), min(EDGE, height - y), false))
                }
            }
        }
        return TilePlan(wanted, complete)
    }

    private fun pixels(length: Double) = max(1, ceil(length - 0.00001).toInt())
}

internal class TileCache<T>(private val lowRam: Boolean = false) {
    private val images = LinkedHashMap<Tile, T>(16, 0.75f, true)
    private var view: Viewport? = null
    private var frames = emptyList<Frame>()
    private var renderZoom = 1.0
    var bytes = 0
        private set
    private var budget = 0
    private var plan = TilePlan()
    val wanted get() = plan.tiles
    var layers = emptyList<Tile>()
        private set
    val sharp get() = plan.complete && view?.zoom == renderZoom && wanted.isNotEmpty() &&
        images.keys.containsAll(wanted)

    fun update(view: Viewport, frames: List<Frame>, renderZoom: Double) {
        this.view = view
        this.frames = frames
        this.renderZoom = renderZoom
        plan = Tiles.plan(view, frames, renderZoom)
        // Keep enough history to pan and return to fit without rerendering the next page.
        val screens = if (lowRam && view.zoom <= 1) 1 else 2
        val history = view.width * view.height * 4 * screens
        budget = min(Tiles.CACHE_BYTES, (history + wanted.sumOf { it.bytes }).toInt())
        selectLayers()
        trim()
    }

    private fun selectLayers() {
        val view = view ?: return
        layers = frames.flatMap { frame ->
            val pending = wanted.filter { it.page == frame.page && it !in images }
            images.keys.filter { tile ->
                tile.page == frame.page && (tile in wanted || (tile.visible(frame, view) &&
                    (!plan.complete || view.zoom != renderZoom || pending.any { tile.overlaps(it) })))
            }.sortedBy { tile ->
                when {
                    tile.preview -> 0.0
                    tile.scale == frame.scale -> Double.MAX_VALUE
                    else -> tile.scale
                }
            }
        }
    }

    operator fun contains(tile: Tile) = tile in images
    operator fun get(tile: Tile) = images[tile]

    fun put(tile: Tile, image: T) {
        if (tile !in wanted || tile in images) return
        images[tile] = image
        bytes += tile.bytes
        selectLayers()
        trim()
    }

    private fun trim() {
        // Allow visible fallback layers to overlap their replacements up to the hard limit.
        while (bytes > budget) {
            val victim = images.keys.firstOrNull { it !in layers }
                ?: if (bytes > Tiles.CACHE_BYTES) layers.first { it !in wanted } else break
            images.remove(victim)
            bytes -= victim.bytes
            if (victim in layers) layers = layers - victim
        }
    }

    fun discardHistory() {
        budget = 0
        trim()
    }

    fun stop() {
        discardHistory()
        view = null
        frames = emptyList()
        plan = TilePlan()
    }

    fun clear() {
        images.clear()
        bytes = 0
        layers = emptyList()
        stop()
    }
}
