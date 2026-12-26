package dev.fpv.pdfview

import android.content.Context
import android.net.Uri
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

internal class PdfSource(private val context: Context, val source: String) : Closeable {
    private var snapshot = 0
    @Volatile private var closed = false
    @Volatile private var connection: HttpURLConnection? = null

    @Synchronized
    fun open(password: String?): Document {
        check(!closed)
        if (snapshot == 0) snapshot = readSnapshot()
        check(!closed)
        return Document.open(snapshot, password)
    }

    override fun close() {
        closed = true
        ioWorkers.execute {
            connection?.disconnect()
            synchronized(this) {
                if (snapshot > 0) Engine.close(snapshot)
                snapshot = 0
            }
        }
    }

    private fun readSnapshot(): Int {
        val uri = Uri.parse(source)
        val remote = uri.scheme == "http" || uri.scheme == "https"
        try {
            return when (uri.scheme) {
                null -> snapshot(File(source), false)
                "file" -> {
                    if (!uri.authority.isNullOrEmpty() && uri.authority != "localhost") checked(-5)
                    snapshot(File(uri.path ?: ""), false)
                }
                "asset" -> context.assets.open(uri.path.orEmpty().removePrefix("/")).use(::copy)
                "http", "https" -> download()
                else -> checked(-5)
            }
        } catch (_: IOException) {
            if (remote) throw PdfFailure("network", "Could not download PDF")
            return checked(-7)
        }
    }

    private fun snapshot(file: File, temporary: Boolean): Int = checked(
        Engine.snapshot(file.absolutePath.encodeToByteArray(),
            context.cacheDir.absolutePath.encodeToByteArray(), temporary)
    )

    private fun download(): Int {
        val request = URL(source).openConnection() as HttpURLConnection
        connection = request
        try {
            request.connectTimeout = 15_000
            request.readTimeout = 30_000
            request.useCaches = false
            check(!closed)
            val status = request.responseCode
            if (status !in 200..299) throw PdfFailure("network", "HTTP $status")
            if (request.contentLengthLong > MAX_BYTES) checked(-6)
            return request.inputStream.use(::copy)
        } finally {
            connection = null
            request.disconnect()
        }
    }

    private fun copy(input: InputStream): Int {
        val file = File.createTempFile("pdf-", ".tmp", context.cacheDir)
        try {
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var length = 0L
                while (!closed) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    length += n
                    if (length > MAX_BYTES) checked(-6)
                    output.write(buffer, 0, n)
                }
            }
            check(!closed)
            return snapshot(file, true)
        } finally {
            file.delete()
        }
    }

    private companion object {
        const val MAX_BYTES = 1L shl 30
    }
}
