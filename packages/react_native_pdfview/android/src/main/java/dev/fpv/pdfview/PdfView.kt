package dev.fpv.pdfview

import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentCallbacks2
import android.content.res.Configuration
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.view.Choreographer
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.OverScroller
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.WritableMap
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.UIManagerHelper
import com.facebook.react.uimanager.events.Event
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt

private class PdfEvent(
    surface: Int, tag: Int, private val name: String, private val data: WritableMap
) : Event<PdfEvent>(surface, tag) {
    override fun getEventName() = name
    override fun getEventData() = data
    override fun canCoalesce() = false
}

internal class PdfView(private val react: ThemedReactContext) : View(react) {
    val marks = TextMarks(resources.displayMetrics.density)
    var pendingHighlights: String? = null
    var pendingHandles: String? = null
    var pendingMatch: Int? = null
    var selectionEnabled = true
    private var dragging: String? = null
    var options = LayoutOptions()
    var doubleTap = true
    var dark = false
    private var dragPage = 0
    var source = ""
    var sourceVersion = 0
    var requestedPage = 0
    var password = ""
    var hasPassword = false
    var spacing = 8f
    var minZoom = 1.0
    var maxZoom = 4.0

    private val main = Handler(Looper.getMainLooper())
    private val renderer = PageRenderer(
        { invalidate() }, ::report, react.getSystemService(ActivityManager::class.java)?.isLowRamDevice == true
    )
    private var visible = false
    private val memory = object : ComponentCallbacks2 {
        override fun onTrimMemory(level: Int) = renderer.discardHistory()
        @Deprecated("Use onTrimMemory")
        override fun onLowMemory() = renderer.discardHistory()
        override fun onConfigurationChanged(newConfig: Configuration) {}
    }
    private val scroller = OverScroller(context)
    private var sourceIdentity: Any? = null
    private var input: PdfSource? = null
    private var openedVersion = 0
    private var generation = 0
    private var pages = emptyList<PageSize>()
    private var viewport: Viewport? = null
    private var frames = emptyList<Frame>()
    private var lastPage = -1
    private var targetPage = 0
    private var pendingPoint: PagePoint? = null
    private var targetZoom = 1.0
    private var flingX = 0.0
    private var flingY = 0.0
    private var pinching = false
    private var touching = false
    private var lastPinch = 0L
    private val touch = TouchTransform(ViewConfiguration.get(context).scaledTouchSlop.toDouble())
    private var motion: ZoomMotion? = null
    private var startNanos = 0L
    private var renderZoom = 1.0
    private var previousZoom = 1.0
    private val settle = Runnable {
        renderZoom = zoomLevel
        refresh()
    }

    val zoomLevel get() = viewport?.zoom ?: 1.0
    val scrollPosition get() = viewport?.y ?: 0.0
    val isMoving get() = touching || motion != null || !scroller.isFinished
    val isSharp get() = !isMoving && renderer.sharp

    private val gap get() = (if (spacing.isFinite()) max(0f, spacing) else 8f) * resources.displayMetrics.density.toDouble()
    private val minimum get() = max(0.1, if (minZoom.isFinite()) minZoom else 1.0)
    private val maximum get() = max(minimum, if (maxZoom.isFinite()) maxZoom else 4.0)
    private fun clamp(value: Double) = value.coerceIn(minimum, maximum)

    private fun emit(name: String, fill: WritableMap.() -> Unit) {
        UIManagerHelper.getEventDispatcher(react)?.dispatchEvent(
            PdfEvent(UIManagerHelper.getSurfaceId(this), id, "topPdf$name", Arguments.createMap().apply {
                putInt("sourceVersion", sourceVersion)
                fill()
            })
        )
    }

    private fun report(error: PdfFailure) = emit("Error") {
        putString("code", error.code)
        putString("message", error.message)
    }

