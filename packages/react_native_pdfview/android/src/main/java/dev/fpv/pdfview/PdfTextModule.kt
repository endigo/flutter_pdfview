package dev.fpv.pdfview

import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.module.annotations.ReactModule

@ReactModule(name = NativePdfTextSpec.NAME)
internal class PdfTextModule(context: ReactApplicationContext) : NativePdfTextSpec(context) {
    override fun getPageText(source: String, page: Double, password: String, hasPassword: Boolean, promise: Promise) {
        ioWorkers.execute {
            try {
                val text = PdfSource(reactApplicationContext, source).use { input ->
                    input.open(if (hasPassword) password else null).use { it.text(page.toInt()) }
                }
                promise.resolve(text)
            } catch (error: PdfFailure) {
                promise.reject(error.code, error.message)
            } catch (_: Exception) {
                promise.reject("internal", "Could not extract text")
            }
        }
    }
}
