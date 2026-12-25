package io.endigo.plugins.pdfviewflutter

import kotlin.math.roundToInt

/** Mirrors Dart `PdfPageMode`. */
enum class PageMode {
    SINGLE,
    DOUBLE,
    AUTO,
}

/** Mirrors Dart `FitPolicy`. */
enum class FitPolicy {
    WIDTH,
    HEIGHT,
    BOTH,
}

/**
 * Pure geometry shared by the androidx.pdf engine, kept free of Android types
 * so it can be unit-tested on the JVM.
 *
 * androidx.pdf's `PdfView.zoom` is absolute: 1 means one screen pixel per PDF
 * point. The Dart API (and AndroidPdfViewer before it) uses a *relative* scale,
 * where 1 is "page fitted to the view per [FitPolicy]". These helpers convert
 * between the two so `getScale` / `setScale` / `minZoom` / `maxZoom` keep their
 * meaning across engines.
 */
object ViewportMath {

    /** Pixels by which a later page must show more than an earlier one. */
    private const val TIE = 0.5f

    /** Width in dp from which [PageMode.AUTO] shows two pages. */
    const val DOUBLE_PAGE_MIN_WIDTH_DP = 600

    /** How many pages are shown side by side in a view [viewWidth] pixels wide. */
    @JvmStatic
    fun pagesPerRow(mode: PageMode, pageCount: Int, viewWidth: Int, density: Float): Int {
        val twoPages = when (mode) {
            PageMode.SINGLE -> false
            PageMode.DOUBLE -> true
            PageMode.AUTO -> viewWidth >= DOUBLE_PAGE_MIN_WIDTH_DP * density
        }
        return if (twoPages && pageCount > 1) 2 else 1
    }

    /**
     * The width `PdfView` gives a row, in its content coordinates: the widest
     * page, or the widest page of each of the two columns and the [gap] between
     * them.
     */
    @JvmStatic
    fun rowWidth(pageWidths: FloatArray, pagesPerRow: Int, gap: Float): Float {
        val columns = FloatArray(pagesPerRow)
        for ((page, width) in pageWidths.withIndex()) {
            columns[page % pagesPerRow] = maxOf(columns[page % pagesPerRow], width)
        }
        return columns.sum() + gap * (pagesPerRow - 1)
    }

    /**
     * The top of [page] in the content coordinates of `PdfView`, once that has
     * measured the pages before it. There is a [gap] between two rows.
     */
    @JvmStatic
    fun pageTop(page: Int, pageHeights: FloatArray, pagesPerRow: Int, gap: Float): Float {
        var top = 0f
        for (first in 0 until page - page % pagesPerRow step pagesPerRow) {
            val row = first until first + pagesPerRow
            top += row.maxOf { pageHeights[it] } + gap
        }
        return top
    }

    /**
     * The left of [page] in the content coordinates of `PdfView`, which shows
     * [viewportWidth] of them from [viewportLeft] on. It moves a page that is
     * narrower than its row along with the view.
     */
    @JvmStatic
    fun pageLeft(
        page: Int,
        pageWidths: FloatArray,
        pagesPerRow: Int,
        gap: Float,
        viewportLeft: Float,
        viewportWidth: Float,
    ): Float {
        val width = pageWidths[page]
        val rowWidth = rowWidth(pageWidths, pagesPerRow, gap)
        if (pagesPerRow == 2) {
            val middle = pageWidths.filterIndexed { index, _ -> index % 2 == 0 }.max()
            val margin = maxOf(0f, (viewportWidth - rowWidth) / 2)
            return margin + middle + if (page % 2 == 0) -width else gap
        }
        return when {
            width < viewportWidth -> maxOf(0f, viewportLeft + (viewportWidth - width) / 2)
            viewportLeft + viewportWidth > rowWidth -> rowWidth - width
            viewportLeft > 0f && rowWidth > viewportWidth ->
                viewportLeft * (rowWidth - width) / (rowWidth - viewportWidth)
            else -> 0f
        }
    }

    /**
     * The absolute `PdfView.zoom` at which the widest row (or tallest page)
     * fits the view, or 0 when the view or the document has not been measured
     * yet.
     */
    @JvmStatic
    fun fitZoom(
        policy: FitPolicy,
        viewWidth: Int,
        viewHeight: Int,
        maxPageWidth: Float,
        maxPageHeight: Float,
    ): Float {
        if (viewWidth <= 0 || viewHeight <= 0 || maxPageWidth <= 0f || maxPageHeight <= 0f) {
            return 0f
        }
        val byWidth = viewWidth / maxPageWidth
        val byHeight = viewHeight / maxPageHeight
        return when (policy) {
            FitPolicy.WIDTH -> byWidth
            FitPolicy.HEIGHT -> byHeight
            FitPolicy.BOTH -> minOf(byWidth, byHeight)
        }
    }

    /** Dart-facing relative scale for an absolute [viewZoom]; 1 before the first fit. */
    @JvmStatic
    fun toRelativeScale(viewZoom: Float, fitZoom: Float): Float =
        if (fitZoom > 0f && viewZoom > 0f) viewZoom / fitZoom else 1f

    /** Absolute `PdfView.zoom` for a Dart-facing relative [scale]. */
    @JvmStatic
    fun toViewZoom(scale: Float, fitZoom: Float): Float = scale * fitZoom