    fun applyProps() {
        val colorChanged = renderer.dark != dark
        if (colorChanged) renderer.dark = dark
        val secret = if (hasPassword) password else null
        val changed = input?.source != source
        if (changed) marks.clear()
        if (pendingHighlights != null || pendingHandles != null || pendingMatch != null) {
            pendingHighlights?.let(marks::highlight)
            pendingHandles?.let(marks::select)
            pendingMatch?.let { marks.active = it }
            pendingHighlights = null
            pendingHandles = null
            pendingMatch = null
            invalidate()
        }
        if (changed || openedVersion != sourceVersion) {
            if (changed) {
                input?.close()
                val identity = Any()
                sourceIdentity = identity
                input = PdfSource(context.applicationContext, source) { loaded, total, status ->
                    main.post {
                        if (sourceIdentity === identity) emit("Progress") {
                            putDouble("loaded", loaded.toDouble())
                            putDouble("total", total.toDouble())
                            putString("status", status)
                        }
                    }
                }
                targetZoom = 1.0
                pendingPoint = null
                targetPage = requestedPage
            }
            openedVersion = sourceVersion
            open(checkNotNull(input), secret)
        } else {
            if (viewport?.spacing != gap || viewport?.options != options) layoutPages()
            else if (colorChanged) refresh()
            if (!touching && viewport != null) {
                val goal = if (motion == null) zoomLevel else targetZoom
                if (goal != clamp(goal)) zoom(goal)
            }
        }
    }

    private fun open(next: PdfSource, secret: String?) {
        clear()
        val ticket = generation
        next.execute {
            val result = runCatching { next.open(secret) }
            main.post {
                if (ticket != generation) {
                    result.getOrNull()?.close()
                    return@post
                }
                result.fold({ doc ->
                    renderer.reset(doc)
                    pages = doc.pages
                    emit("Load") { putInt("pageCount", pages.size) }
                    layoutPages()
                }, { error ->
                    report(error as? PdfFailure ?: PdfFailure("internal", "Could not open PDF"))
                })
            }
        }
    }

    private fun clear() {
        generation++
        dragging = null
        touching = false
        pinching = false
        stopMotion()
        renderer.reset(null)
        pages = emptyList()
        viewport = null
        frames = emptyList()
        lastPage = -1
        invalidate()
    }

    fun dispose() {
        sourceIdentity = null
        marks.clear()
        clear()
        input?.close()
        input = null
    }

    override fun onSizeChanged(w: Int, h: Int, oldW: Int, oldH: Int) = layoutPages()

    private fun layoutPages() {
        if (pages.isEmpty() || width == 0 || height == 0) return
        stopMotion()
        val previous = viewport
        val view = Viewport(pages, width.toDouble(), height.toDouble(), gap, options)
        if (previous == null) {
            view.zoomAt(clamp(targetZoom), 0.0, 0.0)
            view.jump(targetPage, pendingPoint)
            pendingPoint = null
        } else {
            view.restore(previous)
        }
        viewport = view
        refresh()
    }

    fun query(id: Int, operation: String, page: Int, width: Int) {
        val ticket = generation
        val doc = renderer.document?.retain()
        ioWorkers.execute {
            val result = runCatching {
                doc?.use { it.query(operation, page, width) } ?: throw PdfFailure("notReady", "No open PDF")
            }
            main.post {
                if (generation != ticket) return@post
                val error = when (val cause = result.exceptionOrNull()) {
                    is OutOfMemoryError -> PdfFailure("memory", "Could not allocate image")
                    else -> cause
                }
                emit("Result") {
                    putInt("requestId", id)
                    putString("value", result.getOrDefault(""))
                    putString("code", if (error == null) "" else (error as? PdfFailure)?.code ?: "internal")
                    putString("message", error?.message ?: "")
                }
            }
        }
    }

    fun jump(page: Int, point: PagePoint? = null) {
        if (point?.finite == false) return
        stopMotion()
        targetPage = page
        val view = viewport
        if (view == null) {
            pendingPoint = point
            return
        }
        view.jump(page, point)
        refresh()
    }

