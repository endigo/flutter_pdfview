package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;

import com.github.barteksc.pdfviewer.util.FitPolicy;

import org.junit.Test;

import java.util.HashMap;
import java.util.Map;

/**
 * Coverage for the creation-param getters on {@link FlutterPDFView}. These are
 * the single point where the loosely typed Dart creation params are coerced, so
 * missing / null / wrong-typed values all need pinned behaviour.
 */
public class FlutterPDFViewParamsTest {

    private static Map<String, Object> params(String key, Object value) {
        Map<String, Object> params = new HashMap<>();
        params.put(key, value);
        return params;
    }

    private static Map<String, Object> empty() {
        return new HashMap<>();
    }

    // ---------------------------------------------------------------- getBoolean

    @Test
    public void getBoolean_missingKey_isFalse() {
        assertFalse(FlutterPDFView.getBoolean(empty(), "nightMode"));
    }

    // ----------------------------------------------------------------- getString

    @Test
    public void getString_missingKey_isEmptyString() {
        assertEquals("", FlutterPDFView.getString(empty(), "password"));
    }

    @Test
    public void getString_nullValue_isNull() {
        // containsKey() wins over the null, so an explicit null is passed through
        // rather than defaulted. Configurator.password(null) means "no password".
        assertNull(FlutterPDFView.getString(params("password", null), "password"));
    }

    // -------------------------------------------------------------------- getInt

    @Test
    public void getInt_missingKey_isZero() {
        assertEquals(0, FlutterPDFView.getInt(empty(), "defaultPage"));
    }

    // ------------------------------------------------------------------ getFloat

    @Test
    public void getFloat_presentInteger_isWidened() {
        assertEquals(3.0f, FlutterPDFView.getFloat(params("maxZoom", 3), "maxZoom", 4.0f), 0f);
    }

    @Test
    public void getFloat_missingKey_isDefault() {
        assertEquals(4.0f, FlutterPDFView.getFloat(empty(), "maxZoom", 4.0f), 0f);
    }

    // -------------------------------------------------------------- getFitPolicy

    @Test
    public void getFitPolicy_width() {
        assertEquals(FitPolicy.WIDTH,
                FlutterPDFView.getFitPolicy(params("fitPolicy", "FitPolicy.WIDTH")));
    }

    @Test
    public void getFitPolicy_height() {
        assertEquals(FitPolicy.HEIGHT,
                FlutterPDFView.getFitPolicy(params("fitPolicy", "FitPolicy.HEIGHT")));
    }

    @Test
    public void getFitPolicy_unknownValue_fallsBackToBoth() {
        assertEquals(FitPolicy.BOTH,
                FlutterPDFView.getFitPolicy(params("fitPolicy", "FitPolicy.DIAGONAL")));
    }

    // --------------------------------------------------------- getPageAlignment

    @Test
    public void getPageAlignment_top() {
        assertEquals(
                FlutterPDFView.PageAlignment.TOP,
                FlutterPDFView.getPageAlignment(params("pageAlignment", "PageAlignment.top")));
    }

    @Test
    public void getPageAlignment_missingKey_defaultsToCenter() {
        assertEquals(
                FlutterPDFView.PageAlignment.CENTER,
                FlutterPDFView.getPageAlignment(empty()));
    }

    // ---------------------------------------------------------------- getIntOrNull / spacing (#335)

    @Test
    public void getIntOrNull_missingKey_isNull() {
        assertNull(FlutterPDFView.getIntOrNull(empty(), "spacing"));
    }

    @Test
    public void getIntOrNull_nullValue_isNull() {
        Map<String, Object> params = new HashMap<>();
        params.put("spacing", null);
        assertNull(FlutterPDFView.getIntOrNull(params, "spacing"));
    }

    @Test
    public void resolveInterPageSpacingDp_autoSpacingOff_isZero() {
        assertEquals(0, FlutterPDFView.resolveInterPageSpacingDp(false, true, 20));
        assertEquals(0, FlutterPDFView.resolveInterPageSpacingDp(false, false, null));
    }

    @Test
    public void resolveInterPageSpacingDp_userOverrideWins() {
        assertEquals(16, FlutterPDFView.resolveInterPageSpacingDp(true, false, 16));
        assertEquals(0, FlutterPDFView.resolveInterPageSpacingDp(true, true, 0));
    }

    @Test
    public void resolveInterPageSpacingDp_topAlignDefault_isEight() {
        assertEquals(8, FlutterPDFView.resolveInterPageSpacingDp(true, true, null));
    }

    @Test
    public void resolveInterPageSpacingDp_centerDefault_isZero() {
        assertEquals(0, FlutterPDFView.resolveInterPageSpacingDp(true, false, null));
    }

    /**
     * #197: secondary-axis centering math used after setPage / jumpTo.
     * When the page strip is narrower than the viewport the offset is positive
     * (centered); when wider it is negative (moveTo clamps).
     */
    @Test
    public void centerSecondaryOffset_pageNarrowerThanViewport_isPositive() {
        assertEquals(50f, FlutterPDFView.centerSecondaryOffset(200f, 100f), 0.001f);
    }

    @Test
    public void centerSecondaryOffset_pageWiderThanViewport_isNegative() {
        assertEquals(-50f, FlutterPDFView.centerSecondaryOffset(200f, 300f), 0.001f);
    }

    // ---------------------------------------------------- issue #150 independence

}
