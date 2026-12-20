package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.atLeastOnce;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

import android.os.SystemClock;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.mockito.ArgumentCaptor;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLooper;

import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;

/** What the {@code PdfView} gets to see of the touches on its container. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewTouchTest {

    private final List<Integer> seen = new ArrayList<>();
    private ViewGroup container;

    private FlutterPDFView create(Map<String, Object> params) {
        return create(mock(BinaryMessenger.class), params);
    }

    private FlutterPDFView create(BinaryMessenger messenger, Map<String, Object> params) {
        FlutterPDFView view = new FlutterPDFView(
                RuntimeEnvironment.getApplication(), messenger, 46, params);
        container = (ViewGroup) view.getView();
        container.measure(
                View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(600, View.MeasureSpec.EXACTLY));
        container.layout(0, 0, 400, 600);
        container.getChildAt(0).setOnTouchListener((v, event) -> {
            seen.add(event.getActionMasked());
            return true;
        });
        return view;
    }

    private void doubleTap() {
        seen.clear();
        long start = SystemClock.uptimeMillis();
        touch(start, start, MotionEvent.ACTION_DOWN);
        touch(start, start + 40, MotionEvent.ACTION_UP);
        touch(start + 120, start + 120, MotionEvent.ACTION_DOWN);
        touch(start + 120, start + 160, MotionEvent.ACTION_UP);
    }

    private void touch(long down, long time, int action) {
        MotionEvent event = MotionEvent.obtain(down, time, action, 200f, 300f, 0);
        container.dispatchTouchEvent(event);
        event.recycle();
    }

    @Test
    public void tapWithoutAPage_reportsOnlyTheTap() {
        BinaryMessenger messenger = mock(BinaryMessenger.class);
        FlutterPDFView view = create(messenger, new HashMap<>());
        long start = SystemClock.uptimeMillis();
        touch(start, start, MotionEvent.ACTION_DOWN);
        touch(start, start + 40, MotionEvent.ACTION_UP);
        ShadowLooper.idleMainLooper(1, TimeUnit.SECONDS);
        ArgumentCaptor<ByteBuffer> sent = ArgumentCaptor.forClass(ByteBuffer.class);
        verify(messenger, atLeastOnce()).send(anyString(), sent.capture(), any());
        List<String> taps = new ArrayList<>();
        for (ByteBuffer message : sent.getAllValues()) {
            message.flip();
            String method = StandardMethodCodec.INSTANCE.decodeMethodCall(message).method;
            if (method.endsWith("Tap")) taps.add(method);
        }
        assertEquals(Arrays.asList("onTap"), taps);
        view.dispose();
    }

    private static final List<Integer> TWO_TAPS = Arrays.asList(
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP,
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP);

    @Test
    public void doubleTap_reachesThePdfViewByDefault() {
        FlutterPDFView view = create(new HashMap<>());
        doubleTap();
        assertEquals(TWO_TAPS, seen);
        view.dispose();
    }

    @Test
    public void enableDoubleTapFalse_endsTheFirstTapBeforeTheSecond() {
        Map<String, Object> params = new HashMap<>();
        params.put("enableDoubleTap", false);
        FlutterPDFView view = create(params);
        doubleTap();
        assertEquals(
                Arrays.asList(
                        MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP,
                        MotionEvent.ACTION_CANCEL,
                        MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP),
                seen);

        Map<String, Object> settings = new HashMap<>();
        settings.put("enableDoubleTap", true);
        view.onMethodCall(new MethodCall("updateSettings", settings), mock(MethodChannel.Result.class));
        SystemClock.sleep(1000);
        doubleTap();
        assertEquals(TWO_TAPS, seen);
        view.dispose();
    }
}