    fun zoom(value: Double) {
        if (value.isFinite()) animateZoom(clamp(value), width / 2.0, height / 2.0)
    }

    private fun stopMotion() {
        scroller.forceFinished(true)
        if (motion != null) Choreographer.getInstance().removeFrameCallback(tick)
        motion = null
        main.removeCallbacks(settle)
    }

    private fun animateZoom(to: Double, x: Double, y: Double, spring: Boolean = false) {
        stopMotion()
        targetZoom = to
        val view = viewport ?: return
        if (view.zoom == to) {
            if (options.paging) view.settleZoom(view.current(view.visible()))
            refresh()
            return
        }
        motion = ZoomMotion(view.zoom, to, x, y, spring)
        startNanos = 0
        Choreographer.getInstance().postFrameCallback(tick)
    }

    private val tick = object : Choreographer.FrameCallback {
        override fun doFrame(time: Long) {
            val view = viewport ?: return
            val animation = motion ?: return
            if (startNanos == 0L) startNanos = time
            if (animation.step(view, (time - startNanos) / 1e6)) {
                motion = null
            } else Choreographer.getInstance().postFrameCallback(this)
            refresh()
        }
    }

    private fun refresh() {
        val view = viewport ?: return
        frames = view.visible()
        val page = view.current(frames)
        if (page != lastPage) {
            lastPage = page
            emit("PageChanged") { putInt("page", page) }
        }
        if (!pinching && motion == null) {
            main.removeCallbacks(settle)
            renderZoom = view.zoom
        } else if (view.zoom != previousZoom) {
            if (view.zoom >= renderZoom * 1.5 || view.zoom * 1.5 <= renderZoom) renderZoom = view.zoom
            main.removeCallbacks(settle)
            if (pinching) main.postDelayed(settle, 120)
        }
        previousZoom = view.zoom
        if (visible) renderer.update(view, frames, renderZoom, isHardwareAccelerated)
        invalidate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        context.applicationContext.registerComponentCallbacks(memory)
    }

    override fun onVisibilityAggregated(isVisible: Boolean) {
        super.onVisibilityAggregated(isVisible)
        visible = isVisible
        if (isVisible) refresh() else suspendRendering()
    }

    private fun finishZoom() {
        val view = viewport ?: return
        motion?.finish(view)
        val limit = clamp(view.zoom)
        if (view.zoom != limit) ZoomMotion(view.zoom, limit, width / 2.0, height / 2.0).finish(view)
    }

    private fun suspendRendering() {
        finishZoom()
        stopMotion()
        touching = false
        pinching = false
        dragging = null
        renderer.stop()
    }

    override fun onDetachedFromWindow() {
        context.applicationContext.unregisterComponentCallbacks(memory)
        visible = false
        suspendRendering()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        canvas.clipRect(0, 0, width, height)
        renderer.draw(canvas, frames, isMoving)
        marks.draw(canvas, frames, width, height)
        canvas.restore()
    }