    /**
     * [top], the place on a page at the top of the view, moved as little as
     * needed for half of the page, or half a view of it, to be visible.
     */
    @JvmStatic
    fun topInside(top: Float, pageHeight: Float, viewHeight: Float): Float =
        top.coerceIn(0f, pageHeight - minOf(pageHeight, viewHeight) / 2f)

    /**
     * The page that occupies the most of a viewport of [viewportHeight]
     * pixels, given each visible page's on-screen [tops] and [bottoms]. Ties go
     * to the earlier page, also when rounding makes the later one a little
     * taller; returns [fallback] when nothing is visible.
     */
    @JvmStatic
    fun mostVisiblePage(
        pages: IntArray,
        tops: FloatArray,
        bottoms: FloatArray,
        viewportHeight: Float,
        fallback: Int,
    ): Int {
        var best = fallback
        var bestVisible = 0f
        for (i in pages.indices) {
            val visible = minOf(bottoms[i], viewportHeight) - maxOf(tops[i], 0f)
            if (visible > bestVisible + TIE) {
                bestVisible = visible
                best = pages[i]
            }
        }
        return best
    }

    /**
     * The scroll position that keeps the content in the middle of a view of
     * [viewSize] pixels there, when the zoom becomes [ratio] times as large.
     */
    @JvmStatic
    fun scrollAfterZoom(scroll: Int, viewSize: Int, ratio: Float): Int =
        ((scroll + viewSize / 2f) * ratio - viewSize / 2f).roundToInt()

    /**
     * Whether a jump to [target] has arrived, rather than waiting for PdfView to
     * measure the pages on the way. Seeing a part of the page is not enough: the
     * next row often shows below the one the reader is on.
     */
    @JvmStatic
    fun jumpArrived(
        target: Int,
        pagesPerRow: Int,
        pageCount: Int,
        pages: IntArray,
        tops: FloatArray,
        bottoms: FloatArray,
        viewportHeight: Float,
    ): Boolean {
        val row = pages.indices.filter {
            pages[it] / pagesPerRow == target / pagesPerRow &&
                bottoms[it] > 0f && tops[it] < viewportHeight
        }
        if (row.isEmpty()) return false
        val leads = mostVisiblePage(pages, tops, bottoms, viewportHeight, -1) / pagesPerRow ==
            target / pagesPerRow
        val middle = viewportHeight / 2f
        return leads ||
            row.any { tops[it] <= 1f || (tops[it] <= middle && bottoms[it] >= middle) } ||
            // Nothing is left to scroll.
            pages.indices.any {
                pages[it] == pageCount - 1 && bottoms[it] <= viewportHeight + 1f
            }
    }

    /**
     * The current page when pages are shown in pairs: the [pinned] page, which
     * a jump was aimed at, while all of its pair is visible or that pair takes
     * up most of the view, or else the first page of the pair that does.
     */
    @JvmStatic
    fun currentPageOfPairs(
        pages: IntArray,
        tops: FloatArray,
        bottoms: FloatArray,
        viewportHeight: Float,
        fallback: Int,
        pinned: Int?,
    ): Int {
        val mostVisible = mostVisiblePage(pages, tops, bottoms, viewportHeight, fallback)
        val first = mostVisible - mostVisible % 2
        if (pinned == null || pinned / 2 == first / 2) return pinned ?: first
        val pair = pages.indices.filter { pages[it] / 2 == pinned / 2 }
        val allVisible = pair.isNotEmpty() &&
            pair.all { tops[it] > -1f && bottoms[it] < viewportHeight + 1f }
        return if (allVisible) pinned else first
    }

    /**
     * Whether androidx.pdf can search and select text on this device.
     *
     * Its Android 9+ support covers opening and rendering only; text search
     * needs Android 15 (API 35), or Android 11+ with the S SDK extension at
     * level 13 or higher (the platform's PdfRendererPreV). Below that the
     * renderer throws "Operation supported above S + SDK extension >= 13".
     */
    @JvmStatic
    fun textLayerAvailable(sdkInt: Int, sExtensionVersion: Int): Boolean =
        sdkInt >= 35 || (sdkInt >= 30 && sExtensionVersion >= 13)

    /** Index after [current] in a list of [count] matches, wrapping around. */
    @JvmStatic
    fun nextMatchIndex(current: Int, count: Int): Int =
        if (count <= 0) -1 else (current + 1).mod(count)

    /** Index before [current] in a list of [count] matches, wrapping around. */
    @JvmStatic
    fun previousMatchIndex(current: Int, count: Int): Int =
        if (count <= 0) -1 else if (current <= 0) count - 1 else current - 1

    /**
     * Whether a case-insensitive hit of [query] starting at [start] in
     * [pageText] also matches case-sensitively. Fails open (returns true) when
     * [start] does not land inside [pageText], so an index mismatch between the
     * search and the extracted text never hides a real match.
     */
    @JvmStatic
    fun matchesCaseSensitively(pageText: String?, start: Int, query: String): Boolean {
        if (pageText == null || start < 0 || start + query.length > pageText.length) {
            return true
        }
        return pageText.regionMatches(start, query, 0, query.length, ignoreCase = false)
    }
}
