package dev.fpv.pdfview

import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import android.widget.OverScroller
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.WritableMap
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.UIManagerHelper
import com.facebook.react.uimanager.events.Event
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
    var source = ""
    var requestedPage = 0
    var password = ""
    var hasPassword = false
    var spacing = 8f
    var minZoom = 1.0
    var maxZoom = 4.0

    private val main = Handler(Looper.getMainLooper())
    private val renderer = PageRenderer({ invalidate() }, ::report)
    private val scroller = OverScroller(context)
    private var input: PdfSource? = null
    private var openedWith: String? = null
    private var generation = 0
    private var pages = emptyList<PageSize>()
    private var viewport: Viewport? = null
    private var frames = emptyList<Frame>()
    private var lastPage = -1
    private var lastRequested = 0
    private var targetPage = 0
    private var targetZoom = 1.0
    private var pinching = false
    private var multitouch = false
    private var flingX = 0.0
    private var flingY = 0.0
    private val gap get() = max(0f, spacing) * resources.displayMetrics.density.toDouble()
    private val minimum get() = max(0.1, minZoom)
    private fun clamp(value: Double) = value.coerceIn(minimum, max(minimum, maxZoom))

    private fun emit(name: String, fill: WritableMap.() -> Unit) {
        UIManagerHelper.getEventDispatcher(react)?.dispatchEvent(
            PdfEvent(UIManagerHelper.getSurfaceId(this), id, "topPdf$name", Arguments.createMap().apply(fill))
        )
    }

    private fun report(error: PdfFailure) = emit("Error") {
        putString("code", error.code)
        putString("message", error.message)
    }

    fun applyProps() {
        val secret = if (hasPassword) password else null
        val changed = input?.source != source
        if (changed || openedWith != secret) {
            if (changed) {
                input?.close()
                input = PdfSource(context.applicationContext, source)
                targetZoom = 1.0
            }
            openedWith = secret
            lastRequested = requestedPage
            targetPage = requestedPage
            open(checkNotNull(input), secret)
        } else {
            if (viewport?.spacing != gap) layoutPages()
            viewport?.let { if (it.zoom != clamp(it.zoom)) zoom(it.zoom) }
            if (lastRequested != requestedPage) {
                lastRequested = requestedPage
                jump(requestedPage)
            }
        }
    }

    private fun open(next: PdfSource, secret: String?) {
        clear()
        val ticket = generation
        ioWorkers.execute {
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
        scroller.forceFinished(true)
        renderer.reset(null)
        pages = emptyList()
        viewport = null
        frames = emptyList()
        lastPage = -1
        invalidate()
    }

    fun dispose() {
        clear()
        input?.close()
        input = null
    }

    override fun onSizeChanged(w: Int, h: Int, oldW: Int, oldH: Int) = layoutPages()

    private fun layoutPages() {
        if (pages.isEmpty() || width == 0 || height == 0) return
        scroller.forceFinished(true)
        val previous = viewport
        val view = Viewport(pages, width.toDouble(), height.toDouble(), gap)
        if (previous == null) {
            view.zoomAt(clamp(targetZoom), 0.0, 0.0)
            view.jump(targetPage)
        } else {
            view.restore(previous)
        }
        viewport = view
        refresh()
    }

    fun jump(page: Int) {
        scroller.forceFinished(true)
        targetPage = page
        viewport?.jump(page)
        refresh()
    }

    fun zoom(value: Double) {
        if (!value.isFinite()) return
        scroller.forceFinished(true)
        targetZoom = clamp(value)
        viewport?.zoomAt(targetZoom, width / 2.0, height / 2.0)
        refresh()
    }

    private fun refresh() {
        val view = viewport ?: return
        frames = view.visible()
        val page = view.current(frames)
        if (page != lastPage) {
            lastPage = page
            emit("PageChanged") { putInt("page", page) }
        }
        if (isAttachedToWindow) renderer.update(view, frames, !pinching)
        invalidate()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refresh()
    }

    override fun onDetachedFromWindow() {
        scroller.forceFinished(true)
        renderer.stop()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        canvas.clipRect(0, 0, width, height)
        renderer.draw(canvas, frames)
        canvas.restore()
    }

    private val pinch = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        private var focusX = 0.0
        private var focusY = 0.0

        override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
            focusX = detector.focusX.toDouble()
            focusY = detector.focusY.toDouble()
            pinching = true
            refresh()
            return true
        }

        override fun onScale(detector: ScaleGestureDetector): Boolean {
            val view = viewport ?: return false
            val x = detector.focusX.toDouble()
            val y = detector.focusY.toDouble()
            view.zoomAt(clamp(view.zoom * detector.scaleFactor), focusX, focusY, x, y)
            focusX = x
            focusY = y
            refresh()
            return true
        }

        override fun onScaleEnd(detector: ScaleGestureDetector) {
            pinching = false
            refresh()
        }
    }).apply { isQuickScaleEnabled = false }

    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent) = true

        override fun onScroll(start: MotionEvent?, e: MotionEvent, dx: Float, dy: Float): Boolean {
            val view = viewport ?: return false
            if (!pinching && e.pointerCount == 1) {
                view.move(view.x + dx, view.y + dy)
                refresh()
            }
            return true
        }

        override fun onFling(start: MotionEvent?, e: MotionEvent, vx: Float, vy: Float): Boolean {
            val view = viewport ?: return false
            if (multitouch) return false
            flingX = view.x
            flingY = view.y
            scroller.fling(0, 0, -vx.roundToInt(), -vy.roundToInt(),
                (-view.x).roundToInt(), (view.maxX - view.x).roundToInt(),
                (-view.y).roundToInt(), (view.maxY - view.y).roundToInt())
            postInvalidateOnAnimation()
            return true
        }

        override fun onDoubleTap(e: MotionEvent): Boolean {
            val view = viewport ?: return false
            val next = if (view.zoom > minimum + 0.01) minimum else clamp(minimum * 2.5)
            view.zoomAt(next, e.x.toDouble(), e.y.toDouble())
            refresh()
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
    }).apply { setIsLongpressEnabled(false) }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            scroller.forceFinished(true)
            parent?.requestDisallowInterceptTouchEvent(true)
            multitouch = false
        }
        if (event.pointerCount > 1) multitouch = true
        pinch.onTouchEvent(event)
        gestures.onTouchEvent(event)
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
