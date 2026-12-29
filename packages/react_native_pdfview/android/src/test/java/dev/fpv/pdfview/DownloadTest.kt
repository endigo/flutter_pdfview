package dev.fpv.pdfview

import java.io.InputStream
import java.net.CookieHandler
import java.net.CookieManager
import java.net.HttpCookie
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class DownloadTest {
    private val root = Files.createTempDirectory("download").toFile()
    private val statuses = CopyOnWriteArrayList<String>()
    private val origin = MockWebServer().apply { start() }
    private val other = MockWebServer().apply { start() }
    private val url = origin.url("/book")

    private fun document() = MockResponse().setBody("pdf").setHeader("ETag", "\"edition\"")
        .setHeader("Last-Modified", "Wed, 21 Oct 2015 07:28:00 GMT")
    private fun redirect(to: Any) = MockResponse().setResponseCode(302).setHeader("Location", to)
    private fun source(token: String = "A") = SourceSpec(
        """{"kind":"http","uri":"$url","headers":{"Authorization":"$token","X-Test":"yes"},"cache":true}"""
    )
    private fun transfer() = Transfer({ root }, 1024, { _, _, status -> statuses.add(status) }) { file, _ ->
        assertEquals("pdf", file.readText())
        1
    }

    @After fun tearDown() {
        origin.shutdown()
        other.shutdown()
        root.deleteRecursively()
    }

    @Test fun removesDownloadsThatAKilledAppLeftBehind() {
        val staging = root.resolve("fpv-staging").apply { mkdirs() }
        val abandoned = staging.resolve("abandoned").apply { writeText("pdf") }
        val recent = staging.resolve("recent").apply { writeText("pdf") }
        assertTrue(abandoned.setLastModified(System.currentTimeMillis() - 7_200_000))
        origin.enqueue(document())
        assertEquals(1, transfer().download(source()))
        assertEquals(listOf(recent), staging.listFiles()!!.toList())
        assertTrue(recent.setLastModified(System.currentTimeMillis() - 7_200_000))
        origin.enqueue(document())
        transfer().download(source())
        assertTrue("Removed a download that may still be running", recent.exists())
    }

    @Test fun aPendingDownloadCannotRestoreARevokedCopy() {
        val waiting = CountDownLatch(1)
        val release = CountDownLatch(1)
        origin.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (origin.requestCount > 1) return document().setHeader("Cache-Control", "no-store")
                waiting.countDown()
                check(release.await(5, TimeUnit.SECONDS))
                return document()
            }
        }
        val earlier = ioWorkers.submit<Int> { transfer().download(source()) }
        try {
            assertTrue(waiting.await(5, TimeUnit.SECONDS))
            transfer().download(source())
        } finally {
            release.countDown()
        }
        assertEquals(1, earlier.get(5, TimeUnit.SECONDS))
        assertFalse(root.walk().any { it.extension == "pdf" })
    }

    @Test fun aDelayed304CannotValidateAReplacementEvenWithTheSameTag() {
        val waiting = CountDownLatch(1)
        val release = CountDownLatch(1)
        origin.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = when (origin.requestCount) {
                1 -> document().setBody("1")
                2 -> {
                    waiting.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    MockResponse().setResponseCode(304)
                }
                3 -> document().setBody("2")
                else -> document().setBody("3")
            }
        }
        fun read() = Transfer({ root }, 1024, { _, _, status -> statuses.add(status) }) { file, _ ->
            file.readText().toInt()
        }.download(source())
        assertEquals(1, read())
        val first = ioWorkers.submit<Int> { read() }
        try {
            assertTrue(waiting.await(5, TimeUnit.SECONDS))
            assertEquals(2, read())
        } finally {
            release.countDown()
        }
        assertEquals(3, first.get(5, TimeUnit.SECONDS))
        assertFalse("validated" in statuses)
        origin.takeRequest()
        repeat(2) { assertEquals("\"edition\"", origin.takeRequest().getHeader("If-None-Match")) }
        val retry = origin.takeRequest(2, TimeUnit.SECONDS)!!
        assertNull(retry.getHeader("If-None-Match"))
        assertNull(retry.getHeader("If-Modified-Since"))
    }

    @Test fun redirectsCannotValidateOrRecoverCredentials() {
        origin.enqueue(document())
        transfer().download(source())
        origin.takeRequest()
        origin.enqueue(redirect(other.url("/return")))
        other.enqueue(redirect(url))
        origin.enqueue(MockResponse().setResponseCode(304))
        assertEquals("network", assertThrows(PdfFailure::class.java) { transfer().download(source()) }.code)
        assertEquals("\"edition\"", origin.takeRequest().getHeader("If-None-Match"))
        assertFalse("validated" in statuses)
        for (request in listOf(other.takeRequest(), origin.takeRequest())) {
            for (name in listOf("If-None-Match", "If-Modified-Since", "Authorization", "X-Test")) {
                assertNull(name, request.getHeader(name))
            }
        }
        origin.enqueue(redirect(other.url("/304")))
        other.enqueue(MockResponse().setResponseCode(304))
        assertThrows(PdfFailure::class.java) { transfer().download(source()) }
    }

    @Test fun aRedirectedEditionCannotValidateTheOriginalUrl() {
        for (target in listOf(origin, other)) {
            val spec = source(target.port.toString())
            origin.enqueue(redirect(target.url("/book?edition=2")))
            target.enqueue(document())
            transfer().download(spec)
            origin.takeRequest()
            target.takeRequest()
            origin.enqueue(MockResponse().setResponseCode(304))
            assertThrows(PdfFailure::class.java) { transfer().download(spec) }
            val request = origin.takeRequest()
            assertNull(request.getHeader("If-None-Match"))
            assertNull(request.getHeader("If-Modified-Since"))
        }
        assertFalse("validated" in statuses)
    }

    @Test fun sameOriginKeepsHeadersAndUsersHaveSeparateEntries() {
        origin.enqueue(redirect("/final"))
        origin.enqueue(document())
        transfer().download(source())
        repeat(2) { origin.takeRequest() }
        origin.enqueue(redirect("/final"))
        origin.enqueue(MockResponse().setResponseCode(304))
        transfer().download(source())
        assertEquals("validated", statuses.last())
        assertNull(origin.takeRequest().getHeader("If-None-Match"))
        val final = origin.takeRequest()
        assertEquals("A", final.getHeader("Authorization"))
        assertNotNull(final.getHeader("If-Modified-Since"))
        origin.enqueue(document())
        transfer().download(source("B"))
        assertNull(origin.takeRequest().getHeader("If-None-Match"))
        assertEquals("downloaded", statuses.last())
        assertTrue(sameOrigin("https://Example.org:443".toHttpUrl(), "https://example.org/doc".toHttpUrl()))
        assertTrue(sameOrigin("http://Example.org:80".toHttpUrl(), "http://example.org".toHttpUrl()))
        assertFalse(sameOrigin("http://example.org:443".toHttpUrl(), "https://example.org".toHttpUrl()))
    }

    @Test fun noStoreOn304OpensTheSnapshotThenForgetsTheEntry() {
        origin.enqueue(document())
        transfer().download(source())
        origin.enqueue(MockResponse().setResponseCode(304)
            .addHeader("Cache-Control", "private").addHeader("Cache-Control", "No-Store"))
        assertEquals(1, transfer().download(source()))
        assertEquals("validated", statuses.last())
        assertFalse(root.walk().any { it.isFile })
        origin.shutdown()
        assertThrows(PdfFailure::class.java) { transfer().download(source()) }
    }

    @Test fun noStoreOnAnyLineRemovesAnOlderEntry() {
        origin.enqueue(document())
        transfer().download(source())
        assertTrue(root.walk().any { it.extension == "pdf" })
        origin.enqueue(document().addHeader("Cache-Control", "no-store").addHeader("Cache-Control", "private"))
        transfer().download(source())
        assertFalse(root.walk().any { it.extension == "pdf" })
    }

    @Test fun noAmbientCookiesOnEitherOrigin() {
        val previous = CookieHandler.getDefault()
        try {
            val manager = CookieManager()
            manager.cookieStore.add(url.toUri(), HttpCookie("session", "ambient").apply {
                version = 0
                domain = url.host
                path = "/"
            })
            CookieHandler.setDefault(manager)
            assertTrue(manager.get(url.toUri(), emptyMap())["Cookie"]!!.isNotEmpty())
            origin.enqueue(redirect(other.url("/book")))
            other.enqueue(document())
            transfer().download(source())
            assertNull(origin.takeRequest().getHeader("Cookie"))
            assertNull(other.takeRequest().getHeader("Cookie"))
        } finally {
            CookieHandler.setDefault(previous)
        }
    }

    @Test fun onlyTransportFailuresMayUseOfflineCopies() {
        origin.enqueue(document())
        transfer().download(source())
        origin.enqueue(MockResponse().setResponseCode(403))
        assertThrows(PdfFailure::class.java) { transfer().download(source()) }
        origin.shutdown()
        transfer().download(source())
        assertEquals("offline", statuses.last())
    }

    @Test fun aBlockedTransferDoesNotOccupyTheLocalWorkers() {
        origin.enqueue(MockResponse().setSocketPolicy(SocketPolicy.NO_RESPONSE))
        val transfer = transfer()
        val finished = CountDownLatch(1)
        val local = CountDownLatch(2)
        val slow = source()
        executeSource(lazyOf(Result.success(slow))) {
            runCatching { transfer.download(slow) }
            finished.countDown()
        }
        assertNotNull(origin.takeRequest(5, TimeUnit.SECONDS))
        val release = CountDownLatch(1)
        try {
            repeat(2) {
                ioWorkers.execute {
                    local.countDown()
                    release.await(5, TimeUnit.SECONDS)
                }
            }
            assertTrue(local.await(2, TimeUnit.SECONDS))
            transfer.cancel()
            assertTrue(finished.await(2, TimeUnit.SECONDS))
        } finally {
            release.countDown()
        }
    }

    @Test fun blockedContentProvidersLeaveBothLocalWorkersFree() {
        val entered = CountDownLatch(2)
        val release = CountDownLatch(1)
        val local = CountDownLatch(2)
        try {
            repeat(2) {
                val spec = SourceSpec("""{"kind":"raw","uri":"content://cloud/$it"}""")
                executeSource(lazyOf(Result.success(spec))) {
                    entered.countDown()
                    release.await(10, TimeUnit.SECONDS)
                }
            }
            assertTrue(entered.await(3, TimeUnit.SECONDS))
            repeat(2) {
                ioWorkers.execute {
                    local.countDown()
                    release.await(10, TimeUnit.SECONDS)
                }
            }
            assertTrue(local.await(2, TimeUnit.SECONDS))
        } finally {
            release.countDown()
        }
    }

    @Test fun cancellationReachesAProviderStillOpeningTheFile() {
        val transfer = transfer()
        val opening = CountDownLatch(1)
        val cancelled = CountDownLatch(1)
        val spec = SourceSpec("""{"kind":"raw","uri":"content://cloud/locked"}""")
        val finished = CountDownLatch(1)
        executeSource(lazyOf(Result.success(spec))) {
            runCatching {
                transfer.copyContent(cancelled::countDown) {
                    opening.countDown()
                    cancelled.await(5, TimeUnit.SECONDS)
                    throw java.io.IOException()
                }
            }
            finished.countDown()
        }
        assertTrue(opening.await(2, TimeUnit.SECONDS))
        transfer.cancel()
        assertTrue(cancelled.await(2, TimeUnit.SECONDS))
        assertTrue(finished.await(2, TimeUnit.SECONDS))
        assertThrows(IllegalStateException::class.java) {
            transfer.copyContent({}) { throw AssertionError("Opened after cancellation") }
        }
    }

    @Test fun readySnapshotsCanReopenWhileAllDownloadsAreBusy() {
        val entered = CountDownLatch(4)
        val release = CountDownLatch(1)
        val spec = lazyOf(Result.success(source()))
        try {
            repeat(4) {
                executeSource(spec) {
                    entered.countDown()
                    release.await(10, TimeUnit.SECONDS)
                }
            }
            assertTrue(entered.await(3, TimeUnit.SECONDS))
            val open = CountDownLatch(2)
            repeat(2) {
                executeSource(spec, snapshotReady = true) {
                    open.countDown()
                    release.await(10, TimeUnit.SECONDS)
                }
            }
            assertTrue(open.await(2, TimeUnit.SECONDS))
        } finally {
            release.countDown()
        }
    }

    private class BlockedStream : InputStream() {
        val reading = CountDownLatch(1)
        val closed = CountDownLatch(1)
        val release = CountDownLatch(1)

        override fun read(): Int {
            reading.countDown()
            release.await(5, TimeUnit.SECONDS)
            return -1
        }

        override fun close() {
            closed.countDown()
            release.countDown()
        }
    }

    @Test fun cancellingHttpLeavesBodyClosureToTheReader() {
        val http = transfer()
        val body = BlockedStream()
        val response = Response.Builder().request(Request.Builder().url(url).build())
            .protocol(Protocol.HTTP_1_1).code(200).message("OK").build()
        val provider = transfer()
        val content = BlockedStream()
        val reader = ioWorkers.submit { runCatching { http.copy(body, response) } }
        val otherReader = ioWorkers.submit { runCatching { provider.copyContent({}) { content } } }
        try {
            assertTrue(body.reading.await(3, TimeUnit.SECONDS))
            assertTrue(content.reading.await(3, TimeUnit.SECONDS))
            http.cancel()
            provider.cancel()
            assertTrue(content.closed.await(2, TimeUnit.SECONDS))
            assertEquals("Body closed during read", 1L, body.closed.count)
        } finally {
            body.release.countDown()
            content.release.countDown()
            reader.get(3, TimeUnit.SECONDS)
            otherReader.get(3, TimeUnit.SECONDS)
        }
        assertEquals(0L, body.closed.count)
    }
}
