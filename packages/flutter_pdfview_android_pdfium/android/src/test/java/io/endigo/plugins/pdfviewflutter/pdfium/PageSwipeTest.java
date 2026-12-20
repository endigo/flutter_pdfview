package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.Context;
import android.view.MotionEvent;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;

import kotlin.Unit;

/** Which swipes turn a page, and what is left for AndroidPdfViewer to see. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class PageSwipeTest {

    private final Context context = RuntimeEnvironment.getApplication();
    private final List<Integer> turns = new ArrayList<>();
    private final List<String> seen = new ArrayList<>();
    private boolean active = true;
    private final PageSwipe swipe = new PageSwipe(context, () -> active, (direction) -> {
        turns.add(direction);
        return Unit.INSTANCE;
    });

    /** Drags by steps of (dx, dy), {@code interval} milliseconds apart. */
    private void drag(float dx, float dy, int steps, long interval) {
        seen.clear();
        turns.clear();
        for (int i = 0; i <= steps + 1; i++) {
            int action = i == 0 ? MotionEvent.ACTION_DOWN
                    : i > steps ? MotionEvent.ACTION_UP : MotionEvent.ACTION_MOVE;
            int moved = Math.min(i, steps);
            MotionEvent event = MotionEvent.obtain(
                    1000, 1000 + i * interval, action, 500 + dx * moved, 500 + dy * moved, 0);
            assertTrue(swipe.onTouchEvent(event, (e) -> {
                seen.add(MotionEvent.actionToString(e.getActionMasked()).replace("ACTION_", "")
                        + " " + Math.round(e.getX()));
                return true;
            }));
            event.recycle();
        }
    }

    @Test
    public void swipe_turnsOnePageAndIsKeptFromTheView() {
        drag(-40, 0, 10, 16);
        assertEquals(Collections.singletonList(1), turns);
        assertEquals(Arrays.asList("DOWN 500", "CANCEL 460"), seen);

        drag(40, 5, 10, 16);
        assertEquals(Collections.singletonList(-1), turns);
    }

    @Test
    public void slowShortDrag_doesNotTurn() {
        drag(-1, 0, 30, 100);
        assertEquals(Collections.emptyList(), turns);
    }

    @Test
    public void verticalDrag_scrollsWithoutMovingSideways() {
        drag(-10, 40, 3, 16);
        assertEquals(Collections.emptyList(), turns);
        assertEquals(Arrays.asList("DOWN 500", "MOVE 500", "MOVE 500", "MOVE 500", "UP 500"), seen);
    }

    @Test
    public void inactive_leavesTheGestureToTheView() {
        active = false;
        drag(-40, 0, 2, 16);
        assertEquals(Collections.emptyList(), turns);
        assertEquals(Arrays.asList("DOWN 500", "MOVE 460", "MOVE 420", "UP 420"), seen);
    }
}
