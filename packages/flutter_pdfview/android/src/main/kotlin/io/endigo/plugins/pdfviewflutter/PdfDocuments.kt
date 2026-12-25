package io.endigo.plugins.pdfviewflutter

import android.content.Context
import android.util.Log
import androidx.pdf.PdfDocument
import androidx.pdf.PdfLoader
import androidx.pdf.PdfPasswordException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.IOException
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

internal class PdfDocuments(
    private val context: Context,
    private val loader: (Context) -> PdfLoader = ::newPdfLoader,
) : MethodChannel.MethodCallHandler {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val documents = mutableMapOf<Int, OpenDocument>()
    private var nextId = 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        scope.launch {
            try {
                val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                val reply = when (call.method) {
                    "isSupported" -> true
                    "open" -> open(args)
                    "render" -> {
                        val document = requireNotNull(documents[args.int("id")]) { "Document closed." }
                        document.render(args)
                    }
                    "pageText" -> {
                        val document = requireNotNull(documents[args.int("id")]) { "Document closed." }
                        document.pageText(args.int("pageIndex"))
                    }
                    "cancel" -> {
                        documents[args.int("id")]?.cancel(args.int("renderId"))
                        null
                    }
                    "close" -> {
                        documents.remove(args.int("id"))?.close()
                        null
                    }
                    else -> return@launch result.notImplemented()
                }
                if (scope.isActive) result.success(reply)
            } catch (e: Exception) {
                if (!scope.isActive) return@launch
                if (!isActive) {
                    if (call.method != "pageText") return@launch result.success(null)
                    return@launch result.error("invalidArgument", "Document closed.", null)
                }
                val code = when (e) {
                    is OpenFailure -> e.code
                    is IllegalArgumentException -> "invalidArgument"
                    is UnsupportedOperationException -> "unsupported"
                    else -> "internal"
                }
                result.error(code, e.message, null)
            } catch (e: OutOfMemoryError) {
                if (scope.isActive) result.error("internal", "Not enough memory for the PDF request.", null)
            }
        }
    }

    private suspend fun open(args: Map<*, *>): Map<String, Any> {
        require(listOf("filePath", "assetPath", "pdfData").count { args[it] != null } == 1)
        require(args["password"] == null || args["password"] is String)
        if ((args["pdfData"] as? ByteArray)?.isEmpty() == true) throw OpenFailure("invalid")
        val password = (args["password"] as? String)?.takeIf { it.isNotEmpty() }
        val id = nextId++
        val source = PdfSource(context, id)
        var opened: PdfDocument? = null
        try {
            val uri = requireNotNull(source.uri(args))
            // Take ownership even when detach races with the loader returning a document.
            val pdf = withContext(NonCancellable) {
                loader(context).openDocument(uri, effectivePassword(password)).also { opened = it }
            }
            coroutineContext.ensureActive()
            val count = pdf.pageCount
            if (count !in 1..Int.MAX_VALUE / 2) throw OpenFailure("invalid")
            val sizes = DoubleArray(count * 2)
            for (info in pdf.getPageInfos(0 until count)) {
                if (info.pageNum !in 0 until count) throw OpenFailure("invalid")
                sizes[2 * info.pageNum] = info.width.toDouble()
                sizes[2 * info.pageNum + 1] = info.height.toDouble()
            }
            if (sizes.any { it <= 0 }) throw OpenFailure("invalid")
            coroutineContext.ensureActive()
            documents[id] = OpenDocument(pdf, source, sizes)
            return buildMap {
                put("id", id)
                put("pageSizes", sizes)
                if (supportsTextAndPasswords()) put("hasText", true)
            }
        } catch (e: PdfPasswordException) {
            val code = when {
                password == null -> "passwordMissing"
                !supportsTextAndPasswords() -> "unsupported"
                else -> "passwordIncorrect"
            }
            throw OpenFailure(code, e)
        } catch (e: SecurityException) {
            throw OpenFailure("notFound", e)
        } catch (e: IOException) {
            val unreadable = e is FileNotFoundException || e.message == "Failed to open PDF file"
            throw OpenFailure(if (unreadable) "notFound" else "invalid", e)
        } catch (e: IllegalStateException) {
            // beta01 maps PdfRenderer's IOException for malformed data to UNKNOWN.
            if (e.message == "Unknown loading status: UNKNOWN") throw OpenFailure("invalid", e)
            throw e
        } finally {
            if (id !in documents) {
                source.use { opened?.close() }
            }
        }
    }

    fun detach() {
        for (document in documents.values) {
            // Enter non-cancellable cleanup before cancelling the engine scope.
            scope.launch(start = CoroutineStart.UNDISPATCHED) {
                try {
                    document.close()
                } catch (e: Exception) {
                    Log.w("PdfDocuments", "Failed to close PDF", e)
                }
            }
        }
        documents.clear()
        scope.cancel()
    }

    private class OpenFailure(val code: String, cause: Exception? = null) :
        Exception(cause?.message, cause)

    private class OpenDocument(
        private val pdf: PdfDocument,
        private val source: PdfSource,
        private val pageSizes: DoubleArray,
    ) {
        private val renders = mutableMapOf<Int, Job>()
        private val textReads = mutableSetOf<Job>()
        private val mutex = Mutex()
        private val textMutex = Mutex()

        suspend fun render(args: Map<*, *>): ByteArray {
            val renderId = args.int("renderId")
            require(renderId !in renders)
            val region = PdfRegion(args, pageSizes)
            renders[renderId] = coroutineContext.job
            try {
                return mutex.withLock {
                    withContext(Dispatchers.Default) { region.render(pdf) }
                }
            } finally {
                renders.remove(renderId)
            }
        }

        /** Reads one page at a time, and lets renders in between its requests. */
        suspend fun pageText(pageIndex: Int): Map<String, Any> {
            require(pageIndex in 0 until pageSizes.size / 2) { "There is no page $pageIndex." }
            if (!supportsTextAndPasswords()) {
                throw UnsupportedOperationException("This device cannot read the text of a PDF.")
            }
            val read = coroutineContext.job
            textReads += read
            try {
                val page = textMutex.withLock {
                    withContext(Dispatchers.Default) { readPageText(pdf, pageIndex) }
                }
                return mapOf("text" to page.text, "boxes" to page.boxes)
            } finally {
                textReads -= read
            }
        }

        fun cancel(renderId: Int) {
            renders[renderId]?.cancel()
        }

        suspend fun close() = withContext(NonCancellable) {
            val pending = renders.values + textReads
            pending.forEach { it.cancel() }
            pending.joinAll()
            source.use { pdf.close() }
        }
    }
}
