package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;
import static org.mockito.Mockito.mock;

import android.graphics.PointF;

import androidx.pdf.PdfPoint;

import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLooper;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;

/** Conversion between places in the Flutter view and on the pages of a real {@code PdfView}. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewPlacesTest {

    private static final Map<String, Object> NO_PARAMS = Collections.emptyMap();

    @BeforeClass
    public static void needsJava18() {
        // For Math.ceilDiv, which androidx.pdf lays out pairs with.
        assumeTrue(Integer.parseInt(System.getProperty("java.specification.version")) >= 18);
    }

    private static Map<String, Object> place(double x, double y) {
        Map<String, Object> place = new HashMap<>();
        place.put("x", x);
        place.put("y", y);
        return place;
    }

    private static Map<String, Object> place(int page, double x, double y) {
        Map<String, Object> place = place(x, y);
        place.put("page", page);
        return place;
    }

    private static Map<?, ?> toView(OpenPdfView opened, int page, double x, double y) {
        return (Map<?, ?>) opened.invoke("pageToView", place(page, x, y));
    }

    private static void assertPlace(String message, double x, double y, Map<?, ?> actual) {
        assertEquals(message, x, (Double) actual.get("x"), 0.1);
        assertEquals(message, y, (Double) actual.get("y"), 0.1);
    }

    private static List<int[]> mixedPages(int count) {
        List<int[]> sizes = new ArrayList<>();
        for (int page = 0; page < count; page++) {
            sizes.add(new int[] {300 + 50 * (page % 3), 500 + 70 * (page % 4)});
        }
        return sizes;
    }

    @Test
    public void withoutADocument_thereIsNoPlace() {
        FlutterPDFView view = new FlutterPDFView(
                RuntimeEnvironment.getApplication(), mock(BinaryMessenger.class), 48, new HashMap<>());
        assertNull(OpenPdfView.invoke(view, "viewToPage", place(0, 0)));
        assertNull(OpenPdfView.invoke(view, "pageToView", place(0, 0, 0)));
        view.dispose();
        assertNull(OpenPdfView.invoke(view, "viewToPage", place(0, 0)));
    }

    @Test
    public void placesComeBackFromTheViewAfterZoomingAndScrolling() throws Exception {
        OpenPdfView opened = new OpenPdfView(NO_PARAMS, 600);
        opened.invoke("setScale", Collections.singletonMap("scale", 2.0));
        opened.pdfView.scrollTo(150, 1700);
        Map<?, ?> place = (Map<?, ?>) opened.invoke("viewToPage", place(30, 90));
        assertEquals(1, place.get("page"));
        assertPlace("on the page", 90, (1790 - opened.pdfView.getVerticalPageSpacing() * 2) / 2.0 - 600, place);
        assertPlace("back", 30, 90,
                toView(opened, 1, (Double) place.get("x"), (Double) place.get("y")));
    }

    @Test
    @Config(qualifiers = "xhdpi")
    public void placesAreLogicalPixelsFromTheContainer() throws Exception {
        OpenPdfView opened = new OpenPdfView(NO_PARAMS, 600);
        opened.container.setPadding(40, 60, 0, 0);
        ShadowLooper.idleMainLooper();
        assertEquals(40, opened.pdfView.getLeft());
        opened.pdfView.scrollTo(0, 0);
        PointF corner = opened.pdfView.pdfToViewPoint(new PdfPoint(0, 0f, 0f));
        float zoom = opened.pdfView.getZoom();
        double x = (40 + corner.x + 100 * zoom) / 2;
        double y = (60 + corner.y + 50 * zoom) / 2;
        assertPlace("in the view", x, y, toView(opened, 0, 100, 50));
        assertPlace("on the page", 100, 50, (Map<?, ?>) opened.invoke("viewToPage", place(x, y)));
    }

    @Test
    public void betweenAndOutsidePages_thereIsNoPlace() throws Exception {
        OpenPdfView opened = new OpenPdfView(Collections.singletonMap("spacing", 40), 600);
        opened.pdfView.scrollTo(0, 300);
        assertEquals(0, ((Map<?, ?>) opened.invoke("viewToPage", place(200, 299))).get("page"));
        assertNull(opened.invoke("viewToPage", place(200, 320)));
        assertEquals(1, ((Map<?, ?>) opened.invoke("viewToPage", place(200, 341))).get("page"));
        assertNull(opened.invoke("viewToPage", place(-5, 100)));
        assertNull(opened.invoke("pageToView", place(5, 0, 0)));
        assertNull(opened.invoke("pageToView", place(-1, 0, 0)));
    }

    @Test
    public void pagesOutOfView_areWhereThePdfViewPutsThem() throws Exception {
        for (String pageMode : new String[] {"single", "double"}) {
            OpenPdfView opened = new OpenPdfView(
                    Collections.singletonMap("pageMode", pageMode), 600, mixedPages(12), 12);
            for (double scale : new double[] {1, 2.5}) {
                opened.invoke("setScale", Collections.singletonMap("scale", scale));
                for (int scrollX : new int[] {0, 90, 600}) {
                    opened.pdfView.scrollTo(scrollX, 1500);
                    for (int page = 0; page < 12; page++) {
                        PointF expected = opened.pdfView.pdfToViewPoint(new PdfPoint(page, 7f, 9f));
                        assertPlace(pageMode + " x" + scale + " from " + scrollX + ", page " + page,
                                expected.x, expected.y, toView(opened, page, 7, 9));
                    }
                }
            }
            opened.view.dispose();
        }
    }

    @Test
    public void aWiderPageThatIsNotMeasured_doesNotMoveThoseBefore() throws Exception {
        List<int[]> sizes = new ArrayList<>();
        for (int page = 0; page < 8; page++) sizes.add(new int[] {700 + 100 * (page % 2), 500});
        sizes.add(new int[] {1600, 500});
        OpenPdfView opened = new OpenPdfView(NO_PARAMS, 600, sizes, 8);
        opened.invoke("setScale", Collections.singletonMap("scale", 2.5));
        opened.pdfView.scrollTo(40, 1500);
        assertTrue(opened.pdfView.getFirstVisiblePage() > 1);
        for (int page = 0; page < opened.pdfView.getFirstVisiblePage(); page++) {
            PointF expected = opened.pdfView.pdfToViewPoint(new PdfPoint(page, 7f, 9f));
            assertPlace("page " + page, expected.x, expected.y, toView(opened, page, 7, 9));
        }
    }

    @Test
    public void pagesThatAreNotMeasured_areWhereTheyWillBe() throws Exception {
        for (String pageMode : new String[] {"single", "double"}) {
            Map<String, Object> params = Collections.singletonMap("pageMode", pageMode);
            OpenPdfView measured = new OpenPdfView(params, 600, mixedPages(40), 40);
            OpenPdfView unmeasured = new OpenPdfView(params, 600, mixedPages(40), 6);
            for (int page = 0; page < 40; page++) {
                Map<?, ?> expected = toView(measured, page, 7, 9);
                assertPlace(pageMode + " page " + page, (Double) expected.get("x"),
                        (Double) expected.get("y"), toView(unmeasured, page, 7, 9));
            }
            measured.view.dispose();
            unmeasured.view.dispose();
        }
    }
}
