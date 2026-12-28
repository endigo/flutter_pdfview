package dev.fpv.pdfview

import android.content.Context
import android.net.Uri
import android.os.CancellationSignal
import android.os.Process
import android.util.Base64
import android.util.Base64InputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

private val downloads = Executors.newFixedThreadPool(4)
private val providers = Executors.newFixedThreadPool(2)

internal fun executeSource(source: Lazy<Result<SourceSpec>>, snapshotReady: Boolean = false, block: () -> Unit) {
    ioWorkers.execute {
        val spec = if (snapshotReady) null else source.value.getOrNull()
        when {
            spec?.network == true -> downloads.execute(block)
            spec?.protocol == "content" -> providers.execute(block)
            else -> block()
        }
    }
}

internal class PdfSource(
    private val context: Context,
    val source: String,
    progress: (Long, Long, String) -> Unit = { _, _, _ -> },
) : Closeable {
    private val spec = lazy { runCatching { SourceSpec(source) } }
    private val transfer = Transfer({ context.cacheDir }, maxBytes, progress, ::snapshot)
    private val snapshot = AtomicInteger()
    @Volatile private var closed = false

    fun execute(block: () -> Unit) = executeSource(spec, snapshot.get() != 0, block)

    @Synchronized
    fun open(password: String?): Document {
        check(!closed)
        val input = snapshot.getAndSet(0).takeIf { it != 0 } ?: readSnapshot()
        try {
            check(!closed)
            return Document.open(input, password)
        } finally {
            snapshot.set(input)
            if (closed) releaseSnapshot()
        }
    }

    override fun close() {
        closed = true
        transfer.cancel()
        releaseSnapshot()
    }

    private fun releaseSnapshot() {
        val id = snapshot.getAndSet(0)
        if (id != 0) ioWorkers.execute { Engine.close(id) }
    }

    private fun readSnapshot(): Int {
        val input = spec.value.getOrElse { throw PdfFailure("argument", "Invalid PDF source") }
        val name = input.name
        val uri = Uri.parse(name)
        try {
            return when (input.protocol) {
                null -> snapshot(File(name))
                "file" -> {
                    if (!uri.authority.isNullOrEmpty() && uri.authority != "localhost") checked(-5)
                    snapshot(File(uri.path ?: ""))
                }
                "asset" -> transfer.copy(context.assets.open(assetPath(name)))
                "content" -> readContent(uri)
                "data" -> {
                    if (!name.startsWith(DATA)) checked(-5)
                    transfer.copy(Base64InputStream(name.substring(DATA.length).byteInputStream(), Base64.DEFAULT))
                }
                "http", "https" -> transfer.download(input)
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

    private fun readContent(uri: Uri): Int {
        val signal = CancellationSignal()
        return transfer.copyContent(signal::cancel) {
            val descriptor = context.contentResolver.openAssetFileDescriptor(uri, "r", signal) ?: throw IOException()
            try {
                descriptor.createInputStream()
            } catch (error: Throwable) {
                descriptor.close()
                throw error
            }
        }
    }

    private fun snapshot(file: File, temporary: Boolean = false): Int = checked(
        Engine.snapshot(file.absolutePath.encodeToByteArray(),
            context.cacheDir.absolutePath.encodeToByteArray(), temporary)
    )

    private companion object {
        const val DATA = "data:application/pdf;base64,"
        val maxBytes = if (Process.is64Bit()) 1L shl 30 else 1L shl 29
    }
}
