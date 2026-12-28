package dev.fpv.pdfview

import java.io.File
import java.security.MessageDigest
import java.util.Properties

internal class DiskCache(private val folder: File, identity: String) {
    private val key = MessageDigest.getInstance("SHA-256").digest(identity.encodeToByteArray())
        .joinToString("") { "%02x".format(it) }
    private val index = File(folder, "$key.properties")
    private val data = File(folder, "$key.pdf")
    private val saved = Properties()

    init {
        synchronized(lock) {
            if (data.isFile && index.isFile) {
                runCatching { index.inputStream().use(saved::load) }.onFailure { saved.clear() }
            }
        }
    }

    val etag: String? get() = saved.getProperty("etag")
    val modified: String? get() = saved.getProperty("modified")

    fun <T> read(open: (File) -> T): T? = synchronized(lock) {
        if (!data.isFile || saved.isEmpty() || !index.isFile) return null
        data.setLastModified(System.currentTimeMillis())
        open(data)
    }

    fun remove() = synchronized(lock) {
        data.delete()
        index.delete()
    }

    fun store(file: File, etag: String?, modified: String?): Unit = synchronized(lock) {
        if (file.length() > MAX_BYTES) {
            remove()
            return
        }
        folder.mkdirs()
        val info = Properties().apply {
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
        private const val MAX_BYTES = 128L * 1024 * 1024
    }
}
