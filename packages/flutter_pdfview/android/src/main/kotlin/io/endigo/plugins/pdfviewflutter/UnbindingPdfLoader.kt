package io.endigo.plugins.pdfviewflutter

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import androidx.pdf.PdfDocument
import androidx.pdf.PdfLoader
import androidx.pdf.SandboxedPdfLoader
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.CoroutineContext

/**
 * Opens one document. androidx.pdf 1.0.0-beta01 stays bound to its service when
 * that fails, for example with a wrong password, so this unbinds it.
 */
internal class UnbindingPdfLoader private constructor(
    private val services: BoundServices,
    private val loader: PdfLoader,
) : PdfLoader by loader {
    constructor(context: Context, coroutineContext: CoroutineContext) :
        this(BoundServices(context.applicationContext), coroutineContext)

    private constructor(services: BoundServices, coroutineContext: CoroutineContext) :
        this(services, SandboxedPdfLoader(services, coroutineContext))

    override suspend fun openDocument(uri: Uri, password: String?): PdfDocument =
        try {
            loader.openDocument(uri, password)
        } catch (e: Throwable) {
            services.unbindAll()
            throw e
        }
}

private class BoundServices(context: Context) : ContextWrapper(context) {
    private val connections = ConcurrentHashMap.newKeySet<ServiceConnection>()

    override fun getApplicationContext(): Context = this

    override fun bindService(service: Intent, connection: ServiceConnection, flags: Int): Boolean {
        connections += connection
        return super.bindService(service, connection, flags)
    }

    override fun unbindService(connection: ServiceConnection) {
        if (connections.remove(connection)) super.unbindService(connection)
    }

    fun unbindAll() = connections.forEach(::unbindService)
}
