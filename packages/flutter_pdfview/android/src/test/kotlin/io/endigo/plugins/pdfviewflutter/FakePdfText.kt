package io.endigo.plugins.pdfviewflutter

import android.graphics.RectF
import android.util.SparseArray
import androidx.pdf.PdfDocument
import androidx.pdf.content.PageMatchBounds
import androidx.pdf.content.PdfPageTextContent

/**
 * The text of a page as the platform has it: [characters] in the order of their index,
 * each with its box, or null for what draws nothing.
 */
internal class FakePdfText(
    private val characters: List<Pair<String, RectF?>>,
    private val ignoresCase: Boolean = true,
) {
    val searches = mutableListOf<String>()
    var beforeSearch: () -> Unit = {}

    fun content() = PdfDocument.PdfPageContent(
        listOf(PdfPageTextContent(emptyList(), characters.joinToString("") { it.first })),
        emptyList(),
    )

    fun search(query: String, pages: IntRange): SparseArray<List<PageMatchBounds>> {
        searches += query
        beforeSearch()
        val matches = characters.withIndex()
            .filter { (_, character) -> character.first.equals(query, ignoresCase) }
            .map { (index, character) ->
                PageMatchBounds(listOf(requireNotNull(character.second)), index)
            }
        return SparseArray<List<PageMatchBounds>>().apply { put(pages.first, matches) }
    }

    companion object {
        /** Every character 5 wide and 10 high, 20 from one line to the next. */
        fun of(text: String, ignoresCase: Boolean = true): FakePdfText {
            var line = 0
            var column = 0
            return FakePdfText(
                text.map { char ->
                    val box = RectF(
                        column * 5f, line * 20f, column * 5f + 5, line * 20f + 10,
                    ).takeUnless { char.isWhitespace() }
                    column++
                    if (char == '\n') {
                        line++
                        column = 0
                    }
                    char.toString() to box
                },
                ignoresCase,
            )
        }
    }
}
