package io.endigo.plugins.pdfviewflutter

import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Binder
import android.os.Parcel
import androidx.pdf.PdfPasswordException
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

private const val WRONG_PASSWORD = 1

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class UnbindingPdfLoaderTest {
    private val bound = mutableListOf<ServiceConnection>()

    private val context = object : ContextWrapper(RuntimeEnvironment.getApplication()) {
        override fun getApplicationContext(): Context = this

        override fun bindService(service: Intent, connection: ServiceConnection, flags: Int): Boolean {
            bound += connection
            connection.onServiceConnected(ComponentName(this, "pdf"), answering(WRONG_PASSWORD))
            return true
        }

        override fun unbindService(connection: ServiceConnection) {
            bound -= connection
        }
    }

    private fun answering(status: Int) = object : Binder() {
        override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
            reply?.writeNoException()
            reply?.writeInt(status)
            return true
        }
    }

    @Test
    fun aFailedOpenLeavesNoServiceBound() {
        val file = File.createTempFile("locked", ".pdf").apply { deleteOnExit() }
        assertThrows(PdfPasswordException::class.java) {
            runBlocking {
                UnbindingPdfLoader(context, Dispatchers.IO).openDocument(Uri.fromFile(file), null)
            }
        }
        assertEquals(emptyList<ServiceConnection>(), bound)
    }
}
