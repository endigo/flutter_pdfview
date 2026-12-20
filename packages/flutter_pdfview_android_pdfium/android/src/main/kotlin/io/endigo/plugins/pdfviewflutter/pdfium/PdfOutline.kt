package io.endigo.plugins.pdfviewflutter.pdfium

private const val MAX_OUTLINE_DEPTH = 32

/** Few enough to read on the UI thread. */
private const val MAX_OUTLINE_ENTRIES = 10_000

/** For all titles together. */
private const val MAX_OUTLINE_TEXT = 1_000_000

/** The bookmarks of a document as PDFium stores them. */
internal interface BookmarkTree {
    /** The first bookmark below [parent], or the first of all without one. */
    fun firstChild(parent: Long?): Long?
    fun nextSibling(bookmark: Long): Long?
    fun title(bookmark: Long): String?

    /** The page [bookmark] leads to, negative without one. */
    fun page(bookmark: Long): Long
}

/**
 * What `PdfOutlineEntry.fromMap` reads. PdfiumAndroid tells the page of a
 * bookmark, but neither the place on it nor the address of a web link. What
 * exceeds a limit is left out.
 */
internal fun outlineEntries(tree: BookmarkTree): List<Map<String, Any?>> {
    // Every bookmark is read once, so an outline that loops still ends.
    val seen = HashSet<Long>()
    var text = 0

    fun entries(parent: Long?, depth: Int): List<Map<String, Any?>> {
        val entries = ArrayList<Map<String, Any?>>()
        if (depth == MAX_OUTLINE_DEPTH) return entries
        var next = tree.firstChild(parent)
        while (next != null && seen.size < MAX_OUTLINE_ENTRIES && seen.add(next)) {
            val title = tree.title(next).orEmpty()
            text += title.length
            if (text > MAX_OUTLINE_TEXT) break
            entries += mapOf(
                "title" to title,
                "pageIndex" to tree.page(next).takeIf { it >= 0 },
                "children" to entries(next, depth + 1),
            )
            next = tree.nextSibling(next)
        }
        return entries
    }
    return entries(null, 0)
}
