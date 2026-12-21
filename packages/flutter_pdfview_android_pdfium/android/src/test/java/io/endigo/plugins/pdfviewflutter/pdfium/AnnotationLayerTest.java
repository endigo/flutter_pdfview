package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.RectF;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.GraphicsMode;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Draws with the real graphics library and looks at the pixels. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
public class AnnotationLayerTest {
    private static final int CYAN = 0xFF00FFFF;

    /** Page 0 starts at (20, 40) and takes 100 x 200 points of 2 pixels; no other page is shown. */
    private final AnnotationLayer layer = new AnnotationLayer(
            RuntimeEnvironment.getApplication(),
            page -> page == 0 ? new PagePlace(new RectF(20, 40, 220, 440), 2f) : null);

    private Bitmap draw(Object annotations) {
        layer.show(annotations);
        layer.layout(0, 0, 300, 500);
        Bitmap bitmap = Bitmap.createBitmap(300, 500, Bitmap.Config.ARGB_8888);
        layer.draw(new Canvas(bitmap));
        return bitmap;
    }

    private static Map<String, Object> highlight(int page, int color, List<?>... rects) {
        Map<String, Object> map = new HashMap<>();
        map.put("type", "highlight");
        map.put("id", "h");
        map.put("page", page);
        // Dart sends colors above 0x7FFFFFFF as a long.
        map.put("color", color & 0xFFFFFFFFL);
        map.put("rects", Arrays.asList(rects));
        return map;
    }

    private static Map<String, Object> marker(double x, double y, double radius) {
        Map<String, Object> map = new HashMap<>();
        map.put("type", "marker");
        map.put("id", "m");
        map.put("page", 0);
        map.put("color", CYAN & 0xFFFFFFFFL);
        map.put("x", x);
        map.put("y", y);
        map.put("radius", radius);
        return map;
    }

    @Test
    public void highlight_coversItsPlaceOnThePage() {
        Bitmap bitmap = draw(Collections.singletonList(
                highlight(0, CYAN, Arrays.asList(10.0, 20.0, 50.0, 30.0))));
        // 20 + 2 * 10 to 20 + 2 * 50, and 40 + 2 * 20 to 40 + 2 * 30.
        assertEquals(CYAN, bitmap.getPixel(40, 80));
        assertEquals(CYAN, bitmap.getPixel(119, 99));
        assertEquals(0, bitmap.getPixel(39, 80));
        assertEquals(0, bitmap.getPixel(40, 79));
        assertEquals(0, bitmap.getPixel(120, 99));
        assertEquals(0, bitmap.getPixel(119, 100));
    }

    @Test
    public void highlight_isNotDarkerWhereItsRectsOverlap() {
        Bitmap bitmap = draw(Collections.singletonList(highlight(0, 0x6600FFFF,
                Arrays.asList(10.0, 20.0, 50.0, 30.0), Arrays.asList(10.0, 25.0, 50.0, 35.0))));
        assertEquals(0x66, Color.alpha(bitmap.getPixel(60, 84)));
        assertEquals(0x66, Color.alpha(bitmap.getPixel(60, 94)));
        assertEquals(0x66, Color.alpha(bitmap.getPixel(60, 106)));
    }

    @Test
    public void marker_isADotWithAWhiteEdge() {
        Bitmap bitmap = draw(Collections.singletonList(marker(50, 100, 10)));
        // The middle is at (120, 240) and the radius is 20 pixels.
        assertEquals(CYAN, bitmap.getPixel(120, 240));
        assertEquals(CYAN, bitmap.getPixel(134, 240));
        assertEquals(Color.WHITE, bitmap.getPixel(138, 240));
        assertEquals(0, bitmap.getPixel(141, 240));
    }

    @Test
    public void marks_stayOnTheirPage() {
        Bitmap bitmap = draw(Arrays.asList(
                highlight(0, CYAN, Arrays.asList(-50.0, 20.0, 150.0, 30.0)),
                highlight(1, CYAN, Arrays.asList(0.0, 50.0, 100.0, 60.0))));
        assertEquals(CYAN, bitmap.getPixel(20, 85));
        assertEquals(CYAN, bitmap.getPixel(219, 85));
        assertEquals(0, bitmap.getPixel(19, 85));
        assertEquals(0, bitmap.getPixel(220, 85));
        assertEquals("a page that is not shown", 0, bitmap.getPixel(100, 150));
    }

    @Test
    public void show_replacesTheMarksAndSkipsWhatItDoesNotKnow() {
        draw(Collections.singletonList(highlight(0, CYAN, Arrays.asList(10.0, 20.0, 50.0, 30.0))));
        Map<String, Object> unknown = marker(20, 25, 5);
        unknown.put("type", "ink");
        Map<String, Object> incomplete = marker(20, 25, 5);
        incomplete.remove("x");
        Bitmap bitmap = draw(Arrays.asList(unknown, incomplete, "nonsense", marker(50, 100, 10)));
        assertEquals(0, bitmap.getPixel(60, 90));
        assertEquals(CYAN, bitmap.getPixel(120, 240));
        assertEquals(0, draw(null).getPixel(120, 240));
    }
}
