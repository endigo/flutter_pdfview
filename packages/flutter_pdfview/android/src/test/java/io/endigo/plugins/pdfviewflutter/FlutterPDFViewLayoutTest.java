package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

import android.app.Activity;
import android.content.Context;
import android.graphics.PointF;
import android.hardware.display.DisplayManager;
import android.view.ContextThemeWrapper;
import android.view.Display;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import androidx.pdf.PdfDocument;
import androidx.pdf.PdfPoint;
import androidx.pdf.view.PdfView;

import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLooper;

import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * Zoom and scroll position of a real {@code PdfView}, 400 x 600 pixels large,
 * with a document of five pages of 400 x 600 points whose content never loads.
 */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewLayoutTest {

    private FlutterPDFView view;
    private PdfView pdfView;

    @BeforeClass
    public static void needsJava18() {
        // For Math.ceilDiv, which androidx.pdf lays out pairs with.
        assumeTrue(Integer.parseInt(System.getProperty("java.specification.version")) >= 18);
    }

    private static PdfDocument.PageInfo pageInfo(int page) {
        return new PdfDocument.PageInfo(page, 600, 400, Collections.emptyList());
    }

    private static PdfDocument document() {
        return (PdfDocument) Proxy.newProxyInstance(
                FlutterPDFViewLayoutTest.class.getClassLoader(),
                new Class<?>[] {PdfDocument.class},
                (proxy, method, args) -> {
                    switch (method.getName()) {
                        case "getPageCount":
                            return 5;
                        case "getPageInfo":
                            return pageInfo((Integer) args[0]);
                        case "getPageBitmapSource":
                            return mock(PdfDocument.BitmapSource.class);
                        case "getPageLinks":
                            return new PdfDocument.PdfPageLinks(
                                    Collections.emptyList(), Collections.emptyList());
                        case "equals":
                            return proxy == args[0];
                        case "hashCode":
                            return 1;
                        default:
                            Class<?> type = method.getReturnType();
                            if (type == boolean.class) return false;
                            return type == int.class ? 0 : null;
                    }
                });
    }

    private void open(Map<String, Object> params) throws Exception {
        open(params, 600);
    }

    private void open(Map<String, Object> params, int height) throws Exception {
        Activity activity = Robolectric.buildActivity(Activity.class).setup().get();
        // Robolectric's activity has no display of its own.
        Context context = new ContextThemeWrapper(activity, android.R.style.Theme_Light_NoTitleBar) {
            @Override
            public Display getDisplay() {
                return getSystemService(DisplayManager.class).getDisplay(Display.DEFAULT_DISPLAY);
            }
        };
        view = new FlutterPDFView(context, mock(BinaryMessenger.class), 47, params);
        ViewGroup container = (ViewGroup) view.getView();
        pdfView = (PdfView) container.getChildAt(0);
        activity.setContentView(container, new ViewGroup.LayoutParams(400, height));
        ShadowLooper.idleMainLooper();
        List<PdfDocument.PageInfo> infos = new ArrayList<>();
        for (int page = 0; page < 5; page++) infos.add(pageInfo(page));
        call("onDocumentOpened", new Class<?>[] {PdfDocument.class, List.class}, document(), infos);
        for (int i = 0; i < 20; i++) {
            Thread.sleep(10);
            ShadowLooper.idleMainLooper();
        }
        call("onFirstContentLoad", new Class<?>[0]);
        pdfView = (PdfView) container.getChildAt(0);
    }

    private void call(String name, Class<?>[] types, Object... args) throws Exception {
        Method method = FlutterPDFView.class.getDeclaredMethod(name, types);
        method.setAccessible(true);
        method.invoke(view, args);
    }

    private void invoke(String method, Object arguments) {
        MethodChannel.Result result = mock(MethodChannel.Result.class);
        view.onMethodCall(new MethodCall(method, arguments), result);
        verify(result).success(any());
    }

    private void set(String key, Object value) {
        MethodChannel.Result result = mock(MethodChannel.Result.class);
        view.onMethodCall(new MethodCall("updateSettings", Collections.singletonMap(key, value)), result);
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
        MethodChannel.Result result = mock(MethodChannel.Result.class);
        ArgumentCaptor<Object> page = ArgumentCaptor.forClass(Object.class);
        view.onMethodCall(new MethodCall("currentPage", null), result);
        verify(result).success(page.capture());
        return (Integer) page.getValue();
    }
}
