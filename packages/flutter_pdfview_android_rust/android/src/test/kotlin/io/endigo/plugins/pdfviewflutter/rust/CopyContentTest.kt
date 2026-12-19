package io.endigo.plugins.pdfviewflutter.rust

import android.content.Context
import android.net.Uri
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CopyContentTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val uri = Uri.parse("content://com.example.files/report")

    private fun provide(stream: InputStream) =
        shadowOf(context.contentResolver).registerInputStream(uri, stream)

    @Test
    fun copiesEveryByte() {
        val document = ByteArray(300_000) { it.toByte() }
        provide(ByteArrayInputStream(document))
        val first = PDFViewFlutterPlugin.copyContent(context, uri)
        assertArrayEquals(document, first.readBytes())
        assertEquals(context.cacheDir, first.parentFile)
    }

    @Test
    fun leavesNothingBehindWhenReadingFails() {
        provide(object : InputStream() {
            override fun read(): Int = throw IOException("gone")
        })
        assertThrows(IOException::class.java) { PDFViewFlutterPlugin.copyContent(context, uri) }
        assertEquals(0, context.cacheDir.listFiles()!!.size)
    }

    @Test
    fun reportsAMissingDocument() {
        val missing = Uri.parse("content://com.example.files/missing")
        shadowOf(context.contentResolver).registerInputStreamSupplier(missing) {
            throw FileNotFoundException("no such document")
        }
        assertThrows(Exception::class.java) { PDFViewFlutterPlugin.copyContent(context, missing) }
    }
}