    fun copyText(text: String) {
        context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("PDF", text))
    }

    private fun selection(action: String, x: Float, y: Float) {
        val hit = viewport?.hit(x.toDouble(), y.toDouble())
        if (action != "copy" && hit == null) return
        emit("Select") {
            putString("action", action)
            putInt("page", hit?.page ?: 0)
            putDouble("x", hit?.x ?: 0.0)
            putDouble("y", hit?.y ?: 0.0)
        }
    }

    private fun snap(velocity: Double) {
        val view = viewport ?: return
        val delta = (view.snapped(dragPage, view.offset + velocity * 0.18) - view.offset).roundToInt()
        if (delta == 0) return
        flingX = view.x
        flingY = view.y
        scroller.startScroll(0, 0, if (options.horizontal) delta else 0, if (options.horizontal) 0 else delta, 210)
        postInvalidateOnAnimation()
    }

    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent) = true

        override fun onLongPress(e: MotionEvent) {
            if (selectionEnabled && !pinching && lastPinch < e.downTime) selection("word", e.x, e.y)
        }

        override fun onFling(start: MotionEvent?, e: MotionEvent, vx: Float, vy: Float): Boolean {
            val view = viewport ?: return false
            if (e.eventTime - lastPinch < 100 || view.zoom != clamp(view.zoom)) return false
            if (options.paging) {
                snap(if (options.horizontal) -vx.toDouble() else -vy.toDouble())
                return true
            }
            flingX = view.x
            flingY = view.y
            scroller.fling(0, 0, -vx.roundToInt(), -vy.roundToInt(),
                (-view.x).roundToInt(), (view.maxX - view.x).roundToInt(),
                (-view.y).roundToInt(), (view.maxY - view.y).roundToInt())
            postInvalidateOnAnimation()
            return true
        }

        override fun onDoubleTapEvent(e: MotionEvent): Boolean {
            if (!doubleTap || e.actionMasked != MotionEvent.ACTION_UP || lastPinch >= e.downTime) return true
            val view = viewport ?: return false
            val next = if (view.zoom > minimum + 0.01) minimum else clamp(minimum * 2.5)
            animateZoom(next, e.x.toDouble(), e.y.toDouble())
            return true
        }

        override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
            val hit = viewport?.hit(e.x.toDouble(), e.y.toDouble()) ?: return false
            performClick()
            emit("Tap") {
                putInt("page", hit.page)
                putDouble("x", hit.x)
                putDouble("y", hit.y)
            }
            return true
        }
    })

    private fun track(event: MotionEvent) {
        val view = viewport ?: return
        val skip = if (event.actionMasked == MotionEvent.ACTION_POINTER_UP) event.actionIndex else -1
        val first = if (skip == 0) 1 else 0
        val second = if (skip == first + 1) first + 2 else first + 1
        var x = event.getX(first).toDouble()
        var y = event.getY(first).toDouble()
        var span = 0.0
        pinching = second < event.pointerCount
        if (pinching) {
            val dx = event.getX(second) - x
            val dy = event.getY(second) - y
            span = max(1.0, hypot(dx, dy))
            x += dx / 2
            y += dy / 2
        }
        if (event.actionMasked == MotionEvent.ACTION_MOVE) {
            if (touch.move(view, minimum, maximum, x, y, span)) refresh()
        } else {
            lastPinch = event.eventTime
            touch.rebase(x, y, span)
            refresh()
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            dragging = if (selectionEnabled && viewport != null) marks.hit(event.x, event.y) else null
        }
        dragging?.let { action ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    stopMotion()
                    parent?.requestDisallowInterceptTouchEvent(true)
                }
                MotionEvent.ACTION_MOVE -> if (action != "copy") selection(action, event.x, event.y)
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (action == "copy" && event.actionMasked == MotionEvent.ACTION_UP &&
                        marks.hit(event.x, event.y) == "copy") selection(action, event.x, event.y)
                    dragging = null
                }
            }
            return true
        }
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                stopMotion()
                parent?.requestDisallowInterceptTouchEvent(true)
                dragPage = lastPage.coerceAtLeast(0)
                touching = true
                lastPinch = 0
                touch.begin(zoomLevel, minimum, maximum, event.x.toDouble(), event.y.toDouble())
                refresh()
            }
            MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_POINTER_UP, MotionEvent.ACTION_MOVE -> track(event)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                touching = false
                pinching = false
                if (zoomLevel != clamp(zoomLevel)) {
                    animateZoom(clamp(zoomLevel), touch.focusX, touch.focusY, spring = true)
                } else refresh()
            }
        }
        gestures.onTouchEvent(event)
        val released = event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL
        if (options.paging && released && scroller.isFinished && motion == null) snap(0.0)
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        return true
    }

    override fun computeScroll() {
        if (scroller.computeScrollOffset()) {
            viewport?.move(flingX + scroller.currX, flingY + scroller.currY)
            refresh()
            postInvalidateOnAnimation()
        }
    }
}
