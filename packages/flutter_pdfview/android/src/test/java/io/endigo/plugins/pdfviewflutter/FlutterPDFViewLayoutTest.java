package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;

import android.graphics.PointF;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import androidx.pdf.PdfPoint;
import androidx.pdf.view.PdfView;

import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLooper;

import java.util.Collections;
import java.util.HashMap;
import java.util.Map;

/**
 * Zoom and scroll position of a real {@code PdfView}, 400 x 600 pixels large,
 * with a document of five pages of 400 x 600 points whose content never loads.
 */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewLayoutTest {

    private OpenPdfView opened;
    private FlutterPDFView view;
    private PdfView pdfView;

    @BeforeClass
    public static void needsJava18() {
        // For Math.ceilDiv, which androidx.pdf lays out pairs with.
        assumeTrue(Integer.parseInt(System.getProperty("java.specification.version")) >= 18);
    }

    private void open(Map<String, Object> params) throws Exception {
        open(params, 600);
    }

    private void open(Map<String, Object> params, int height) throws Exception {
        opened = new OpenPdfView(params, height);
        view = opened.view;
        pdfView = opened.pdfView;
    }

    private void invoke(String method, Object arguments) {
        opened.invoke(method, arguments);
    }

    private void set(String key, Object value) {
        opened.set(key, value);
    }

    private PointF topLeftOf(int page) {
        return pdfView.pdfToViewPoint(new PdfPoint(page, 0f, 0f));
    }

    @Test
    public void zoomLimits_stayInOrderWhenAPairFitsBelowThePdfViewMinimum() throws Exception {
        Map<String, Object> params = new HashMap<>();
        params.put("pageMode", "double");
        params.put("maxZoom", 1.0);
        open(params);
        assertEquals(400 / 808f, pdfView.getZoom(), 1e-4);
        assertEquals(0.5f, pdfView.getMinZoom(), 0);
        assertEquals(0.5f, pdfView.getMaxZoom(), 0);

        Map<String, Object> limits = new HashMap<>();
        limits.put("minZoom", 1.0);
        limits.put("maxZoom", 0.5);
        for (Map.Entry<String, Object> limit : limits.entrySet()) set(limit.getKey(), limit.getValue());
        assertTrue(pdfView.getMaxZoom() >= pdfView.getMinZoom());
    }

    @Test
    public void pageMode_keepsWhatIsAtTheTopOfTheView() throws Exception {
        for (String fitPolicy : new String[] {"FitPolicy.WIDTH", "FitPolicy.HEIGHT", "FitPolicy.BOTH"}) {
            open(Collections.singletonMap("fitPolicy", fitPolicy));
            invoke("setPage", Collections.singletonMap("page", 3));
            invoke("setScale", Collections.singletonMap("scale", 2.0));
            // A quarter down page 3, and its middle in the middle of the view.
            pdfView.scrollTo(200, pdfView.getScrollY() + Math.round(topLeftOf(3).y) + 300);
            assertEquals(fitPolicy, -300, topLeftOf(3).y, 1);

            set("pageMode", "double");
            float width = 400 * pdfView.getZoom();
            assertEquals(fitPolicy, -150 * pdfView.getZoom(), topLeftOf(3).y, 1);
            assertEquals(fitPolicy, 200, topLeftOf(3).x + width / 2, 10);
            assertEquals(3, currentPage());

            set("pageMode", "single");
            assertEquals(2f, pdfView.getZoom(), 1e-4);
            assertEquals(fitPolicy, -300, topLeftOf(3).y, 2);
            assertEquals(3, currentPage());
            view.dispose();
        }
    }

    @Test
    public void defaultPage_isCurrentWhileThePageBeforeItStillShows() throws Exception {
        // The page is shown in the middle, with the end of the one before it above.
        open(Collections.singletonMap("defaultPage", 2), 800);
        assertEquals(100, topLeftOf(2).y, 1);
        assertEquals(2, currentPage());
    }

    @Test
    public void defaultPage_isReachedWhenPageSizesArriveLate() throws Exception {
        opened = new OpenPdfView(Collections.singletonMap("defaultPage", 2), 800, 50);
        view = opened.view;
        pdfView = opened.pdfView;
        assertEquals(100, topLeftOf(2).y, 1);
        assertEquals(2, currentPage());
    }

    @Test
    public void resize_keepsACurrentPageBelowTheTopInView() throws Exception {
        open(Collections.singletonMap("pageMode", "double"));
        // All three pairs fit, so a jump does not scroll.
        resize(400, 1200);
        invoke("setPage", Collections.singletonMap("page", 3));
        assertEquals(3, currentPage());

        resize(800, 400);
        assertEquals(3, currentPage());
        assertEquals(0, topLeftOf(3).y, 1);

        resize(400, 1200);
        assertEquals(3, currentPage());
        assertTrue(topLeftOf(0).y >= 0);
    }

    private void resize(int width, int height) {
        ViewGroup container = (ViewGroup) view.getView();
        container.setLayoutParams(new FrameLayout.LayoutParams(width, height));
        ShadowLooper.idleMainLooper();
        assertEquals(width, pdfView.getWidth());
        assertEquals(height, pdfView.getHeight());
    }

    private int currentPage() {
        return (Integer) opened.invoke("currentPage", null);
    }
}
