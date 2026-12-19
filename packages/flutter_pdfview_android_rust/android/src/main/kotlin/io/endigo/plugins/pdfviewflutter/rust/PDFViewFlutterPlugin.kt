package io.endigo.plugins.pdfviewflutter.rust

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Opens `content:` URIs for the viewer, which is written in Dart and can only
 * read files.
 */
class PDFViewFlutterPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var executor: ExecutorService

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        executor = Executors.newCachedThreadPool()
        channel = MethodChannel(binding.binaryMessenger, "plugins.endigo.io/pdfview_android_rust")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "copyContent") {
            result.notImplemented()
            return
        }
        val uri = Uri.parse(call.arguments as String)
        executor.execute {
            // Providers belong to other apps and may throw anything.
            val copy = runCatching { copyContent(context, uri).path }
            main.post {
                copy.fold(result::success) { error ->
                    result.error("content_error", error.message ?: error.toString(), null)
                }
            }
        }
    }

    internal companion object {
        /** Copies what [uri] refers to into a new file that the caller deletes. */
        fun copyContent(context: Context, uri: Uri): File {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw FileNotFoundException("No content at $uri")
            return input.use {
                val file = File.createTempFile("flutter_pdfview", ".pdf", context.cacheDir)
                try {
                    file.outputStream().use { output -> input.copyTo(output) }
                } catch (error: Throwable) {
                    file.delete()
                    throw error
                }
                file
            }
        }
    }
}
