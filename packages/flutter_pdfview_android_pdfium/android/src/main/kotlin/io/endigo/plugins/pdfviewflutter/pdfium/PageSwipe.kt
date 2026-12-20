package io.endigo.plugins.pdfviewflutter.pdfium

import android.content.Context
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.ViewConfiguration
import kotlin.math.abs

/**
 * Turns pages at the end of a horizontal swipe, for `animatePageChanges: false`.
 *
 * AndroidPdfViewer always drags the next page in. So a sideways swipe is kept
 * from it, and it only gets to see taps, vertical scrolling and pinches. While
 * [isActive] is false, as for a zoomed page, it gets everything.
 *
 * [turn] is called with 1 for a swipe to the left and -1 for one to the right.
 */
internal class PageSwipe(
    context: Context,
    private val isActive: () -> Boolean,
    private val turn: (Int) -> Unit,
) {
    private enum class State { OFF, UNDECIDED, VERTICAL, HORIZONTAL }

    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val density = context.resources.displayMetrics.density
    private var state = State.OFF
    private var downX = 0f
    private var downY = 0f
    private var velocity: VelocityTracker? = null

    /** Handles [event], passing on to [view] what is not part of a swipe. */
    fun onTouchEvent(event: MotionEvent, view: (MotionEvent) -> Boolean): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x
                downY = event.y
                state = if (isActive()) State.UNDECIDED else State.OFF
                velocity?.recycle()
                velocity = if (state == State.OFF) null else VelocityTracker.obtain()
            }
            MotionEvent.ACTION_POINTER_DOWN ->
                if (state != State.HORIZONTAL) {
                    state = State.OFF
                }
            MotionEvent.ACTION_MOVE ->
                if (state == State.UNDECIDED) {
                    decide(event, view)
                }
        }
        velocity?.addMovement(event)
        val handled = when (state) {
            State.OFF -> view(event)
            State.HORIZONTAL -> true
            else -> {
                // Without the sideways part, which would show the next page.
                val straight = MotionEvent.obtain(event)
                straight.setLocation(downX, event.y)
                view(straight).also { straight.recycle() }
            }
        }
        if (event.actionMasked == MotionEvent.ACTION_UP && state == State.HORIZONTAL) {
            finish(event)
        }
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
            state = State.OFF
            velocity?.recycle()
            velocity = null
        }
        return handled
    }

    private fun decide(event: MotionEvent, view: (MotionEvent) -> Boolean) {
        val dx = abs(event.x - downX)
        val dy = abs(event.y - downY)
        if (dx <= touchSlop && dy <= touchSlop) return
        if (dx <= dy) {
            state = State.VERTICAL
            return
        }
        state = State.HORIZONTAL
        val cancel = MotionEvent.obtain(event)
        cancel.action = MotionEvent.ACTION_CANCEL
        view(cancel)
        cancel.recycle()
    }

    private fun finish(event: MotionEvent) {
        val travel = event.x - downX
        velocity?.computeCurrentVelocity(1000)
        val speed = (velocity?.xVelocity ?: 0f) * if (travel < 0) -1 else 1
        if (abs(travel) >= MIN_TRAVEL_DP * density || speed >= MIN_SPEED_DP * density) {
            turn(if (travel < 0) 1 else -1)
        }
    }

    private companion object {
        const val MIN_TRAVEL_DP = 50
        const val MIN_SPEED_DP = 300
    }
}
