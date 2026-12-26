package io.endigo.plugins.pdfviewflutter

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Rect
import android.net.Uri
import android.os.Looper
import android.util.Size
import androidx.pdf.PdfDocument
import androidx.pdf.PdfLoader
import androidx.pdf.PdfPasswordException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class PdfDocumentsTest {
    private val context = RuntimeEnvironment.getApplication()
    private var closed = 0
    private var released = 0
    private val tiles = mutableListOf<Rect>()
    private var pageSize: Size? = null
    private var pages = listOf(
        PdfDocument.PageInfo(1, 400, 600, emptyList()),
        PdfDocument.PageInfo(0, 600, 400, emptyList()),
    )
    private val text = FakePdfText.of("On and on")
    private var draw: (Rect) -> Bitmap = { tile ->
        Bitmap.createBitmap(tile.width(), tile.height(), Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.RED)
        }
    }
    private val pdf = mock(PdfDocument::class.java) { call ->
        when (call.method.name) {
            "getPageCount" -> pages.size
            "getPageInfos" -> pages
            "getPageBitmapSource" -> object : PdfDocument.BitmapSource {
                override val pageNumber = call.getArgument<Int>(0)

                override suspend fun getBitmap(scaledPageSizePx: Size, tileRegion: Rect?): Bitmap {
                    pageSize = scaledPageSizePx
                    tiles.add(requireNotNull(tileRegion))
                    return draw(tileRegion)
                }

                override fun close() {
                    released++
                }
            }
            "getPageContent" -> text.content()
            "searchDocument" -> text.search(call.getArgument(0), call.getArgument(1))
            "close" -> {
                closed++
                null
            }
            else -> error(call.method.name)
        }
    }
    private var load: suspend (Uri, String?) -> PdfDocument = { _, _ -> pdf }
    private val documents = PdfDocuments(context) {
        object : PdfLoader by mock(PdfLoader::class.java) {
            override suspend fun openDocument(uri: Uri, password: String?): PdfDocument =
                load(uri, password)
        }
    }

    private val file = mapOf("filePath" to "content://provider/sample")
    private val region = mapOf(
        "pageIndex" to 1, "scale" to 1.5, "width" to 2, "height" to 2,
        "x" to 0, "y" to 0, "colorMode" to "light", "renderId" to 0,
    )

    @After
    fun detach() {
        documents.detach()
    }

    @Test
    fun opensWithoutAViewAndOrdersDisplaySizesByPage() {
        assertEquals(true, call("isSupported").value)
        load = { uri, password ->
            assertEquals("content://provider/sample", uri.toString())
            assertEquals("test", password)
            pdf
        }
        val result = call("open", file + ("password" to "test")).value as Map<*, *>
        assertArrayEquals(
            doubleArrayOf(400.0, 600.0, 600.0, 400.0), result["pageSizes"] as DoubleArray, 0.0,
        )
        val id = mapOf("id" to result["id"])
        call("close", id)
        call("close", id)
        assertEquals(1, closed)
        assertEquals("invalidArgument", call("render", region + id).code)
    }

    @Test
    fun reportsSourcePasswordAndRendererFailures() {
        for ((exception, code) in listOf(
            FileNotFoundException() to "notFound",
            SecurityException() to "notFound",
            IOException() to "invalid",
            IllegalStateException("Unknown loading status: UNKNOWN") to "invalid",
            IllegalStateException() to "internal",
            PdfPasswordException("locked") to "passwordMissing",
        )) {
            load = { _, _ -> throw exception }
            assertEquals(code, call("open", file).code)
        }
        assertEquals("passwordIncorrect", call("open", file + ("password" to "bad")).code)
        assertEquals("invalidArgument", call("open").code)
        assertEquals("invalidArgument", call("open", file + ("pdfData" to byteArrayOf())).code)
    }

    @Test
    @Config(sdk = [34])
    fun olderRendererNeverReceivesAPassword() {
        load = { _, password ->
            assertNull(password)
            throw PdfPasswordException("locked")
        }
        assertEquals("unsupported", call("open", file + ("password" to "test")).code)
        assertEquals("passwordMissing", call("open", file).code)
    }

    @Test
    fun deletesByteCopiesOnFailedOpenAndDetach() {
        val bytes = byteArrayOf(1, 2, 3)
        val args = mapOf("pdfData" to bytes)
        lateinit var copy: File
        load = { uri, _ ->
            copy = File(requireNotNull(uri.path))
            assertArrayEquals(bytes, copy.readBytes())
            pdf
        }
        val valid = pages
        pages = emptyList()
        assertEquals("invalid", call("open", args).code)
        assertFalse(copy.exists())
        assertEquals(1, closed)
        pages = valid
        call("open", args)
        assertTrue(copy.exists())
        documents.detach()
        assertFalse(copy.exists())
        assertEquals(2, closed)
    }

    @Test
    fun anEmptyPasswordIsMissing() {
        load = { _, password ->
            assertNull(password)
            throw PdfPasswordException("locked")
        }
        assertEquals("passwordMissing", call("open", file + ("password" to "")).code)
    }

    @Test
    fun rejectsEmptyDataBeforeCreatingATemporaryFile() {
        load = { _, _ -> error("Unexpected open") }
        assertEquals("invalid", call("open", mapOf("pdfData" to byteArrayOf())).code)
    }

    @Test
    fun retainsTheCopyUntilALateOpenFinishesAfterDetach() {
        val loading = CompletableDeferred<PdfDocument>()
        var copy: File? = null
        load = { uri, _ ->
            copy = File(requireNotNull(uri.path))
            loading.await()
        }
        start("open", mapOf("pdfData" to byteArrayOf(1)))
        await { copy != null }
        documents.detach()
        assertTrue(copy!!.exists())
        loading.complete(pdf)
        await { closed == 1 }
        assertFalse(copy!!.exists())
    }

    @Test
    fun closesALateDocumentAfterDetach() {
        val loading = CompletableDeferred<PdfDocument>()
        load = { _, _ -> loading.await() }
        start("open", file)
        documents.detach()
        loading.complete(pdf)
        await { closed == 1 }
    }

    @Test
    fun clipsNegativeOriginsAndReturnsPremultipliedRgba() {
        draw = {
            Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888).apply {
                eraseColor(Color.argb(128, 255, 0, 64))
            }
        }
        val args = open() + mapOf("x" to -1, "y" to -1)
        val bytes = call("render", args).value as ByteArray
        assertEquals(Size(900, 600), pageSize)
        assertEquals(listOf(Rect(0, 0, 1, 1)), tiles)
        assertArrayEquals(ByteArray(12) { -1 } + byteArrayOf(-128, 0, 32, -128), bytes)
        assertEquals(1, released)
    }

    @Test
    fun transformsThePageAndPaperTogether() {
        draw = {
            Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.BLACK) }
        }
        val args = open() + mapOf("x" to 899, "y" to 599, "height" to 1)
        val black = byteArrayOf(0, 0, 0, -1)
        val sepia = byteArrayOf(-12, -20, -40, -1)
        assertArrayEquals(
            ByteArray(4) { -1 } + black,
            call("render", args + ("colorMode" to "dark")).value as ByteArray,
        )
        assertArrayEquals(
            black + sepia,
            call("render", args + ("colorMode" to "sepia")).value as ByteArray,
        )
        val outside = args + mapOf("x" to Int.MAX_VALUE, "colorMode" to "sepia")
        assertArrayEquals(sepia + sepia, call("render", outside).value as ByteArray)
        assertEquals(2, tiles.size)
    }

    @Test
    fun stitchesLargeRegionsWithoutLargeBinderReplies() {
        draw = { tile ->
            Bitmap.createBitmap(tile.width(), tile.height(), Bitmap.Config.ARGB_8888).apply {
                eraseColor(Color.rgb(tile.left / 10, tile.top / 10, 90))
            }
        }
        val args = open() + mapOf("x" to 10, "y" to 20, "width" to 550, "height" to 530)
        val bytes = call("render", args).value as ByteArray
        assertEquals(550 * 530 * 4, bytes.size)
        assertEquals(9, tiles.size)
        for (tile in tiles) {
            assertTrue(tile.width() * tile.height() <= 256 * 256)
            for (y in listOf(tile.top, tile.bottom - 1)) {
                for (x in listOf(tile.left, tile.right - 1)) {
                    val i = ((y - 20) * 550 + x - 10) * 4
                    assertEquals(tile.left / 10, bytes[i].toInt())
                    assertEquals(tile.top / 10, bytes[i + 1].toInt())
                    assertEquals(90, bytes[i + 2].toInt())
                    assertEquals(-1, bytes[i + 3].toInt())
                }
            }
        }
        assertEquals(Rect(522, 532, 560, 550), tiles.last())
    }

    @Test
    fun rejectsInvalidRegionsBeforeAllocatingOrDrawing() {
        val args = open()
        for (bad in listOf(
            "pageIndex" to -1, "pageIndex" to 2, "width" to 0, "height" to -1,
            "width" to Int.MAX_VALUE, "x" to Long.MAX_VALUE,
            "scale" to Double.NaN, "scale" to 0.0, "scale" to Double.MAX_VALUE,
            "colorMode" to "system",
        )) {
            assertEquals("invalidArgument", call("render", args + bad).code)
        }
        assertTrue(tiles.isEmpty())
    }

    @Test
    fun cancelsQueuedAndRunningRendersAndIgnoresLateCancel() {
        val args = open()
        val queued = args + ("renderId" to 1)
        val running = whileDrawing(args) {
            val waiting = start("render", queued)
            call("cancel", queued)
            assertNull(waiting.awaitSuccess())
            call("cancel", args)
        }
        assertNull(running.awaitSuccess())
        assertEquals(1, tiles.size)
        assertEquals(1, released)
        val completed = call("render", args + ("renderId" to 2))
        call("cancel", args + ("renderId" to 2))
        assertEquals(16, (completed.value as ByteArray).size)
    }

    @Test
    fun closeWaitsForTheLastTileAndReleasesTheSourceFirst() {
        val args = open()
        lateinit var closing: Reply
        val running = whileDrawing(args) {
            closing = start("close", args)
            assertFalse(closing.done)
            assertEquals(0, closed)
        }
        assertNull(running.awaitSuccess())
        assertNull(closing.awaitSuccess())
        assertEquals(1, released)
        assertEquals(1, closed)
        call("cancel", args)
    }

    @Test
    fun releasesThePageOnRenderFailureAndCanRenderAgain() {
        val args = open()
        val original = draw
        draw = { throw IOException("render failed") }
        assertEquals("internal", call("render", args).code)
        assertEquals(1, released)
        draw = original
        assertEquals(16, (call("render", args).value as ByteArray).size)
    }

    @Test
    fun detachDrainsActiveRendersBeforeClosingDocuments() {
        val args = open()
        whileDrawing(args) {
            documents.detach()
            assertEquals(0, closed)
        }
        await { closed == 1 }
        assertEquals(1, released)
    }

    @Test
    fun readsTheTextOfAPageAwayFromTheMainThread() {
        var onMainThread = false
        text.beforeSearch = { onMainThread = onMainThread || Looper.getMainLooper().isCurrentThread }
        val read = call("pageText", open()).awaitMap()
        assertEquals("On and on", read["text"])
        val boxes = read["boxes"] as FloatArray
        assertEquals(36, boxes.size)
        assertArrayEquals(floatArrayOf(5f, 0f, 10f, 10f), boxes.copyOfRange(4, 8), 0f)
        assertFalse(onMainThread)
    }

    @Test
    fun saysWhetherTextCanBeRead() {
        assertEquals(true, call("open", file).awaitMap()["hasText"])
    }

    @Test
    @Config(sdk = [34])
    fun olderRenderersHaveNoText() {
        assertFalse(call("open", file).awaitMap().containsKey("hasText"))
        assertEquals("unsupported", call("pageText", open()).code)
    }

    @Test
    fun rejectsTextOfUnknownPagesAndClosedDocuments() {
        val args = open()
        for (page in listOf(-1, 2, null)) {
            assertEquals("invalidArgument", call("pageText", args + ("pageIndex" to page)).code)
        }
        call("close", args)
        assertEquals("invalidArgument", call("pageText", args).code)
    }

    @Test
    fun rendersWhileTextIsRead() {
        val args = open()
        val reading = whileSearching(args) {
            assertEquals(16, (call("render", args).value as ByteArray).size)
        }
        assertEquals("On and on", reading.awaitMap()["text"])
    }

    @Test
    fun closeEndsReadingAndWaitsForTheRunningSearch() {
        val args = open()
        lateinit var closing: Reply
        lateinit var queued: Reply
        val reading = whileSearching(args) {
            queued = start("pageText", args)
            closing = start("close", args)
            assertFalse(closing.done)
            assertEquals(0, closed)
        }
        assertNull(closing.awaitSuccess())
        assertEquals(1, closed)
        await { reading.done && queued.done }
        assertEquals("invalidArgument", reading.code)
        assertEquals("invalidArgument", queued.code)
        assertEquals(1, text.searches.size)
    }

    private fun whileSearching(args: Map<String, Any>, action: () -> Unit): Reply {
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        text.beforeSearch = {
            entered.countDown()
            check(resume.await(5, TimeUnit.SECONDS))
        }
        val reading = start("pageText", args)
        try {
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            action()
        } finally {
            resume.countDown()
        }
        return reading
    }

    private fun whileDrawing(args: Map<String, Any>, action: () -> Unit): Reply {
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val original = draw
        draw = {
            entered.countDown()
            check(resume.await(5, TimeUnit.SECONDS))
            original(it)
        }
        val running = start("render", args)
        try {
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            action()
        } finally {
            resume.countDown()
        }
        return running
    }

    private fun open(): Map<String, Any> {
        val result = call("open", file).value as Map<*, *>
        return region + ("id" to result["id"] as Int)
    }

    private fun start(method: String, args: Map<String, *>): Reply =
        Reply().also { documents.onMethodCall(MethodCall(method, args), it) }

    private fun call(method: String, args: Map<String, *> = emptyMap<String, Any>()): Reply =
        start(method, args).also { reply -> await { reply.done } }

    private fun await(condition: () -> Boolean) {
        val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (!condition()) {
            check(System.nanoTime() < end) { "Timed out waiting for PDF operation" }
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(1)
        }
    }

    private inner class Reply : MethodChannel.Result {
        var done = false
        var code: String? = null
        var value: Any? = null

        fun awaitSuccess(): Any? {
            await { done }
            assertNull(code)
            return value
        }

        fun awaitMap() = awaitSuccess() as Map<*, *>

        override fun success(result: Any?) {
            check(!done)
            value = result
            done = true
        }

        override fun error(errorCode: String, message: String?, details: Any?) {
            code = errorCode
            success(null)
        }

        override fun notImplemented() = fail("Unexpected missing method")
    }
}
