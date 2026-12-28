package dev.fpvtest.rnpdf.test;

import android.os.Handler;
import android.os.HandlerThread;
import android.util.Log;
import android.view.FrameMetrics;
import android.view.ViewTreeObserver;
import android.view.Window;
import dev.fpv.pdfview.PdfView;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Locale;

final class WindowTrace implements Window.OnFrameMetricsAvailableListener, ViewTreeObserver.OnDrawListener {
    private final String name;
    private final Window window;
    private final PdfView pdf;
    private final HandlerThread worker = new HandlerThread("FPVRN frames");
    private final ArrayList<Long> times = new ArrayList<>();
    private final ArrayList<Draw> draws = new ArrayList<>();
    private final long start = System.nanoTime();
    private final double from;
    private final double target;
    private int dropped;
    private long motionEnd;
    private long sharp;
    private float firstSpan;
    private float span;

    private static final class Draw {
        final long time;
        final double zoom;
        final float span;

        Draw(long time, double zoom, float span) {
            this.time = time;
            this.zoom = zoom;
            this.span = span;
        }
    }

    WindowTrace(String name, Window window, PdfView pdf, double target) {
        this.name = name;
        this.window = window;
        this.pdf = pdf;
        this.target = target;
        from = pdf.getZoomLevel();
        worker.start();
        window.addOnFrameMetricsAvailableListener(this, new Handler(worker.getLooper()));
        if (target > 0) window.getDecorView().getViewTreeObserver().addOnDrawListener(this);
    }

    @Override public void onFrameMetricsAvailable(Window source, FrameMetrics metrics, int missed) {
        dropped += missed;
        long duration = metrics.getMetric(FrameMetrics.TOTAL_DURATION);
        if (duration >= 0) times.add(duration);
    }

    void fingers(float distance) {
        if (firstSpan == 0) firstSpan = distance;
        span = distance;
    }

    void releasedAfterPinch() {
        if (span > 0) motionEnd = System.nanoTime();
    }

    @Override public void onDraw() {
        long now = System.nanoTime();
        double zoom = pdf.getZoomLevel();
        draws.add(new Draw(now, zoom, span));
        if (Math.abs(zoom - target) < 0.001 && !pdf.isMoving()) {
            if (motionEnd == 0) motionEnd = now;
            if (sharp == 0 && pdf.isSharp()) sharp = now;
        }
    }

    boolean finished() { return sharp != 0; }

    void detach() {
        window.removeOnFrameMetricsAvailableListener(this);
        if (target > 0) window.getDecorView().getViewTreeObserver().removeOnDrawListener(this);
        worker.quitSafely();
    }

    String report() throws InterruptedException {
        worker.join();
        Collections.sort(times);
        if (times.isEmpty()) throw new AssertionError(name + " received no FrameMetrics");
        int slow = 0;
        for (long time : times) if (time > 16_700_000L) slow++;
        String frames = log("frames=%d over16.7ms=%.2f%% p50=%.2fms p90=%.2fms p99=%.2fms missedReports=%d",
            times.size(), slow * 100.0 / times.size(), percentile(0.5), percentile(0.9), percentile(0.99), dropped);
        if (target == 0) return frames;

        double maxError = 0;
        boolean intermediate = false;
        for (Draw draw : draws) {
            log("t=%.2fms zoom=%.6f span=%.2fpx", (draw.time - start) / 1e6, draw.zoom, draw.span);
            if (draw.span > 0) maxError = Math.max(maxError, Math.abs(draw.zoom - from * draw.span / firstSpan));
            if (draw.zoom > Math.min(from, target) + 0.01 && draw.zoom < Math.max(from, target) - 0.01)
                intermediate = true;
        }
        if (sharp == 0) throw new AssertionError(name + " never drew sharp at " + target + "x");
        String latency = log("end=%.2fms sharpAfterEnd=%.2fms maxSpanError=%.6f", (motionEnd - start) / 1e6,
            (sharp - motionEnd) / 1e6, maxError);
        if (!intermediate || maxError > 0.002) throw new AssertionError(name + " discontinuous zoom");
        long first = 0, last = 0;
        int count = 0;
        for (Draw draw : draws) {
            if (draw.time > motionEnd || draw.zoom == from) continue;
            if (first == 0) first = draw.time;
            last = draw.time;
            count++;
        }
        double fps = last > first ? 1e9 * (count - 1) / (last - first) : 0;
        return frames + " " + latency + String.format(Locale.US, " zoomDrawsPerSec=%.2f", fps);
    }

    private double percentile(double fraction) {
        return times.get((int) Math.ceil(times.size() * fraction) - 1) / 1e6;
    }

    private String log(String format, Object... values) {
        String message = name + " " + String.format(Locale.US, format, values);
        Log.i("FPVRN", message);
        return message;
    }
}
