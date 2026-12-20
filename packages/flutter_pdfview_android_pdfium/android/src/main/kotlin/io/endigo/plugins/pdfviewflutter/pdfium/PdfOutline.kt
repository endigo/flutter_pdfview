package io.endigo.plugins.pdfviewflutter.pdfium

import com.shockwave.pdfium.PdfDocument

private const val MAX_OUTLINE_DEPTH = 32

/**
 * What `PdfOutlineEntry.fromMap` reads. PdfiumAndroid tells the page of a
 * bookmark, but neither the place on it nor the address of a web link.
 */
internal fun outlineEntries(
    bookmarks: List<PdfDocument.Bookmark>,
    depth: Int = 0,
): List<Map<String, Any?>> {
    if (depth == MAX_OUTLINE_DEPTH) return emptyList()
    return bookmarks.map { bookmark ->
        mapOf(
            "title" to bookmark.title.orEmpty(),
            "pageIndex" to bookmark.pageIdx.takeIf { it >= 0 },
            "children" to outlineEntries(bookmark.children, depth + 1),
        )
    }
}
