package io.endigo.plugins.pdfviewflutter

import android.graphics.RectF
import android.util.Log
import androidx.pdf.PdfDocument
import java.text.Normalizer
import kotlin.coroutines.coroutineContext
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.ensureActive

/**
 * The text of a page, with left, top, right and bottom of the box of every UTF-16
 * unit in points of the page as shown. What draws nothing has four zeros.
 */
internal class PageText(val text: String, val boxes: FloatArray)

/**
 * Reads the text of [page].
 *
 * The platform returns the text without places, and places only for search results.
 * So this searches for every different character of the page, the most frequent first.
 * Each search loads the page again. After [searchTime] the characters that were not
 * searched for stay without a box.
 */
internal suspend fun readPageText(
    pdf: PdfDocument,
    page: Int,
    searchTime: Duration = 10.seconds,
): PageText {
    val stored = pdf.getPageContent(page)?.textContents.orEmpty().joinToString("") { it.text }
    val hits = findCharacters(pdf, page, stored, searchTime)
    return readable(stored, boxesOf(stored, hits))
}

private class Hit(val character: Int, val index: Int, val box: RectF)

private suspend fun findCharacters(
    pdf: PdfDocument,
    page: Int,
    text: String,
    searchTime: Duration,
): List<Hit> {
    val hits = mutableListOf<Hit>()
    val started = TimeSource.Monotonic.markNow()
    for (variants in drawnCharacters(text)) {
        val expected = variants.values.sum()
        for (character in variants.keys) {
            coroutineContext.ensureActive()
            if (started.elapsedNow() >= searchTime) {
                Log.w("PageText", "Page $page takes too long; some characters have no box")
                return hits
            }
            val found = findCharacter(pdf, page, character)
            hits += found
            // The search may ignore case and accents, and has then found all variants.
            if (found.size >= expected) break
        }
    }
    return hits
}

/** How often each character occurs, grouped by [baseOf] and the most frequent first. */
private fun drawnCharacters(text: String): List<Map<Int, Int>> {
    val counts = HashMap<Int, Int>()
    var offset = 0
    while (offset < text.length) {
        val character = text.codePointAt(offset)
        counts.merge(character, 1, Int::plus)
        offset += Character.charCount(character)
    }
    return counts.entries
        .filterNot { (character, _) -> drawsNothing(character) }
        .sortedByDescending { it.value }
        .groupBy({ baseOf(it.key) }, { it.key to it.value })
        .values
        .map { it.toMap() }
        .sortedByDescending { it.values.sum() }
}

private fun drawsNothing(character: Int): Boolean =
    character == 0 || Character.isWhitespace(character) || Character.isSpaceChar(character) ||
        Character.getType(character) == Character.SURROGATE.toInt()

/** [character] without case and accents. */
private fun baseOf(character: Int): String {
    val lowercase = String(Character.toChars(Character.toLowerCase(character)))
    val base = Normalizer.normalize(lowercase, Normalizer.Form.NFD)
        .filterNot { Character.getType(it) == Character.NON_SPACING_MARK.toInt() }
    return base.ifEmpty { lowercase }
}

private suspend fun findCharacter(pdf: PdfDocument, page: Int, character: Int): List<Hit> {
    val matches = try {
        pdf.searchDocument(String(Character.toChars(character)), page..page).get(page)
    } catch (_: IllegalArgumentException) {
        // PageMatchBounds refuses a match without a box, and the search fails with it.
        null
    }
    return matches.orEmpty().mapNotNull { match ->
        match.bounds.firstOrNull()?.let { Hit(character, match.textStartIndex, it) }
    }
}

private fun boxesOf(text: String, hits: List<Hit>): FloatArray {
    val boxes = FloatArray(text.length * 4)
    for ((offset, box) in placedHits(text, hits)) {
        val (left, right) = withExtent(box.left, box.right)
        val (top, bottom) = withExtent(box.top, box.bottom)
        repeat(Character.charCount(text.codePointAt(offset))) { unit ->
            floatArrayOf(left, top, right, bottom).copyInto(boxes, (offset + unit) * 4)
        }
    }
    return boxes
}

/**
 * The offset in [text] of each hit. Whether the platform counts a surrogate pair as one
 * character or as two depends on its version, so the count that fits more hits is used.
 */
private fun placedHits(text: String, hits: List<Hit>): List<Pair<Int, RectF>> {
    val bases = HashMap<Int, String>()
    fun base(character: Int) = bases.getOrPut(character) { baseOf(character) }
    fun placedBy(offsetOf: (index: Int) -> Int?) = hits.mapNotNull { hit ->
        val offset = offsetOf(hit.index)?.takeIf { it in text.indices }
        if (offset == null || base(text.codePointAt(offset)) != base(hit.character)) {
            null
        } else {
            offset to hit.box
        }
    }

    val byUnit = placedBy { it }
    if (text.none(Char::isSurrogate)) return byUnit
    val characterStarts = text.indices.filterNot {
        it > 0 && text[it].isLowSurrogate() && text[it - 1].isHighSurrogate()
    }
    val byCharacter = placedBy(characterStarts::getOrNull)
    return if (byCharacter.size > byUnit.size) byCharacter else byUnit
}

/** The platform rounds to whole points, which can make a dot or a dash flat. */
private fun withExtent(start: Float, end: Float): Pair<Float, Float> =
    if (end > start) start to end else start - 0.5f to start + 0.5f

/**
 * Ends lines in `\n` only, and restores hyphens: PDFium stores one at the end of a line
 * as U+0002, or U+FFFE in older versions, and leaves out the line end after it.
 */
private fun readable(stored: String, boxes: FloatArray): PageText {
    val text = StringBuilder(stored.length)
    val edges = FloatArray(boxes.size + 4 * stored.count { it in LINE_END_HYPHENS })
    fun append(char: Char, storedAt: Int? = null) {
        if (storedAt != null) {
            boxes.copyInto(edges, text.length * 4, storedAt * 4, storedAt * 4 + 4)
        }
        text.append(char)
    }
    for ((offset, char) in stored.withIndex()) {
        when {
            char == '\u0000' -> Unit
            char == '\r' -> if (stored.getOrNull(offset + 1) != '\n') append('\n')
            char in LINE_END_HYPHENS && endsLine(offset, boxes) -> {
                append('-', storedAt = offset)
                if (stored.getOrNull(offset + 1) !in LINE_ENDS) append('\n')
            }
            else -> append(char, storedAt = offset)
        }
    }
    return PageText(text.toString(), edges.copyOf(text.length * 4))
}

private val LINE_END_HYPHENS = setOf('\u0002', '\uFFFE')
private val LINE_ENDS = setOf('\r', '\n')

/** Whether the character after [offset] is below the one before it, as far as known. */
private fun endsLine(offset: Int, boxes: FloatArray): Boolean {
    val before = (offset - 1) * 4
    val after = (offset + 1) * 4
    if (before < 0 || after >= boxes.size) return true
    val middleAfter = (boxes[after + 1] + boxes[after + 3]) / 2
    return middleAfter == 0f || middleAfter > boxes[before + 3]
}
