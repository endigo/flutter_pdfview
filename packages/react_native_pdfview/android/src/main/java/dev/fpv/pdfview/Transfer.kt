package dev.fpv.pdfview

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal fun sameOrigin(a: HttpUrl, b: HttpUrl) =
    a.scheme == b.scheme && a.host == b.host && a.port == b.port

internal class Transfer(
    private val folder: () -> File,
    private val maxBytes: Long,
    private val progress: (Long, Long, String) -> Unit,
    private val snapshot: (File, Boolean) -> Int,
) {
    @Volatile private var cancelled = false
    @Volatile private var call: Call? = null
    @Volatile private var cancelContent: (() -> Unit)? = null

    fun cancel() {
        cancelled = true
        val active = call
        val content = cancelContent
        if (active != null || content != null) cancellations.execute {
            active?.cancel()
            runCatching { content?.invoke() }
        }
    }

    private fun cached(cache: DiskCache?, expected: String? = null, noStore: Boolean = false): Int? {
        val (result, size) = cache?.read(expected, noStore) { file ->
            check(!cancelled)
            snapshot(file, false) to file.length()
        } ?: return null
        progress(size, size, if (expected == null) "offline" else "validated")
        return result
    }

    fun download(source: SourceSpec): Int {
        val cache = if (source.options?.optBoolean("cache") == true)
            DiskCache(File(folder(), "fpv-downloads"), source.encoded) else null
        val headers = source.options?.optJSONObject("headers")
        var target = source.name.toHttpUrl()
        var trusted = true
        var validators = cache?.validators
        var redirects = 0
        try {
            while (true) {
                val request = Request.Builder().url(target)
                val sent = validators?.takeIf { trusted && it.matches(target.toString()) }
                if (trusted) {
                    headers?.keys()?.forEach { key -> request.header(key, headers.getString(key)) }
                    if (cache != null) {
                        request.removeHeader("If-None-Match").removeHeader("If-Modified-Since")
                        sent?.etag?.let { request.header("If-None-Match", it) }
                        sent?.modified?.let { request.header("If-Modified-Since", it) }
                    }
                }
                val next = client.newCall(request.header("Accept-Encoding", "identity").build())
                call = next
                check(!cancelled)
                next.execute().use { response ->
                    when (response.code) {
                        301, 302, 303, 307, 308 -> {
                            if (++redirects > 5) throw PdfFailure("network", "Too many redirects")
                            val url = response.header("Location")?.let(target::resolve)
                                ?: throw PdfFailure("network", "Invalid redirect")
                            if (target.isHttps && !url.isHttps) throw PdfFailure("network", "Unsafe redirect")
                            trusted = trusted && sameOrigin(target, url)
                            target = url
                        }
                        304 -> {
                            if (sent == null) throw PdfFailure("network", "Unexpected validation")
                            cached(cache, sent.generation, response.cacheControl.noStore)?.let { return it }
                            validators = null
                        }
                        200 -> {
                            val body = response.body ?: throw PdfFailure("network", "Missing PDF")
                            val noStore = response.cacheControl.noStore
                            if (noStore) cache?.remove()
                            return copy(body.byteStream(), response, if (noStore) null else cache)
                        }
                        else -> throw PdfFailure("network", "HTTP ${response.code}")
                    }
                }
            }
        } catch (_: IOException) {
            return cached(cache) ?: throw PdfFailure("network", "Could not download PDF")
        } finally {
            call = null
        }
    }

    fun copyContent(cancelOpen: () -> Unit, open: () -> InputStream): Int {
        cancelContent = cancelOpen
        try {
            check(!cancelled)
            val input = open()
            cancelContent = input::close
            return copy(input)
        } finally {
            cancelContent = null
        }
    }

    private fun staging() = File(folder(), "fpv-staging").apply {
        mkdirs()
        if (swept.add(this)) removeAbandonedDownloads(this)
    }

    /** Runs once, before this process has downloads of its own that could look abandoned. */
    private fun removeAbandonedDownloads(staging: File) {
        val abandoned = System.currentTimeMillis() - 3_600_000
        staging.listFiles()?.filter { it.lastModified() < abandoned }?.forEach(File::delete)
    }

    fun copy(input: InputStream, response: Response? = null, cache: DiskCache? = null): Int = input.use {
        val total = response?.body?.contentLength() ?: -1
        if (total > maxBytes) checked(-6)
        val file = File.createTempFile("pdf-", ".tmp", staging())
        try {
            var length = 0L
            var lastUpdate = 0L
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (!cancelled) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    length += n
                    if (length > maxBytes) checked(-6)
                    output.write(buffer, 0, n)
                    val now = System.nanoTime()
                    if (response != null && now - lastUpdate > 80_000_000) {
                        progress(length, total, "downloading")
                        lastUpdate = now
                    }
                }
            }
            check(!cancelled)
            if (total >= 0 && length != total) throw IOException("Incomplete PDF")
            val result = snapshot(file, cache == null)
            if (response != null) {
                if (!cancelled) runCatching {
                    cache?.store(file, response.request.url.toString(), response.header("ETag"),
                        response.header("Last-Modified"))
                }
                progress(length, length, "downloaded")
            }
            result
        } finally {
            file.delete()
        }
    }

    private companion object {
        val swept: MutableSet<File> = ConcurrentHashMap.newKeySet()
        val cancellations = Executors.newSingleThreadExecutor()
        val client by lazy {
            OkHttpClient.Builder()
                .cookieJar(CookieJar.NO_COOKIES)
                .followRedirects(false)
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(30, TimeUnit.SECONDS)
                .build()
        }
    }
}
