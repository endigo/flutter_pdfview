package dev.fpv.pdfview

import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.module.annotations.ReactModule

@ReactModule(name = NativePdfTextSpec.NAME)
internal class PdfTextModule(context: ReactApplicationContext) : NativePdfTextSpec(context) {
    override fun read(source: String, page: Double, password: String, hasPassword: Boolean,
                      operation: String, width: Double, promise: Promise) {
        val sourceFile = PdfSource(reactApplicationContext, source)
        sourceFile.execute {
            try {
                val result = sourceFile.use { input ->
                    input.open(if (hasPassword) password else null).use { it.query(operation, page.toInt(), width.toInt()) }
                }
                promise.resolve(result)
            } catch (error: PdfFailure) {
                promise.reject(error.code, error.message)
            } catch (_: OutOfMemoryError) {
                promise.reject("memory", "Could not allocate image")
            } catch (_: Exception) {
                promise.reject("internal", "Could not read PDF")
            }
        }
    }
}
