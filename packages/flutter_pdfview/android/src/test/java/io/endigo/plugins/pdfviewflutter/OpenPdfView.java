package io.endigo.plugins.pdfviewflutter;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

import android.app.Activity;
import android.content.Context;
import android.graphics.RectF;
import android.hardware.display.DisplayManager;
import android.view.ContextThemeWrapper;
import android.view.Display;
import android.view.View;
import android.view.ViewGroup;

import androidx.pdf.PdfDocument;
import androidx.pdf.content.PageSelection;
import androidx.pdf.content.PdfPageTextContent;
import androidx.pdf.content.SelectionBoundary;
import androidx.pdf.view.PdfView;

import org.mockito.ArgumentCaptor;
import org.robolectric.Robolectric;
import org.robolectric.shadows.ShadowLooper;

import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;

import kotlin.coroutines.intrinsics.IntrinsicsKt;

/** A real {@code PdfView}, 400 pixels wide, with a document whose content never loads. */
final class OpenPdfView {

    /** A page of 400 x 600 points. */
    static final int[] PAGE = {400, 600};

    final FlutterPDFView view;
    final ViewGroup container;
    final PdfView pdfView;
    final List<MethodCall> events = new ArrayList<>();
    private final int measureMillis;
    private final AtomicInteger asked = new AtomicInteger();
    private final AtomicInteger answered = new AtomicInteger();

    OpenPdfView(Map<String, Object> params, int height) throws Exception {
        this(params, height, 0);
    }

    /** {@code PdfView} waits {@code measureMillis} for the size of each page. */
    OpenPdfView(Map<String, Object> params, int height, int measureMillis) throws Exception {
        this(params, height, Collections.nCopies(5, PAGE), 5, measureMillis);
    }

    /** The {@code PdfView} never learns the size of the pages after {@code measuredPages}. */
    OpenPdfView(Map<String, Object> params, int height, List<int[]> pageSizes, int measuredPages)
            throws Exception {
        this(params, height, pageSizes, measuredPages, 0);
    }

    private OpenPdfView(Map<String, Object> params, int height, List<int[]> pageSizes,
            int measuredPages, int measureMillis) throws Exception {
        this.measureMillis = measureMillis;
        Activity activity = Robolectric.buildActivity(Activity.class).setup().get();
        // Robolectric's activity has no display of its own.
        Context context = new ContextThemeWrapper(activity, android.R.style.Theme_Light_NoTitleBar) {
            @Override
            public Display getDisplay() {
                return getSystemService(DisplayManager.class).getDisplay(Display.DEFAULT_DISPLAY);
            }
        };
        view = new FlutterPDFView(context, messenger(), 47, params);
        container = (ViewGroup) view.getView();
        activity.setContentView(container, new ViewGroup.LayoutParams(400, height));
        ShadowLooper.idleMainLooper();
        List<PdfDocument.PageInfo> infos = new ArrayList<>();
        for (int page = 0; page < pageSizes.size(); page++) infos.add(info(page, pageSizes));
        call("onDocumentOpened", new Class<?>[] {PdfDocument.class, List.class},
                document(pageSizes, measuredPages), infos);
        ShadowLooper.idleMainLooper();
        // Robolectric keeps the window hidden, and PdfView learns page sizes only in a visible one.
        container.dispatchWindowVisibilityChanged(View.VISIBLE);
        call("onFirstContentLoad", new Class<?>[0]);
        awaitPageSizes();
        pdfView = (PdfView) container.getChildAt(0);
    }

    private void awaitPageSizes() throws InterruptedException {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30);
        int before;
        do {
            before = asked.get();
            settle();
        } while ((before != asked.get() || before != answered.get()) && System.nanoTime() < deadline);
    }

    static void settle() throws InterruptedException {
        for (int i = 0; i < 20; i++) {
            Thread.sleep(10);
            ShadowLooper.idleMainLooper();
        }
    }

    Object invoke(String method, Object arguments) {
        return invoke(view, method, arguments);
    }

    static Object invoke(FlutterPDFView view, String method, Object arguments) {
        MethodChannel.Result result = mock(MethodChannel.Result.class);
        ArgumentCaptor<Object> value = ArgumentCaptor.forClass(Object.class);
        view.onMethodCall(new MethodCall(method, arguments), result);
        verify(result).success(value.capture());
        return value.getValue();
    }

    void set(String key, Object value) {
        invoke("updateSettings", Collections.singletonMap(key, value));
    }

    private void call(String name, Class<?>[] types, Object... args) throws Exception {
        Method method = FlutterPDFView.class.getDeclaredMethod(name, types);
        method.setAccessible(true);
        method.invoke(view, args);
    }

    private BinaryMessenger messenger() {
        return mock(BinaryMessenger.class, invocation -> {
            if (invocation.getMethod().getName().equals("send")) {
                ByteBuffer message = invocation.getArgument(1);
                message.flip();
                events.add(StandardMethodCodec.INSTANCE.decodeMethodCall(message));
            }
            return null;
        });
    }

    private static PdfDocument.PageInfo info(int page, List<int[]> sizes) {
        int[] size = sizes.get(page);
        return new PdfDocument.PageInfo(page, size[1], size[0], Collections.emptyList());
    }

    private PdfDocument document(List<int[]> pageSizes, int measuredPages) {
        return (PdfDocument) Proxy.newProxyInstance(
                OpenPdfView.class.getClassLoader(),
                new Class<?>[] {PdfDocument.class},
                (proxy, method, args) -> {
                    String name = method.getName();
                    if (name.startsWith("isFeatureSupported")) return true;
                    switch (name) {
                        case "getPageCount":
                            return pageSizes.size();
                        case "getPageInfo":
                            asked.incrementAndGet();
                            Thread.sleep(measureMillis);
                            answered.incrementAndGet();
                            int page = (Integer) args[0];
                            return page < measuredPages
                                    ? info(page, pageSizes)
                                    : IntrinsicsKt.getCOROUTINE_SUSPENDED();
                        case "getPageBitmapSource":
                            return mock(PdfDocument.BitmapSource.class);
                        case "getPageLinks":
                            return new PdfDocument.PdfPageLinks(
                                    Collections.emptyList(), Collections.emptyList());
                        case "getSelectionBounds":
                            return selection((Integer) args[0]);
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

    /** The word "owl" at 10, 20 to 40, 32. */
    private static PageSelection selection(int page) {
        SelectionBoundary edge = new SelectionBoundary(0, null, false);
        PdfPageTextContent word = new PdfPageTextContent(
                Collections.singletonList(new RectF(10, 20, 40, 32)), "owl");
        return new PageSelection(page, edge, edge, Collections.singletonList(word));
    }
}
