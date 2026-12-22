package io.endigo.plugins.pdfviewflutter

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.ext.SdkExtensions
import androidx.pdf.PdfLoader
import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// Concurrent requests can close a page while another request is drawing or measuring it.
internal fun newPdfLoader(context: Context): PdfLoader =
    UnbindingPdfLoader(context, Dispatchers.IO.limitedParallelism(1))

// LoadParams and the text layer have the same platform requirements.
internal fun supportsTextAndPasswords(): Boolean {
    val extension = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S)
    } else {
        0
    }
    return ViewportMath.textLayerAvailable(Build.VERSION.SDK_INT, extension)
}

// Older renderers can hang with a password. Unencrypted files still open without it.
internal fun effectivePassword(password: String?): String? =
    if (supportsTextAndPasswords()) password else null

internal class PdfSource(private val context: Context, private val id: Int) : Closeable {
    private var dataFile: File? = null
    private var closed = false

    /**
     * URI of the document to open. `pdfData` and Flutter assets are written to
     * a private file first (once per source; deleted on close).
     */
    suspend fun uri(params: Map<*, *>): Uri? {
        val filePath = params["filePath"] as? String
        if (filePath != null) {
            return getURI(filePath)
        }
        val existing = dataFile
        if (existing != null && existing.exists()) {
            return Uri.fromFile(existing)
        }
        val assetPath = params["assetPath"] as? String
        val data = params["pdfData"] as? ByteArray
        if (assetPath == null && data == null) return null
        val pendingFile = AtomicReference<File?>()
        try {
            val file = withContext(Dispatchers.IO) {
                val dir = File(context.cacheDir, "flutter_pdfview").apply { mkdirs() }
                val temp = File.createTempFile("pdfview_${id}_", ".pdf", dir)
                pendingFile.set(temp)
                if (assetPath != null) {
                    val input = try {
                        context.assets.open(assetLookupKey(assetPath))
                    } catch (e: java.io.FileNotFoundException) {
                        throw java.io.FileNotFoundException(assetNotFoundMessage(assetPath))
                    }
                    input.use {
                        FileOutputStream(temp).use { output -> it.copyTo(output) }
                    }
                } else {
                    temp.writeBytes(data!!)
                }
                temp
            }
            if (closed) {
                return null
            }
            dataFile = file
            pendingFile.set(null)
            return Uri.fromFile(file)
        } finally {
            pendingFile.getAndSet(null)?.delete()
        }
    }

    override fun close() {
        closed = true
        dataFile?.delete()
        dataFile = null
    }

    companion object {
        /** Where Flutter packs the asset [asset] inside the APK. */
        fun assetLookupKey(asset: String): String =
            io.flutter.FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)

        fun assetNotFoundMessage(asset: String): String =
            "cannot create document: Asset not found: $asset. Is it listed under flutter/assets in pubspec.yaml?"

        fun getURI(uri: String?): Uri {
            if (uri == null || uri.isEmpty()) return Uri.EMPTY
            // Absolute filesystem paths without a scheme (path_provider / temp
            // downloads) must use file:// (#266 "No content provider").
            if (uri.startsWith("/") || uri.startsWith("file:/")) {
                if (uri.startsWith("file:")) return Uri.parse(uri)
                return Uri.fromFile(File(uri))
            }
            val parsed = Uri.parse(uri)
            if (parsed.scheme.isNullOrEmpty()) return Uri.fromFile(File(uri))
            return parsed
        }
    }
}
