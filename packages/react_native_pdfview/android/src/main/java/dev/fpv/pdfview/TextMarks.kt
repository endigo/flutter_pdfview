package dev.fpv.pdfview

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.RectF
import org.json.JSONArray
import org.json.JSONObject

internal class TextMarks(private val density: Float) {
    private data class Mark(val index: Int, val rect: RectF)
    private val search = mutableMapOf<Int, MutableList<Mark>>()
    private var page = -1
    private var selection = emptyList<RectF>()
    private var allowCopy = false
    private var start: PointF? = null
    private var end: PointF? = null
    private val button = RectF()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    var active = -1

    fun clear() {
        active = -1
        search.clear()
        select(null)
    }

    private fun JSONArray.rect(i: Int) = RectF(getDouble(i).toFloat(), getDouble(i + 1).toFloat(),
        getDouble(i + 2).toFloat(), getDouble(i + 3).toFloat())

    fun highlight(value: String?) {
        search.clear()
        if (value.isNullOrEmpty()) return
        val items = JSONArray(value)
        for (i in 0 until items.length()) {
            val row = items.getJSONArray(i)
            search.getOrPut(row.getInt(0)) { mutableListOf() }.add(Mark(row.getInt(1), row.rect(2)))
        }
    }

    fun select(value: String?) {
        page = -1
        start = null
        end = null
        button.setEmpty()
        selection = emptyList()
        if (value.isNullOrEmpty()) return
        val item = JSONObject(value)
        page = item.getInt("page")
        allowCopy = item.getBoolean("copy")
        val boxes = item.getJSONArray("rects")
        selection = List(boxes.length()) { boxes.getJSONArray(it).rect(0) }
    }

    fun hit(x: Float, y: Float): String? {
        fun distance(p: PointF?): Float = p?.let { PointF.length(it.x - x, it.y - y) } ?: Float.MAX_VALUE
        val a = distance(start)
        val b = distance(end)
        return when {
            button.contains(x, y) -> "copy"
            minOf(a, b) > 24 * density -> null
            a < b -> "start"
            else -> "end"
        }
    }

    fun draw(canvas: Canvas, frames: List<Frame>, width: Int, height: Int) {
        start = null
        end = null
        button.setEmpty()
        for (frame in frames) {
            fun screen(box: RectF) = RectF(
                (frame.left + box.left * frame.scale).toFloat(), (frame.top + box.top * frame.scale).toFloat(),
                (frame.left + box.right * frame.scale).toFloat(), (frame.top + box.bottom * frame.scale).toFloat())
            search[frame.page]?.forEach { mark ->
                paint.color = if (mark.index == active) 0x99ff9020.toInt() else 0x80ffde21.toInt()
                canvas.drawRect(screen(mark.rect), paint)
            }
            if (page != frame.page || selection.isEmpty()) continue
            paint.color = 0x663690ff
            selection.forEach { canvas.drawRect(screen(it), paint) }
            val a = screen(selection.first())
            val b = screen(selection.last())
            paint.color = 0xff1668d5.toInt()
            paint.strokeWidth = 2 * density
            start = PointF(a.left, a.top - 5 * density)
            end = PointF(b.right, b.bottom + 5 * density)
            canvas.drawLine(a.left, a.top, a.left, a.bottom, paint)
            canvas.drawLine(b.right, b.top, b.right, b.bottom, paint)
            canvas.drawCircle(a.left, a.top - 5 * density, 6 * density, paint)
            canvas.drawCircle(b.right, b.bottom + 5 * density, 6 * density, paint)
            if (!allowCopy || b.bottom < 0 || a.top >= height) continue
            val left = (a.centerX() - 34 * density).coerceIn(0f, maxOf(0f, width - 68 * density))
            val preferred = if (a.top >= 54 * density) a.top - 54 * density else b.bottom + 16 * density
            val top = preferred.coerceIn(0f, maxOf(0f, height - 36 * density))
            button.set(left, top, left + 68 * density, top + 36 * density)
            paint.color = 0xff212b38.toInt()
            canvas.drawRoundRect(button, 8 * density, 8 * density, paint)
            paint.color = Color.WHITE
            paint.textSize = 15 * density
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(contextLabel, button.centerX(), button.centerY() - (paint.ascent() + paint.descent()) / 2, paint)
        }
    }

    private val contextLabel = android.content.res.Resources.getSystem().getString(android.R.string.copy)
}
