package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotSame;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.ArgumentMatchers.nullable;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;

import android.content.Context;
import android.content.res.TypedArray;
import android.graphics.drawable.ColorDrawable;
import android.view.ContextThemeWrapper;
import android.view.ViewGroup;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.Shadows;
import org.robolectric.annotation.Config;

import java.nio.ByteBuffer;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewLifecycleTest {

    @Test
    public void themedPdfContext_wrapsNonAppCompatContextMatchingColorMode() {
        Context plain = new ContextThemeWrapper(
                RuntimeEnvironment.getApplication(),
                android.R.style.Theme_Light_NoTitleBar);

        Context light = FlutterPDFView.themedPdfContext(plain, false);
        Context dark = FlutterPDFView.themedPdfContext(plain, true);

        assertNotSame(plain, light);
        assertNotSame(plain, dark);
        int[] attrs = new int[] {
            androidx.appcompat.R.attr.colorPrimary,
            com.google.android.material.R.attr.colorSurfaceContainerHigh,
            androidx.appcompat.R.attr.isLightTheme,
        };
        TypedArray lightTyped = light.obtainStyledAttributes(attrs);
        TypedArray darkTyped = dark.obtainStyledAttributes(attrs);
        try {
            assertTrue(lightTyped.hasValue(0));
            assertTrue(lightTyped.hasValue(1));
            assertTrue(lightTyped.getBoolean(2, false));
            assertTrue(darkTyped.hasValue(0));
            assertTrue(darkTyped.hasValue(1));
            assertTrue(!darkTyped.getBoolean(2, true));
        } finally {
            lightTyped.recycle();
            darkTyped.recycle();
        }
    }

    @Test
    public void themedPdfContext_preservesExistingMaterial3Context() {
        Context material3 = new ContextThemeWrapper(
                RuntimeEnvironment.getApplication(),
                com.google.android.material.R.style.Theme_Material3_DayNight_NoActionBar);

        Context result = FlutterPDFView.themedPdfContext(material3);

        assertSame(material3, result);
    }

    @Test
    public void init_defersOpenUntilNextLooperTurnAndDisposeDetachesPdfView() {
        Context plain = new ContextThemeWrapper(
                RuntimeEnvironment.getApplication(),
                android.R.style.Theme_Light_NoTitleBar);
        BinaryMessenger messenger = mock(BinaryMessenger.class);

        FlutterPDFView view = new FlutterPDFView(plain, messenger, 42, Collections.emptyMap());
        ViewGroup container = (ViewGroup) view.getView();
        // The PdfView and the marks on top of it.
        assertEquals(2, container.getChildCount());
        verify(messenger, never()).send(
                eq("plugins.endigo.io/pdfview_42"),
                any(ByteBuffer.class),
                nullable(BinaryMessenger.BinaryReply.class));

        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        verify(messenger).send(
                eq("plugins.endigo.io/pdfview_42"),
                any(ByteBuffer.class),
                nullable(BinaryMessenger.BinaryReply.class));

        view.dispose();
        assertEquals(0, container.getChildCount());
    }

    private static int backgroundOf(android.view.View view) {
        return ((ColorDrawable) view.getBackground()).getColor();
    }

    @Test
    public void sepia_drawsTheBackgroundOutsideTheFilteredLayer() {
        Map<String, Object> params = new HashMap<>();
        params.put("colorMode", "sepia");
        params.put("backgroundColor", 0xFFFFFFFF);
        FlutterPDFView view = new FlutterPDFView(
                RuntimeEnvironment.getApplication(), mock(BinaryMessenger.class), 44, params);
        ViewGroup container = (ViewGroup) view.getView();

        assertEquals(android.view.View.LAYER_TYPE_HARDWARE, container.getChildAt(0).getLayerType());
        assertEquals(0xFFFFFFFF, backgroundOf(container));
        assertEquals(0x00000000, backgroundOf(container.getChildAt(0)));

        Map<String, Object> settings = new HashMap<>();
        settings.put("colorMode", "light");
        view.onMethodCall(new MethodCall("updateSettings", settings), mock(MethodChannel.Result.class));
        assertEquals(android.view.View.LAYER_TYPE_NONE, container.getChildAt(0).getLayerType());
        assertEquals(0x00000000, backgroundOf(container));
        assertEquals(0xFFFFFFFF, backgroundOf(container.getChildAt(0)));

        view.dispose();
    }

    @Test
    public void sepia_withoutBackground_isTheColorOfThePaper() {
        Map<String, Object> params = new HashMap<>();
        params.put("colorMode", "sepia");
        FlutterPDFView view = new FlutterPDFView(
                RuntimeEnvironment.getApplication(), mock(BinaryMessenger.class), 45, params);

        assertEquals(PdfColorMatrix.SEPIA_PAPER, backgroundOf(view.getView()));

        view.dispose();
    }

    @Test
    public void setScale_rejectsNonPositiveAndNonFiniteValues() {
        Context plain = new ContextThemeWrapper(
                RuntimeEnvironment.getApplication(),
                android.R.style.Theme_Light_NoTitleBar);
        BinaryMessenger messenger = mock(BinaryMessenger.class);
        FlutterPDFView view = new FlutterPDFView(plain, messenger, 43, Collections.emptyMap());

        for (double bad : new double[] { 0.0, -1.0, Double.NaN, Double.POSITIVE_INFINITY }) {
            Map<String, Object> args = new HashMap<>();
            args.put("scale", bad);
            MethodChannel.Result result = mock(MethodChannel.Result.class);
            view.onMethodCall(new MethodCall("setScale", args), result);
            verify(result).error(eq("INVALID_ARGS"), any(String.class), isNull());
        }

        view.dispose();
    }
}
