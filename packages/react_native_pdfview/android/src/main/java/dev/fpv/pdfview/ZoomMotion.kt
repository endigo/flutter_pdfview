package dev.fpv.pdfview

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.pow

internal class TouchTransform(private val slop: Double) {
    private var x = 0.0
    private var y = 0.0
    private var span = 0.0
    private var dragging = false
    private var rawZoom = 1.0
    var focusX = 0.0
        private set
    var focusY = 0.0
        private set

    fun begin(zoom: Double, min: Double, max: Double, x: Double, y: Double) {
        val limit = zoom.coerceIn(min, max)
        val excess = ln(zoom / limit)
        // Invert the resistance curve when a finger interrupts a spring.
        rawZoom = limit * exp(excess / (1 - 4 * abs(excess)).coerceAtLeast(0.01))
        rebase(x, y, 0.0)
        dragging = false
    }

    fun rebase(x: Double, y: Double, span: Double) {
        this.x = x
        this.y = y
        this.span = span
        dragging = true
        if (span > 0) {
            focusX = x
            focusY = y
        }
    }

    fun move(view: Viewport, min: Double, max: Double, x: Double, y: Double, span: Double): Boolean {
        if (!dragging) {
            val distance = hypot(x - this.x, y - this.y)
            if (distance <= slop) return false
            this.x += (x - this.x) * slop / distance
            this.y += (y - this.y) * slop / distance
            dragging = true
        }
        if (span > 0 && this.span > 0) {
            rawZoom *= span / this.span
            val limit = rawZoom.coerceIn(min, max)
            val excess = ln(rawZoom / limit)
            val zoom = limit * exp(excess / (1 + 4 * abs(excess)))
            view.zoomAt(zoom, this.x, this.y, x, y)
            focusX = x
            focusY = y
        } else {
            view.move(view.x + this.x - x, view.y + this.y - y)
            focusX += x - this.x
            focusY += y - this.y
        }
        this.x = x
        this.y = y
        this.span = span
        return true
    }
}

internal class ZoomMotion(
    private val from: Double,
    private val to: Double,
    private val x: Double,
    private val y: Double,
    private val spring: Boolean = false,
) {
    private var page: Int? = null

    fun step(view: Viewport, elapsedMs: Double): Boolean {
        if (view.options.paging && page == null) page = view.current(view.visible())
        val t = (elapsedMs / if (spring) 260 else 200).coerceIn(0.0, 1.0)
        val eased = if (spring) 1 - (1 + 9 * t) * exp(-9 * t) else t * t * (3 - 2 * t)
        view.zoomAt(if (t == 1.0) to else from * (to / from).pow(eased), x, y)
        page?.let(view::settleZoom)
        return t == 1.0
    }

    fun finish(view: Viewport) = step(view, Double.POSITIVE_INFINITY)
}
