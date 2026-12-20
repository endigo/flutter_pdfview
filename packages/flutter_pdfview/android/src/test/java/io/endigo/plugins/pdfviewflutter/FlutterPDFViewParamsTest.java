package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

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

    // --------------------------------------------------------------- getPageMode

    @Test
    public void getPageMode_readsTheDartNames() {
        assertEquals(PageMode.SINGLE, FlutterPDFView.getPageMode(params("pageMode", "single")));
        assertEquals(PageMode.DOUBLE, FlutterPDFView.getPageMode(params("pageMode", "double")));
        assertEquals(PageMode.AUTO, FlutterPDFView.getPageMode(params("pageMode", "auto")));
        assertEquals(PageMode.SINGLE, FlutterPDFView.getPageMode(empty()));
        assertEquals(PageMode.SINGLE, FlutterPDFView.getPageMode(params("pageMode", "cover")));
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
    public void resolvePageSpacingDp_autoSpacingOff_isZero() {
        assertEquals(Integer.valueOf(0), FlutterPDFView.resolvePageSpacingDp(false, 20));
        assertEquals(Integer.valueOf(0), FlutterPDFView.resolvePageSpacingDp(false, null));
    }

    @Test
    public void resolvePageSpacingDp_userOverrideWins() {
        assertEquals(Integer.valueOf(16), FlutterPDFView.resolvePageSpacingDp(true, 16));
        assertEquals(Integer.valueOf(0), FlutterPDFView.resolvePageSpacingDp(true, 0));
    }

    @Test
    public void resolvePageSpacingDp_negativeOverride_isClampedToZero() {
        assertEquals(Integer.valueOf(0), FlutterPDFView.resolvePageSpacingDp(true, -4));
    }

    @Test
    public void resolvePageSpacingDp_noOverride_keepsPdfViewDefault() {
        assertNull(FlutterPDFView.resolvePageSpacingDp(true, null));
    }

    @Test
    public void isBrowserScheme_onlyHttpAndHttps() {
        assertTrue(FlutterPDFView.isBrowserScheme("https"));
        assertTrue(FlutterPDFView.isBrowserScheme("HTTP"));
        assertFalse(FlutterPDFView.isBrowserScheme("file"));
        assertFalse(FlutterPDFView.isBrowserScheme("intent"));
        assertFalse(FlutterPDFView.isBrowserScheme(null));
    }

    // ---------------------------------------------------- issue #150 independence

}
