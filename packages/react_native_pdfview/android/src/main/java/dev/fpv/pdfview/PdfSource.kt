package dev.fpv.pdfview

import android.content.Context
import android.net.Uri
import android.os.Process
import android.util.Base64
import android.util.Base64InputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import org.json.JSONObject

internal class PdfSource(
    private val context: Context,
    val source: String,
    private val progress: (Long, Long, String) -> Unit = { _, _, _ -> },
) : Closeable {
    private val spec by lazy { runCatching { SourceSpec(source) } }
    private var snapshot = 0
    @Volatile private var closed = false
    @Volatile private var connection: HttpURLConnection? = null
    @Volatile private var stream: InputStream? = null

    @Synchronized
    fun open(password: String?): Document {
        check(!closed)
        if (snapshot == 0) snapshot = readSnapshot()
        check(!closed)
        return Document.open(snapshot, password)
    }

    override fun close() {
        closed = true
        val active = connection
        val reading = stream
        if (active != null || reading != null) cancellations.execute {
            runCatching { active?.disconnect() }
            runCatching { reading?.close() }
        }
        ioWorkers.execute {
            synchronized(this) {
                if (snapshot > 0) Engine.close(snapshot)
                snapshot = 0
            }
        }
    }

    private fun readSnapshot(): Int {
        val input = spec.getOrElse { throw PdfFailure("argument", "Invalid PDF source") }
        val name = input.name
        val uri = Uri.parse(name)
        try {
            return when (input.protocol) {
                null -> snapshot(File(name))
                "file" -> {
                    if (!uri.authority.isNullOrEmpty() && uri.authority != "localhost") checked(-5)
                    snapshot(File(uri.path ?: ""))
                }
                "asset" -> copy(context.assets.open(assetPath(name)))
                "content" -> copy(context.contentResolver.openInputStream(uri) ?: throw IOException())
                "data" -> {
                    if (!name.startsWith(DATA)) checked(-5)
                    copy(Base64InputStream(name.substring(DATA.length).byteInputStream(), Base64.DEFAULT))
                }
                "http", "https" -> download(URL(name), input.options)
                else -> checked(-5)
            }
        } catch (_: SecurityException) {
            return checked(-7)
        } catch (_: IllegalArgumentException) {
            return checked(-5)
        } catch (_: IOException) {
            return checked(if (uri.scheme == "data") -5 else -7)
        }
    }

    private fun snapshot(file: File, temporary: Boolean = false): Int = checked(
        Engine.snapshot(file.absolutePath.encodeToByteArray(),
            context.cacheDir.absolutePath.encodeToByteArray(), temporary)
    )

    private fun cached(cache: DiskCache?, status: String): Int? = cache?.read { file ->
        check(!closed)
        val result = snapshot(file)
        progress(file.length(), file.length(), status)
        result
    }

    private fun download(url: URL, options: JSONObject?): Int {
        val cache = if (options?.optBoolean("cache") == true)
            DiskCache(File(context.cacheDir, "fpv-downloads"), source) else null
        val headers = options?.optJSONObject("headers")
        var target = url
        try {
            repeat(6) {
                check(!closed)
                val request = target.openConnection() as HttpURLConnection
                connection = request
                try {
                    request.connectTimeout = 15_000
                    request.readTimeout = 30_000
                    request.useCaches = false
                    request.instanceFollowRedirects = false
                    if (target.protocol == url.protocol && target.host == url.host && target.port == url.port) {
                        headers?.keys()?.forEach { key -> request.setRequestProperty(key, headers.getString(key)) }
                    }
                    request.setRequestProperty("Accept-Encoding", "identity")
                    cache?.etag?.let { request.setRequestProperty("If-None-Match", it) }
                    cache?.modified?.let { request.setRequestProperty("If-Modified-Since", it) }
                    check(!closed)
                    when (val status = request.responseCode) {
                        301, 302, 303, 307, 308 -> {
                            val location = request.getHeaderField("Location") ?: throw PdfFailure("network", "Missing redirect")
                            val next = URL(target, location)
                            if (next.protocol != "https" && !(next.protocol == "http" && target.protocol == "http"))
                                throw PdfFailure("network", "Unsafe redirect")
                            target = next
                            return@repeat
                        }
                        304 -> return cached(cache, "validated") ?: throw PdfFailure("network", "Missing cached PDF")
                        200 -> {
                            val total = request.contentLengthLong
                            if (total > maxBytes) checked(-6)
                            val noStore = request.getHeaderField("Cache-Control")?.contains("no-store", true) == true
                            if (noStore) cache?.remove()
                            return copy(request.inputStream, total, request, if (noStore) null else cache)
                        }
                        else -> throw PdfFailure("network", "HTTP $status")
                    }
                } finally {
                    connection = null
                    request.disconnect()
                }
            }
            throw PdfFailure("network", "Too many redirects")
        } catch (_: IOException) {
            return cached(cache, "offline") ?: throw PdfFailure("network", "Could not download PDF")
        }
    }

    private fun copy(input: InputStream, total: Long = -1, request: HttpURLConnection? = null,
                     cache: DiskCache? = null): Int = input.use {
        stream = input
        val file = File.createTempFile("pdf-", ".tmp", context.cacheDir)
        try {
            var length = 0L
            var lastUpdate = 0L
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (!closed) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    length += n
                    if (length > maxBytes) checked(-6)
                    output.write(buffer, 0, n)
                    val now = System.nanoTime()
                    if (request != null && now - lastUpdate > 80_000_000) {
                        progress(length, total, "downloading")
                        lastUpdate = now
                    }
                }
            }
            check(!closed)
            if (total >= 0 && length != total) throw IOException("Incomplete PDF")
            val result = snapshot(file, cache == null)
            if (request != null) {
                if (!closed) runCatching {
                    cache?.store(file, request.getHeaderField("ETag"), request.getHeaderField("Last-Modified"))
                }
                progress(length, length, "downloaded")
            }
            result
        } finally {
            stream = null
            file.delete()
        }
    }

    private companion object {
        const val DATA = "data:application/pdf;base64,"
        val maxBytes = if (Process.is64Bit()) 1L shl 30 else 1L shl 29
        val cancellations = Executors.newSingleThreadExecutor()
    }
}
