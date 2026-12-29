package dev.fpvtest.rnpdf.test;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Rect;
import android.hardware.HardwareBuffer;
import android.os.Build;
import android.os.Bundle;
import android.os.Debug;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.util.Log;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.PixelCopy;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.widget.TextView;
import com.facebook.react.uimanager.ThemedReactContext;
import com.facebook.react.views.text.PreparedLayoutTextView;
import dev.fpv.pdfview.Document;
import dev.fpv.pdfview.Engine;
import dev.fpv.pdfview.Frame;
import dev.fpv.pdfview.PageSize;
import dev.fpv.pdfview.PdfFailure;
import dev.fpv.pdfview.PdfSource;
import dev.fpv.pdfview.PdfView;
import dev.fpv.pdfview.PdfViewManager;
import dev.fpvtest.rnpdf.MainActivity;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.security.MessageDigest;
import java.util.Collections;
import java.util.concurrent.Callable;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import static android.os.SystemClock.sleep;
import static android.os.SystemClock.uptimeMillis;

public final class ReaderInstrumentation extends Instrumentation {
    private static final String TAG = "FPVRN";
    private Activity activity;
    private Rect paper;
    private float density;
    private long downTime;
    private WindowTrace trace;
    private boolean memory;
    private long launch;

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        memory = args != null && "1".equals(args.getString("memory"));
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        int code = Activity.RESULT_CANCELED;
        try {
            check("dev.fpvtest.rnpdf".equals(getTargetContext().getPackageName()), "Unexpected target");
            check(Build.VERSION.SDK_INT >= 26, "Window capture needs Android 8+");
            launch = uptimeMillis();
            activity = startActivitySync(new Intent(getTargetContext(), MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK));
            ui(() -> {
                activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                return null;
            });
            density = activity.getResources().getDisplayMetrics().density;
            if (memory) memoryRun(); else exercise();
            result.putString(REPORT_KEY_STREAMRESULT, "FPVRN PASS\n");
            Log.i(TAG, "PASS");
            code = Activity.RESULT_OK;
        } catch (Throwable error) {
            Log.e(TAG, "FAIL", error);
            result.putString(REPORT_KEY_STREAMRESULT, "FPVRN FAIL\n" + Log.getStackTraceString(error));
        } finally {
            if (activity != null) runOnMainSync(activity::finish);
            finish(code, result);
        }
    }

    private void memoryRun() throws Exception {
        ready("1 / 3");
        metric("launchToSharpMs=" + (uptimeMillis() - launch) + " readerPx=" + paper.width() + "x" + paper.height());
        checkpoint("text");
        long start = uptimeMillis();
        press("tab-Guide");
        ready("1 / 36");
        metric("guideToSharpMs=" + (uptimeMillis() - start));
        checkpoint("guide");
        start = uptimeMillis();
        press("action-Next");
        ready("2 / 36");
        metric("nextToSharpMs=" + (uptimeMillis() - start));
        checkpoint("next");
        measure("3x", 3, () -> press("action-3×"));
        checkpoint("zoom");
        measure("1x", 1, () -> press("action-1×"));
        float span = paper.width() * 0.4f;
        measure("spread", 2, () -> pinch(span, span * 2));
        measure("close", 1, () -> pinch(span * 2, span));

        int peak = 0;
        Debug.MemoryInfo info = new Debug.MemoryInfo();
        for (int page = 3; page <= 14; page++) {
            press("action-Next");
            ready(page + " / 36");
            Debug.getMemoryInfo(info);
            peak = Math.max(peak, info.getTotalPss());
        }
        metric("maxSharpPagePssKiB=" + peak);
        checkpoint("read");
        ui(() -> { pdf().setVisibility(View.INVISIBLE); return null; });
        checkpoint("hidden");
        ui(() -> { pdf().setVisibility(View.VISIBLE); return null; });
        ready("14 / 36");
        checkpoint("restored");
        press("tab-More");
        await("reader removed", () -> pdf() == null && find("demo-Links") != null);
        checkpoint("closed");
        press("tab-Guide");
        ready("1 / 36");
        checkpoint("reopened");
        // Keep PixelCopy's allocation out of all the memory samples.
        pixels("fit");
        measure("3x-again", 3, () -> press("action-3×"));
        pixels("zoom");
        resetZoom();
        checkSoftwareSnapshot();
        retryBase64Source();
    }

    private void checkSoftwareSnapshot() throws Exception {
        Bitmap image = Bitmap.createBitmap(paper.width(), paper.height(), Bitmap.Config.ARGB_8888);
        try {
            ui(() -> { pdf().draw(new Canvas(image)); return null; });
            for (int y = 0; y < image.getHeight() / 2; y += 8) {
                for (int x = 0; x < image.getWidth(); x += 8) {
                    int pixel = image.getPixel(x, y);
                    if (Color.alpha(pixel) == 255 && Color.red(pixel) < 192) return;
                }
            }
            throw new AssertionError("Software snapshot of Guide is blank");
        } finally {
            image.recycle();
        }
    }

    private void retryBase64Source() throws Exception {
        ByteArrayOutputStream pdf = new ByteArrayOutputStream();
        try (InputStream in = getTargetContext().getAssets().open("demo-protected.pdf")) {
            byte[] buffer = new byte[4096];
            int n;
            while ((n = in.read(buffer)) != -1) pdf.write(buffer, 0, n);
        }
        String data = "data:application/pdf;base64," + Base64.encodeToString(pdf.toByteArray(), Base64.NO_WRAP);
        String json = new org.json.JSONObject().put("kind", "raw").put("uri", data).toString();
        try (PdfSource source = new PdfSource(getTargetContext(), json, (n, total, status) -> kotlin.Unit.INSTANCE)) {
            try (Document ignored = source.open("wrong")) {
                throw new AssertionError("Wrong password opened a PDF");
            } catch (Exception error) {
                check(error instanceof PdfFailure && "passwordIncorrect".equals(((PdfFailure) error).getCode()),
                    "Expected password error, got " + error);
            }
            try (Document document = source.open("hunter2")) {
                check(document.getPages().size() == 2, "Failed to reopen base64 snapshot");
                if (Build.VERSION.SDK_INT >= 29) checkHardwareTiles(document);
                org.json.JSONObject result = new org.json.JSONObject(document.query("image", 0, 306));
                String uri = result.getString("uri");
                String prefix = "data:image/png;base64,";
                check(uri.startsWith(prefix), "Expected a PNG data URI");
                byte[] bytes = Base64.decode(uri.substring(prefix.length()), Base64.NO_WRAP);
                Bitmap image = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                check(image != null && image.getWidth() == 306 && image.getHeight() == result.getInt("height"),
                    "Invalid thumbnail");
                image.recycle();
            }
        }
    }

    @androidx.annotation.RequiresApi(29)
    private void checkHardwareTiles(Document document) {
        long usage = HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE | HardwareBuffer.USAGE_CPU_READ_OFTEN |
            HardwareBuffer.USAGE_CPU_WRITE_OFTEN;
        int width = 307;
        int height = 397;
        if (!HardwareBuffer.isSupported(width, height, HardwareBuffer.RGBA_8888, 1, usage)) return;
        for (boolean dark : new boolean[]{false, true}) {
            Bitmap expected = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
            int doc = document.getHandle();
            check(Engine.INSTANCE.render(doc, 0, 0.5f, 0, 0, 1, dark, expected) == 0, "Software render failed");
            Bitmap hardware;
            try (HardwareBuffer buffer = HardwareBuffer.create(width, height, HardwareBuffer.RGBA_8888, 1, usage)) {
                check(Engine.INSTANCE.renderHardware(doc, 0, 0.5f, 0, 0, 1, dark, buffer) == 0, "Hardware render failed");
                hardware = Bitmap.wrapHardwareBuffer(buffer, null);
            }
            check(hardware != null, "Hardware bitmap was not wrapped");
            Bitmap readback = hardware.copy(Bitmap.Config.ARGB_8888, false);
            check(readback != null && expected.sameAs(readback), "Hardware bitmap pixels differ");
            readback.recycle();
            hardware.recycle();
            expected.recycle();
        }
    }

    private void metric(String value) {
        Bundle data = new Bundle();
        data.putString("metric", value);
        sendStatus(1, data);
    }

    private void checkpoint(String name) {
        sleep(2000);
        CountDownLatch sampled = new CountDownLatch(1);
        BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) { sampled.countDown(); }
        };
        IntentFilter filter = new IntentFilter("dev.fpvtest.SAMPLED." + name);
        if (Build.VERSION.SDK_INT >= 33) {
            getTargetContext().registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED);
        } else {
            getTargetContext().registerReceiver(receiver, filter);
        }
        try {
            Bundle data = new Bundle();
            data.putString("step", name);
            sendStatus(1, data);
            check(sampled.await(30, TimeUnit.SECONDS), "No sample acknowledged at " + name);
        } catch (InterruptedException error) {
            throw new AssertionError(error);
        } finally {
            getTargetContext().unregisterReceiver(receiver);
        }
    }

    private void pixels(String name) throws Exception {
        sleep(300);
        CompletableFuture<Integer> copied = new CompletableFuture<>();
        Bitmap image = Bitmap.createBitmap(paper.width(), paper.height(), Bitmap.Config.ARGB_8888);
        runOnMainSync(() -> PixelCopy.request(activity.getWindow(), new Rect(paper), image,
            copied::complete, new Handler(Looper.getMainLooper())));
        check(copied.get(5, TimeUnit.SECONDS) == PixelCopy.SUCCESS, "PixelCopy failed");
        try {
            MessageDigest hash = MessageDigest.getInstance("SHA-256");
            ByteBuffer row = ByteBuffer.allocate(4 * image.getWidth());
            int[] colors = new int[image.getWidth()];
            for (int y = 0; y < image.getHeight(); y++) {
                image.getPixels(colors, 0, colors.length, 0, y, colors.length, 1);
                row.asIntBuffer().put(colors);
                hash.update(row.array());
            }
            metric(name + "ArgbSha256=" + Base64.encodeToString(hash.digest(), Base64.NO_WRAP));
        } finally {
            image.recycle();
        }
    }

    private void exercise() throws Exception {
        ready("1 / 3");
        ui(() -> { checkRetainedMarks(); return null; });
        check(ui(() -> pdf().getScrollPosition()) == 0, "Text opened below the top");
        float px = paper.width() / 612f;
        tap(paper.left + 90 * px, paper.top + 63 * px);
        await("tap at (90, 63) pt", () -> text("hint").endsWith(" pt"));
        String hit = ui(() -> text("hint"));
        Matcher point = Pattern.compile("Page 1 +· +([0-9.]+), ([0-9.]+) pt").matcher(hit);
        check(point.matches() && Math.abs(Double.parseDouble(point.group(1)) - 90) < 1 &&
            Math.abs(Double.parseDouble(point.group(2)) - 63) < 1, hit);
        Log.i(TAG, hit);
        float gap = paper.top + 792 * px + 6 * density;
        check(gap < paper.bottom, "Use portrait so the first gap is visible");
        tap(paper.exactCenterX(), gap);
        sleep(ViewConfiguration.getDoubleTapTimeout() + 250);
        check(hit.equals(ui(() -> text("hint"))), "Gap emitted coordinates");
        press("action-Next");
        ready("2 / 3");
        press("action-Prev");
        ready("1 / 3");
        Log.i(TAG, "Gap, Next and Prev passed");

        press("tab-Guide");
        ready("1 / 36");
        measure("3x", 3, () -> press("action-3×"));
        screenshot("3x");
        measure("1x", 1, () -> press("action-1×"));
        float start = paper.width() * 0.44f;
        measure("slow-spread", 2, () -> pinch(start, 2 * start));
        measure("slow-close", 1, () -> pinch(2 * start, start));
        measure("pinch-60dp", 2.3, () -> pinch(60 * density, 138 * density));
        screenshot("pinch");
        resetZoom();
        String hint = ui(() -> text("hint"));
        measure("double-tap", 2.5, () -> {
            float x = paper.left + paper.width() * 0.41f;
            float y = paper.top + paper.height() * 0.36f;
            tap(x, y);
            sleep(85);
            tap(x, y);
        });
        sleep(ViewConfiguration.getDoubleTapTimeout());
        check(hint.equals(ui(() -> text("hint"))), "Double tap emitted a single tap");
        resetZoom();
        pss("before");
        measure("flings", 0, () -> {
            flings(true);
            await("Guide moved down", () -> !pdf().isMoving() && pdf().getScrollPosition() > paper.height()
                && !"1 / 36".equals(text("count")));
            double far = ui(() -> pdf().getScrollPosition());
            Log.i(TAG, "14 down: " + ui(() -> text("count")) + " y=" + far);
            flings(false);
            await("Guide moved back", () -> !pdf().isMoving() && pdf().getScrollPosition() < far);
            Log.i(TAG, "14 back: " + ui(() -> text("count")) + " y=" + ui(() -> pdf().getScrollPosition()));
        });
        pss("after");
        ready("1 / 36");
        screenshot("flings");
        for (int i = 0; i < 11; i++) {
            press(i % 2 == 0 ? "tab-Text" : "tab-Guide");
            sleep(45);
        }
        ready("1 / 3");
        press("tab-Online");
        ready("1 / 6");
        Log.i(TAG, "Rapid switching and Online passed");
    }

    private void checkRetainedMarks() {
        PdfViewManager manager = new PdfViewManager();
        PdfView reader = new PdfView((ThemedReactContext) pdf().getContext());
        Bitmap pixels = Bitmap.createBitmap(200, 200, Bitmap.Config.ARGB_8888);
        Frame frame = new Frame(0, new PageSize(200, 200), 0, 0, 1);
        try {
            manager.setHighlights(reader, "[[0,0,10,10,40,40]]");
            manager.setHandles(reader, "{\"page\":0,\"rects\":[[70,100,150,130]],\"copy\":false}");
            manager.setSource(reader, pdf().getSource());
            for (int version = 1; version <= 3; version++) {
                if (version == 3) manager.setSource(reader, "{\"kind\":\"raw\",\"uri\":\"asset:///demo.pdf\"}");
                manager.setSourceVersion(reader, version);
                reader.applyProps();
                pixels.eraseColor(Color.TRANSPARENT);
                reader.getMarks().draw(new Canvas(pixels), Collections.singletonList(frame), 200, 200);
                boolean highlighted = Color.alpha(pixels.getPixel(25, 25)) != 0;
                boolean selected = "start".equals(reader.getMarks().hit(70, 100 - 5 * density));
                check(highlighted == (version < 3) && selected == (version < 3), "Text marks at open " + version);
            }
        } finally {
            reader.dispose();
            pixels.recycle();
        }
    }

    private void resetZoom() throws Exception {
        press("action-1×");
        await("return to 1x", () -> pdf().getZoomLevel() == 1 && pdf().isSharp());
    }

    private void ready(String count) throws Exception {
        await(count, () -> {
            check(find("error") == null, text("error"));
            return count.equals(text("count")) && pdf() != null && pdf().isSharp() && activity.hasWindowFocus();
        });
        paper = bounds("pdf");
        Log.i(TAG, count + " reader=" + paper);
    }

    private void measure(String name, double target, Action action) throws Exception {
        trace = ui(() -> new WindowTrace(name, activity.getWindow(), pdf(), target));
        try {
            action.run();
            if (target > 0) await(name + " sharp", trace::finished);
            sleep(100);
        } finally {
            runOnMainSync(trace::detach);
            String summary = trace.report();
            if (memory) metric(summary);
            trace = null;
        }
    }

    private void press(String id) throws Exception {
        Rect bounds = bounds(id);
        tap(bounds.exactCenterX(), bounds.exactCenterY());
    }

    private void tap(float x, float y) throws Exception {
        send(MotionEvent.ACTION_DOWN, x, y, 0);
        sleep(45);
        send(MotionEvent.ACTION_UP, x, y, 0);
    }

    private void pinch(float start, float end) throws Exception {
        float x = paper.exactCenterX(), y = paper.top + paper.height() * 0.40f;
        send(MotionEvent.ACTION_DOWN, x - start / 2, y, 0);
        send(MotionEvent.ACTION_POINTER_DOWN | (1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT), x, y, start);
        long begin = uptimeMillis();
        float t;
        do {
            sleep(8);
            t = Math.min(1, (uptimeMillis() - begin) / 1500f);
            send(MotionEvent.ACTION_MOVE, x, y, start + (end - start) * t);
        } while (t < 1);
        send(MotionEvent.ACTION_POINTER_UP | (1 << MotionEvent.ACTION_POINTER_INDEX_SHIFT), x, y, end);
        send(MotionEvent.ACTION_UP, x - end / 2, y, 0);
    }

    private void flings(boolean forward) throws Exception {
        float x = paper.exactCenterX(), dy = paper.height() * (forward ? -0.68f : 0.68f);
        float y = paper.exactCenterY() - dy / 2;
        boolean coasted = false;
        for (int swipe = 0; swipe < 14; swipe++) {
            send(MotionEvent.ACTION_DOWN, x, y, 0);
            for (int i = 1; i <= 9; i++) {
                sleep(10);
                send(MotionEvent.ACTION_MOVE, x, y + dy * i / 9, 0);
            }
            send(MotionEvent.ACTION_UP, x, y + dy, 0);
            sleep(60);
            coasted |= ui(() -> pdf().isMoving());
            sleep(420);
        }
        check(coasted, "No inertial scroll after release");
    }

    private void send(int action, float x, float y, float span) throws Exception {
        ui(() -> {
            int n = span > 0 ? 2 : 1;
            MotionEvent.PointerProperties[] ids = new MotionEvent.PointerProperties[n];
            MotionEvent.PointerCoords[] points = new MotionEvent.PointerCoords[n];
            for (int i = 0; i < n; i++) {
                ids[i] = new MotionEvent.PointerProperties();
                ids[i].id = i;
                ids[i].toolType = MotionEvent.TOOL_TYPE_FINGER;
                points[i] = new MotionEvent.PointerCoords();
                points[i].x = x + (i == 0 ? -span : span) / 2;
                points[i].y = y;
                points[i].pressure = 1;
                points[i].size = 1;
            }
            long now = uptimeMillis();
            if (action == MotionEvent.ACTION_DOWN) downTime = now;
            MotionEvent event = MotionEvent.obtain(downTime, now, action, n, ids, points,
                0, 0, 1, 1, 0, 0, InputDevice.SOURCE_TOUCHSCREEN, 0);
            try {
                if (n == 2) trace.fingers(span);
                activity.dispatchTouchEvent(event);
                if (action == MotionEvent.ACTION_UP && trace != null) trace.releasedAfterPinch();
            } finally {
                event.recycle();
            }
            return null;
        });
    }

    private void screenshot(String name) throws Exception {
        CompletableFuture<Integer> copied = new CompletableFuture<>();
        Bitmap image = ui(() -> {
            View root = activity.getWindow().getDecorView();
            Bitmap bitmap = Bitmap.createBitmap(root.getWidth(), root.getHeight(), Bitmap.Config.ARGB_8888);
            PixelCopy.request(activity.getWindow(), bitmap, copied::complete, new Handler(Looper.getMainLooper()));
            return bitmap;
        });
        try {
            check(copied.get(5, TimeUnit.SECONDS) == PixelCopy.SUCCESS, "Window copy failed");
            File dir = getTargetContext().getExternalFilesDir(null);
            check(dir != null, "External files unavailable");
            File path = new File(dir, "fpvrn-" + name + ".png");
            try (FileOutputStream out = new FileOutputStream(path)) {
                check(image.compress(Bitmap.CompressFormat.PNG, 100, out), "PNG write failed");
            }
            Log.i(TAG, path.toString());
            int margin = Math.round(4 * density);
            check(image.getPixel(paper.centerX(), paper.top - margin) != Color.WHITE &&
                image.getPixel(paper.centerX(), paper.bottom + margin) != Color.WHITE,
                "White PDF crosses the reader bounds in " + name);
        } finally {
            image.recycle();
        }
    }

    private static void pss(String phase) {
        Debug.MemoryInfo info = new Debug.MemoryInfo();
        Debug.getMemoryInfo(info);
        Log.i(TAG, "flings " + phase + " totalPssKiB=" + info.getTotalPss());
    }

    private View find(String id) { return activity.getWindow().getDecorView().findViewWithTag(id); }
    private PdfView pdf() { return (PdfView) find("pdf"); }

    private String text(String id) {
        View label = find(id);
        if (label == null) return "";
        CharSequence text = label instanceof TextView ? ((TextView) label).getText()
            : ((PreparedLayoutTextView) label).getText();
        return text == null ? "" : text.toString();
    }

    private Rect bounds(String id) throws Exception {
        return ui(() -> {
            View view = find(id);
            check(view != null && view.isShown() && view.getWidth() > 0, "Missing " + id);
            int[] xy = new int[2];
            view.getLocationInWindow(xy);
            return new Rect(xy[0], xy[1], xy[0] + view.getWidth(), xy[1] + view.getHeight());
        });
    }

    private <T> T ui(Callable<T> work) throws Exception {
        FutureTask<T> task = new FutureTask<>(work);
        runOnMainSync(task);
        return task.get();
    }

    private void await(String label, Callable<Boolean> condition) throws Exception {
        long deadline = uptimeMillis() + (label.equals("1 / 6") ? 50_000 : 15_000);
        while (uptimeMillis() < deadline) {
            if (ui(condition)) return;
            sleep(20);
        }
        throw new AssertionError("Timed out: " + label + ", count=" + ui(() -> text("count")) +
            ", hint=" + ui(() -> text("hint")) + ", error=" + ui(() -> text("error")));
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    private interface Action { void run() throws Exception; }
}
