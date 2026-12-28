package dev.fpv.pdfview

import android.graphics.Bitmap
import android.util.JsonReader
import java.io.Closeable
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

internal object Engine {
    init {
        System.loadLibrary("pdfview_jni")
    }

    external fun snapshot(path: ByteArray, cache: ByteArray, temporary: Boolean): Int
    external fun open(snapshot: Int, password: ByteArray?): Int
    external fun close(handle: Int)
    external fun count(doc: Int): Int
    external fun sizes(doc: Int, sizes: FloatArray): Int
    external fun render(doc: Int, page: Int, scale: Float, x: Int, y: Int, order: Int, bitmap: Bitmap): Int
    external fun query(doc: Int, page: Int, kind: Int, status: IntArray): ByteArray?
}

internal class PdfFailure(val code: String, message: String) : Exception(message)

internal fun checked(value: Int): Int {
    if (value >= 0) return value
    throw when (value) {
        -1 -> PdfFailure("invalid", "Invalid PDF")
        -2 -> PdfFailure("passwordMissing", "A password is required")
        -3 -> PdfFailure("passwordIncorrect", "Incorrect password")
        -4 -> PdfFailure("unsupportedEncryption", "Unsupported encryption")
        -5 -> PdfFailure("argument", "Invalid page or argument")
        -6 -> PdfFailure("tooLarge", "PDF exceeds the engine size limit")
        -7 -> PdfFailure("file", "Cannot read the file snapshot")
        else -> PdfFailure("internal", "PDF engine failure")
    }
}

internal val ioWorkers = Executors.newFixedThreadPool(2)

internal class Document(val handle: Int, val pages: List<PageSize>) : Closeable {
    private val references = AtomicInteger(1)

    fun retain(): Document {
        references.incrementAndGet()
        return this
    }

    override fun close() {
        if (references.decrementAndGet() == 0) ioWorkers.execute { Engine.close(handle) }
    }

    fun query(kind: String, page: Int): String {
        val operation = when (kind) {
            "text" -> 0
            "links" -> 1
            "outline" -> 2
            else -> throw PdfFailure("argument", "Unknown document query")
        }
        val status = intArrayOf(-100)
        val bytes = Engine.query(handle, page, operation, status)
        if (bytes == null) checked(status[0])
        return checkNotNull(bytes).decodeToString()
    }

    fun text(page: Int): String {
        JsonReader(query("text", page).reader()).use { reader ->
            reader.beginObject()
            while (reader.hasNext()) {
                if (reader.nextName() == "text") return reader.nextString()
                reader.skipValue()
            }
        }
        throw PdfFailure("internal", "Missing text result")
    }

    companion object {
        fun open(snapshot: Int, password: String?): Document {
            val handle = checked(Engine.open(snapshot, password?.encodeToByteArray()))
            try {
                val count = checked(Engine.count(handle))
                val sizes = FloatArray(count * 2)
                check(checked(Engine.sizes(handle, sizes)) == sizes.size)
                return Document(handle, List(count) {
                    PageSize(sizes[2 * it].toDouble(), sizes[2 * it + 1].toDouble())
                })
            } catch (error: Throwable) {
                Engine.close(handle)
                throw error
            }
        }
    }
}
