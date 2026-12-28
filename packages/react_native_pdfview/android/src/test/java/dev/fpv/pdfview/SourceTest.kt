package dev.fpv.pdfview

import org.junit.Assert.*
import org.junit.Test

class SourceTest {
    @Test fun onlyHttpEnvelopesEnableOptions() {
        val raw = SourceSpec("""{"kind":"raw","uri":"{report}.pdf","headers":{"x":"v"},"cache":true}""")
        assertEquals("{report}.pdf", raw.name)
        assertNull(raw.options)
        assertFalse(raw.network)
        val web = SourceSpec("""{"kind":"raw","uri":"HTTPS://localhost/test"}""")
        assertTrue(web.network)
        assertNull(web.options)
        for (uri in listOf("file:///doc.pdf", "content://docs/1", "asset:///book.pdf")) {
            assertThrows(PdfFailure::class.java) { SourceSpec("""{"kind":"http","uri":"$uri"}""") }
        }
        assertThrows(PdfFailure::class.java) { SourceSpec("""{"uri":"https://example.org"}""") }
    }

    @Test fun assetsStayRelativeToTheApk() {
        assertEquals("docs/a b.pdf", assetPath("asset:///docs/a%20b.pdf"))
        assertEquals("docs/%2F.pdf", assetPath("asset:///docs/%252F.pdf"))
        for (path in listOf("../doc", "a/%2e%2e/doc", "a/./doc", "..%2Fdoc", "a%5Cb", "a%00b", "/doc")) {
            assertThrows(IllegalArgumentException::class.java) { assetPath("asset:///$path") }
        }
        assertThrows(IllegalArgumentException::class.java) { assetPath("asset://other/doc") }
    }
}
