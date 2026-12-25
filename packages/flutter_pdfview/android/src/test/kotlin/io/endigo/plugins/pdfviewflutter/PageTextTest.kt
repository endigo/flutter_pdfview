package io.endigo.plugins.pdfviewflutter

import android.graphics.RectF
import androidx.pdf.PdfDocument
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class PageTextTest {
    private val nothing = RectF()

    private fun read(page: FakePdfText?, searchTime: Duration = 1.minutes): PageText {
        val pdf = mock(PdfDocument::class.java) { call ->
            when (call.method.name) {
                "getPageContent" -> page?.content()
                "searchDocument" -> page!!.search(call.getArgument(0), call.getArgument(1))
                else -> error(call.method.name)
            }
        }
        return runBlocking { readPageText(pdf, 3, searchTime) }
            .also { assertEquals(it.text.length * 4, it.boxes.size) }
    }

    private fun PageText.box(index: Int) =
        boxes.copyOfRange(index * 4, index * 4 + 4).let { RectF(it[0], it[1], it[2], it[3]) }

    @Test
    fun everyCharacterHasItsOwnBox() {
        val read = read(FakePdfText.of("So so\r\non."))
        assertEquals("So so\non.", read.text)
        assertEquals(RectF(0f, 0f, 5f, 10f), read.box(0))
        assertEquals(RectF(5f, 0f, 10f, 10f), read.box(1))
        assertEquals(nothing, read.box(2))
        assertEquals(RectF(15f, 0f, 20f, 10f), read.box(3))
        assertEquals(nothing, read.box(5))
        assertEquals(RectF(0f, 20f, 5f, 30f), read.box(6))
        assertEquals(RectF(10f, 20f, 15f, 30f), read.box(8))
    }

    @Test
    fun searchesOnceForAllVariantsOfACharacterAndTheMostFrequentFirst() {
        val page = FakePdfText.of("Bananas, BANANA")
        read(page)
        assertEquals(listOf("a", "n", "b"), page.searches.take(3).map { it.lowercase() })
        assertEquals(setOf("s", ","), page.searches.drop(3).toSet())
    }

    @Test
    fun findsVariantsThatTheSearchKeepsApart() {
        val read = read(FakePdfText.of("eE\u00e9", ignoresCase = false))
        assertEquals(listOf(0f, 5f, 10f), (0..2).map { read.box(it).left })
        assertTrue((0..2).none { read.box(it).isEmpty })
    }

    @Test
    fun surrogatePairsCountAsOneCharacterOrAsTwo() {
        val face = "\uD83D\uDE00"
        val first = RectF(0f, 0f, 5f, 10f)
        val second = RectF(5f, 0f, 10f, 10f)
        val asOne = read(FakePdfText(listOf(face to first, "a" to second)))
        assertEquals(face + "a", asOne.text)
        assertEquals(listOf(first, first, second), (0..2).map { asOne.box(it) })
        val asTwo = read(FakePdfText(listOf("\uD83D" to first, "\uDE00" to first, "a" to second)))
        assertEquals(face + "a", asTwo.text)
        assertEquals(second, asTwo.box(2))
    }

    @Test
    fun lettersOfALigatureShareItsBox() {
        val ligature = RectF(0f, 0f, 8f, 10f)
        val read = read(
            FakePdfText(listOf("f" to ligature, "i" to ligature, "t" to RectF(8f, 0f, 12f, 10f))),
        )
        assertEquals(listOf(0f, 0f, 8f), (0..2).map { read.box(it).left })
    }

    @Test
    fun restoresTheHyphenAtTheEndOfALine() {
        fun hyphenated(hyphen: String, nextTop: Float) = read(
            FakePdfText(
                listOf(
                    "i" to RectF(0f, 0f, 5f, 10f),
                    hyphen to RectF(5f, 5f, 8f, 6f),
                    "g" to RectF(0f, nextTop, 5f, nextTop + 10),
                ),
            ),
        )
        for (hyphen in listOf("\u0002", "\uFFFE")) {
            val read = hyphenated(hyphen, nextTop = 12f)
            assertEquals("i-\ng", read.text)
            assertEquals(RectF(5f, 5f, 8f, 6f), read.box(1))
            assertEquals(nothing, read.box(2))
            assertEquals(RectF(0f, 12f, 5f, 22f), read.box(3))
        }
        assertEquals("i\u0002g", hyphenated("\u0002", nextTop = 0f).text)
    }

    @Test
    fun leavesOutNullCharacters() {
        val read = read(
            FakePdfText(
                listOf(
                    "a" to RectF(0f, 0f, 5f, 10f),
                    "\u0000" to null,
                    "b" to RectF(9f, 0f, 14f, 10f),
                ),
            ),
        )
        assertEquals("ab", read.text)
        assertEquals(9f, read.box(1).left)
    }

    @Test
    fun aCharacterThatCannotBeSearchedKeepsTheOthers() {
        val read = read(FakePdfText(listOf("a" to null, "b" to RectF(5f, 0f, 10f, 10f))))
        assertEquals("ab", read.text)
        assertEquals(nothing, read.box(0))
        assertEquals(RectF(5f, 0f, 10f, 10f), read.box(1))
    }

    @Test
    fun widensWhatRoundingMadeFlat() {
        val read = read(FakePdfText(listOf("-" to RectF(5f, 6f, 8f, 6f))))
        assertEquals(RectF(5f, 5.5f, 8f, 6.5f), read.box(0))
    }

    @Test
    fun stopsSearchingWhenItTakesTooLong() {
        val page = FakePdfText.of("text")
        val read = read(page, searchTime = Duration.ZERO)
        assertEquals("text", read.text)
        assertTrue(read.boxes.all { it == 0f })
        assertTrue(page.searches.isEmpty())
    }

    @Test
    fun aPageWithoutTextIsEmpty() {
        assertEquals("", read(null).text)
        assertEquals("", read(FakePdfText.of("")).text)
    }
}
