package io.endigo.plugins.pdfviewflutter

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

class PDFViewFlutterPlugin : FlutterPlugin {
    private var documents: PdfDocuments? = null
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding
            .platformViewRegistry
            .registerViewFactory(
                "plugins.endigo.io/pdfview",
                PDFViewFactory(binding.binaryMessenger)
            )
        documents = PdfDocuments(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, "plugins.endigo.io/pdf_documents").also {
            it.setMethodCallHandler(documents)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        documents?.detach()
        documents = null
    }
}
