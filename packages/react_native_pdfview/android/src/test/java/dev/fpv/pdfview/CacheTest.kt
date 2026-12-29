package dev.fpv.pdfview

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class CacheTest {
    @Test fun offlineReadSeesAnEntryStoredWhileTheRequestWasPending() {
        val root = Files.createTempDirectory("reader").toFile()
        try {
            val pending = DiskCache(root, "book")
            val input = File(root, "response").apply { writeText("new") }
            DiskCache(root, "book").store(input, "https://example.com", "v1", null)
            assertEquals("new", pending.read { it.readText() })
            root.listFiles()!!.single { it.extension == "properties" }.delete()
            assertNull(pending.read { it.readText() })
            assertNull(DiskCache(root, "book").read { it.readText() })
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun validatesAndBoundsPrivateEntries() {
        val root = Files.createTempDirectory("reader").toFile()
        try {
            val dir = File(root, "downloads")
            fun entry(id: String) = DiskCache(dir, "https://example.com/file|Authorization: $id")
            fun input() = File.createTempFile("pdf", ".tmp", root).apply { writeText("contents") }
            entry("alice").store(input(), "https://example.com/file?token=alice", "version", "date")
            assertEquals("version", entry("alice").validators?.etag)
            assertEquals("date", entry("alice").validators?.modified)
            assertEquals("contents", entry("alice").read { it.readText() })
            assertNull(entry("bob").read { it.readText() })
            assertTrue(dir.listFiles()!!.all { "alice" !in it.name && "alice" !in it.readText() })
            entry("alice").remove()
            assertNull(entry("alice").validators?.etag)
            repeat(22) { entry(it.toString()).store(input(), "https://example.com/file?token=alice", null, null) }
            dir.listFiles()!!.forEach { it.setLastModified(System.currentTimeMillis() + 60_000) }
            entry("latest").store(input(), "https://example.com/file?token=alice", "new", null)
            assertEquals("contents", entry("latest").read { it.readText() })
            assertEquals(16, dir.listFiles()!!.count { it.extension == "pdf" })
        } finally {
            root.deleteRecursively()
        }
    }
}
