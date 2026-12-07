package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;

import org.junit.Test;

/**
 * The unsupported-platform contract for the text layer (#137, #285).
 *
 * <p>AndroidPdfViewer ships a libpdfium that exports the {@code FPDFText_*} family, but
 * PdfiumCore binds none of it in Java, so there is no text to search or select. The native
 * side must therefore fail these calls loudly; returning an empty result would read to an app
 * as "this document contains no matches".
 */
public class FlutterPDFViewTextLayerTest {

    /**
     * Pins the wire contract with Dart. {@code MethodChannelPdfViewController} turns exactly this
     * code into an {@code UnsupportedError}; if the two ever drift, the Dart side would surface a
     * raw PlatformException instead and the "unsupported vs. no matches" distinction would be lost.
     */
    @Test
    public void unsupportedCode_matchesThePlatformInterfaceConstant() {
        assertEquals("text_layer_unsupported", FlutterPDFView.TEXT_LAYER_UNSUPPORTED_CODE);
    }
}
