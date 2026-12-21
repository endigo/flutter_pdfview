package io.endigo.plugins.pdfviewflutter.pdfium

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.View

/** Where a page is in the view, and how many pixels one of its points takes. */
internal class PagePlace(val rect: RectF, val scale: Float)

/**
 * Draws the highlights and markers of the app on top of the PDF view.
 *
 * It is a view of its own because the color theme is a filter on the layer of
 * the PDF view, which would change their colors too. It takes no touches.
 *
 * [placeOf] tells where a page is, or null while it is not shown.
 */
@SuppressLint("ViewConstructor")
internal class AnnotationLayer(
    context: Context,
    private val placeOf: (page: Int) -> PagePlace?,
) : View(context) {

    private var marks: Map<Int, List<PageMark>> = emptyMap()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** The pages that have marks. */
    val pages: Set<Int> get() = marks.keys

    /** Shows the `annotations` setting sent by Dart instead of the marks before. */
    fun show(annotations: Any?) {
        marks = PageMark.listFrom(annotations).groupBy { it.page }
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        for ((page, onPage) in marks) {
            val place = placeOf(page) ?: continue
            if (!place.rect.intersects(0f, 0f, width.toFloat(), height.toFloat())) continue
            canvas.save()
            canvas.clipRect(place.rect)
            canvas.translate(place.rect.left, place.rect.top)
            canvas.scale(place.scale, place.scale)
            for (mark in onPage) mark.draw(canvas, paint)
            canvas.restore()
        }
    }
}

/** A mark on a page, in PDF points from the top left of the page as it is shown. */
internal sealed class PageMark(val page: Int, protected val color: Int) {

    /** Draws on [canvas], where one unit is a point. */
    abstract fun draw(canvas: Canvas, paint: Paint)

    class Highlight(page: Int, color: Int, rects: List<RectF>) : PageMark(page, color) {
        // One path, so that lines that overlap are not darker there.
        private val area = Path().apply {
            for (rect in rects) addRect(rect, Path.Direction.CW)
        }

        override fun draw(canvas: Canvas, paint: Paint) {
            paint.style = Paint.Style.FILL
            paint.color = color
            canvas.drawPath(area, paint)
        }
    }

    class Marker(
        page: Int,
        color: Int,
        private val x: Float,
        private val y: Float,
        private val radius: Float,
    ) : PageMark(page, color) {
        override fun draw(canvas: Canvas, paint: Paint) {
            paint.style = Paint.Style.FILL
            paint.color = color
            canvas.drawCircle(x, y, radius * 0.9f, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = radius * 0.2f
            paint.color = Color.WHITE
            canvas.drawCircle(x, y, radius * 0.9f, paint)
        }
    }

    companion object {
        /** Reads `PdfAnnotation.toMap` of Dart, skipping kinds this version does not know. */
        fun listFrom(annotations: Any?): List<PageMark> =
            (annotations as? List<*>).orEmpty().mapNotNull { (it as? Map<*, *>)?.let(::from) }

        private fun from(map: Map<*, *>): PageMark? {
            val page = (map["page"] as? Number)?.toInt() ?: return null
            val color = (map["color"] as? Number)?.toInt() ?: return null
            return when (map["type"]) {
                "highlight" -> Highlight(
                    page,
                    color,
                    (map["rects"] as? List<*>).orEmpty().mapNotNull { rect ->
                        val sides = (rect as? List<*>)?.mapNotNull { (it as? Number)?.toFloat() }
                        sides?.takeIf { it.size == 4 }?.let { RectF(it[0], it[1], it[2], it[3]) }
                    },
                )
                "marker" -> Marker(
                    page,
                    color,
                    (map["x"] as? Number)?.toFloat() ?: return null,
                    (map["y"] as? Number)?.toFloat() ?: return null,
                    (map["radius"] as? Number)?.toFloat() ?: return null,
                )
                else -> null
            }
        }
    }
}
