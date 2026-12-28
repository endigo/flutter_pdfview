package dev.fpv.pdfview

import java.io.File
import java.security.MessageDigest
import java.util.Properties
import java.util.UUID

private fun digest(value: String) = MessageDigest.getInstance("SHA-256").digest(value.encodeToByteArray())
    .joinToString("") { "%02x".format(it) }

internal class DiskCache(private val folder: File, identity: String) {
    private val key = digest(identity)
    private val index = File(folder, "$key.properties")
    private val data = File(folder, "$key.pdf")
    private val removalsAtStart = synchronized(lock) { removals[key] }

    data class Validators(val generation: String, val resource: String, val etag: String?, val modified: String?) {
        fun matches(url: String) = resource == digest(url)
    }

    val validators = synchronized(lock) {
        metadata()?.let { info ->
            val etag = info.getProperty("etag")
            val modified = info.getProperty("modified")
            val generation = info.getProperty("generation") ?: return@let null
            val resource = info.getProperty("resource") ?: return@let null
            if (etag == null && modified == null) null else Validators(generation, resource, etag, modified)
        }
    }

    private fun metadata(): Properties? {
        if (!data.isFile || !index.isFile) return null
        val info = Properties()
        runCatching { index.inputStream().use(info::load) }.getOrNull() ?: return null
        return info.takeIf { it.getProperty("length")?.toLongOrNull() == data.length() }
    }

    fun <T> read(expected: String? = null, noStore: Boolean = false, open: (File) -> T): T? = synchronized(lock) {
        val current = metadata() ?: return null
        if (expected != null && current.getProperty("generation") != expected) return null
        try {
            if (!noStore) data.setLastModified(System.currentTimeMillis())
            open(data)
        } finally {
            if (noStore) remove()
        }
    }

    fun remove() = synchronized(lock) {
        removals[key] = (removals[key] ?: 0) + 1
        data.delete()
        index.delete()
    }

    fun store(file: File, url: String, etag: String?, modified: String?): Unit = synchronized(lock) {
        if (removals[key] != removalsAtStart) return
        if (file.length() > MAX_BYTES) {
            remove()
            return
        }
        folder.mkdirs()
        val info = Properties().apply {
            put("resource", digest(url))
            put("generation", UUID.randomUUID().toString())
            put("length", file.length().toString())
            if (etag != null) put("etag", etag)
            if (modified != null) put("modified", modified)
        }
        val temp = File.createTempFile("index", ".tmp", folder)
        try {
            temp.outputStream().use { info.store(it, null) }
            if (!index.exists() || index.delete()) {
                if (file.renameTo(data) && !temp.renameTo(index)) data.delete()
            }
        } finally {
            temp.delete()
        }
        data.setLastModified(System.currentTimeMillis())
        var total = data.length()
        folder.listFiles { f -> f.extension == "pdf" && f != data }?.sortedByDescending { it.lastModified() }
            ?.forEachIndexed { i, item ->
                total += item.length()
                if (i >= 15 || total > MAX_BYTES) {
                    File(folder, item.nameWithoutExtension + ".properties").delete()
                    item.delete()
                }
            }
    }

    companion object {
        private val lock = Any()
        private val removals = mutableMapOf<String, Int>()
        private const val MAX_BYTES = 128L * 1024 * 1024
    }
}
