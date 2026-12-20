package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/**
 * Plain JUnit tests for {@link PdfColorMatrix} (no Android framework / Robolectric).
 */
public class PdfColorMatrixTest {

    private static final float[] M = PdfColorMatrix.LUMINANCE_INVERT;

    @Test
    public void white_becomesBlack() {
        assertEquals(0xFF000000, PdfColorMatrix.transformColor(0xFFFFFFFF, M));
    }

    @Test
    public void black_becomesWhite() {
        assertEquals(0xFFFFFFFF, PdfColorMatrix.transformColor(0xFF000000, M));
    }

    @Test
    public void realisticGutter_surfaceGrey_isInvolution() {
        // Non-saturated gutters recover exactly under M∘M.
        assertInvolution(0xFFF5F5F5);
        assertInvolution(0xFFE8E8E8);
        assertInvolution(0xFF1C1B1F);
    }

    @Test
    public void red_staysReddish_notCyan() {
        // Luminance invert of pure red stays in the red family (R dominant),
        // unlike a naive channel invert which yields cyan.
        int out = PdfColorMatrix.transformColor(0xFFFF0000, M);
        int r = (out >> 16) & 0xFF;
        int g = (out >> 8) & 0xFF;
        int b = out & 0xFF;
        assertTrue("R should dominate after luminance invert of red, got r=" + r + " g=" + g + " b=" + b,
                r > g && r > b);
        assertTrue("G and B channels should match for pure red input", g == b);
    }

    @Test
    public void doubleApplication_recoversGreys() {
        // Greys lie on the eigenspace where involution is exact (no clipping).
        int[] greys = {
                0xFF000000, 0xFF111111, 0xFF404040, 0xFF808080,
                0xFFC0C0C0, 0xFFEEEEEE, 0xFFFFFFFF
        };
        for (int c : greys) {
            assertInvolution(c);
        }
    }

    @Test
    public void sepia_turnsWhiteIntoPaperAndKeepsBlack() {
        assertEquals(0xFFF4ECD8, PdfColorMatrix.SEPIA_PAPER);
        assertEquals(0xFFF4ECD8, PdfColorMatrix.transformColor(0xFFFFFFFF, PdfColorMatrix.SEPIA));
        assertEquals(0xFF000000, PdfColorMatrix.transformColor(0xFF000000, PdfColorMatrix.SEPIA));
    }

    @Test
    public void beforeSepia_givesTheRequestedColorBack() {
        for (int c : new int[] {0xFF000000, 0xFF404040, 0xFF9E9E9E, 0xFFF4ECD8, 0xFF102030}) {
            int out = PdfColorMatrix.transformColor(PdfColorMatrix.beforeSepia(c), PdfColorMatrix.SEPIA);
            assertEquals(c, out);
        }
        // Nothing can come out lighter than the paper.
        assertEquals(0xFFFFFFFF, PdfColorMatrix.beforeSepia(0xFFFFFFFF));
    }

    private static void assertInvolution(int argb) {
        int once = PdfColorMatrix.transformColor(argb, M);
        int twice = PdfColorMatrix.transformColor(once, M);
        assertEquals(
                String.format("M(M(0x%08X)) should recover original, got 0x%08X via 0x%08X",
                        argb, twice, once),
                argb,
                twice
        );
    }
}
