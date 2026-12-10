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

/**
 * Regression coverage for Android {@link FlutterPDFView} lifecycle and theming
 * blockers (Material3 wrapper for PdfView, deferred startup open, view detach
 * on dispose, and scale validation).
 */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewLifecycleTest {

    @Test
    public void themedPdfContext_wrapsNonAppCompatContextWithMaterial3() {
        Context plain = new ContextThemeWrapper(
                RuntimeEnvironment.getApplication(),
                android.R.style.Theme_Light_NoTitleBar);

        Context wrapped = FlutterPDFView.themedPdfContext(plain);

        assertNotSame(plain, wrapped);
        TypedArray attrs = wrapped.obtainStyledAttributes(new int[] {
            androidx.appcompat.R.attr.colorPrimary,
            com.google.android.material.R.attr.colorSurfaceContainerHigh,
        });
        try {
            assertTrue("expected AppCompat colorPrimary", attrs.hasValue(0));
            assertTrue("expected Material3 colorSurfaceContainerHigh", attrs.hasValue(1));
        } finally {
            attrs.recycle();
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
        assertEquals(1, container.getChildCount());
        // No synchronous onError before PlatformViewFactory.create() returns.
        verify(messenger, never()).send(
                eq("plugins.endigo.io/pdfview_42"),
                any(ByteBuffer.class),
                nullable(BinaryMessenger.BinaryReply.class));

        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle();
        // Once the looper turns, missing source reports through onError.
        verify(messenger).send(
                eq("plugins.endigo.io/pdfview_42"),
                any(ByteBuffer.class),
                nullable(BinaryMessenger.BinaryReply.class));

        view.dispose();
        assertEquals("dispose must detach PdfView before closing PdfDocument",
                0, container.getChildCount());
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
