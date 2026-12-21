package com.github.barteksc.pdfviewer

import android.graphics.PointF
import android.graphics.RectF
import com.github.barteksc.pdfviewer.exception.PageRenderingException
import com.shockwave.pdfium.util.SizeF
import kotlin.math.abs

/*
 * What AndroidPdfViewer 3.2.8 keeps to its own package.
 */

/** Turns double-tap zoom on or off while a document is shown. */
internal fun PDFView.setDoubleTapEnabled(enabled: Boolean) = enableDoubletap(enabled)

/** A place on [page], in PDF points from the top left of the page as shown. */
internal data class PagePoint(val page: Int, val x: Float, val y: Float)

/** What is at ([x], [y]) in this view, or null beside and between the pages. */
internal fun PDFView.pagePointAt(x: Float, y: Float): PagePoint? {
    val file = pdfFile ?: return null
    val inDocument = PointF(x - currentXOffset, y - currentYOffset)
    val page = file.getPageAtOffset(if (isSwipeVertical) inDocument.y else inDocument.x, zoom)
    val along = file.getPageOffset(page, zoom)
    val across = file.getSecondaryPageOffset(page, zoom)
    val size = file.getScaledPageSize(page, zoom)
    if (size.width <= 0 || size.height <= 0) return null
    val onPage = if (isSwipeVertical) {
        PointF(inDocument.x - across, inDocument.y - along)
    } else {
        PointF(inDocument.x - along, inDocument.y - across)
    }
    if (onPage.x < 0 || onPage.y < 0 || onPage.x > size.width || onPage.y > size.height) return null

    val points = pageSizeInPoints(page) ?: return null
    return PagePoint(
        page,
        onPage.x / size.width * points.width,
        onPage.y / size.height * points.height,
    )
}

/** Where [page] is in this view, in pixels, or null without a document. */
internal fun PDFView.pageRect(page: Int): RectF? {
    val file = pdfFile ?: return null
    if (page !in 0 until file.pagesCount) return null
    val along = file.getPageOffset(page, zoom)
    val across = file.getSecondaryPageOffset(page, zoom)
    val size = file.getScaledPageSize(page, zoom)
    val left = currentXOffset + if (isSwipeVertical) across else along
    val top = currentYOffset + if (isSwipeVertical) along else across
    return RectF(left, top, left + size.width, top + size.height)
}

/** The size of [page] as shown, or null when it is damaged. Opens the page. */
internal fun PDFView.pageSizeInPoints(page: Int): SizeF? {
    val file = pdfFile ?: return null
    try {
        file.openPage(page)
    } catch (_: PageRenderingException) {
        return null
    }
    // Only the first attempt throws. Measuring a page that is not open does too.
    if (file.pageHasError(page)) return null
    // The library only tells page sizes in pixels, so measure how large a square
    // of 1000 points comes out on a page drawn at MEASURE by MEASURE pixels.
    val square = file.mapRectToDevice(page, 0, 0, MEASURE, MEASURE, RectF(0f, 0f, 1000f, 1000f))
    return SizeF(
        1000f * MEASURE / abs(square.right - square.left),
        1000f * MEASURE / abs(square.bottom - square.top),
    )
}

private const val MEASURE = 10_000
