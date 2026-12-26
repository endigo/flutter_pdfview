package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/**
 * Pure-JVM coverage for {@link ViewportMath}: the conversions that keep the
 * Dart API's relative scale (1 = fitted) meaningful on top of androidx.pdf's
 * absolute zoom (1 = one pixel per PDF point), and the search navigation.
 */
public class ViewportMathTest {

    private static final float EPS = 0.0001f;

    // ------------------------------------------------------------ fitZoom

    @Test
    public void fitZoom_width_usesWidestPage() {
        // 1080 px view, widest page 540 pt -> 2 px per point.
        assertEquals(2f, ViewportMath.fitZoom(FitPolicy.WIDTH, 1080, 1920, 540f, 800f), EPS);
    }

    @Test
    public void fitZoom_height_usesTallestPage() {
        assertEquals(2.4f, ViewportMath.fitZoom(FitPolicy.HEIGHT, 1080, 1920, 540f, 800f), EPS);
    }

    @Test
    public void fitZoom_both_isTheSmallerOfTheTwo() {
        // Landscape page in a portrait view: width is the constraint.
        assertEquals(1f, ViewportMath.fitZoom(FitPolicy.BOTH, 1080, 1920, 1080f, 600f), EPS);
        // Very tall page: height is the constraint.
        assertEquals(0.5f, ViewportMath.fitZoom(FitPolicy.BOTH, 1080, 1920, 500f, 3840f), EPS);
    }

    @Test
    public void fitZoom_unmeasured_isZero() {
        assertEquals(0f, ViewportMath.fitZoom(FitPolicy.WIDTH, 0, 1920, 540f, 800f), EPS);
        assertEquals(0f, ViewportMath.fitZoom(FitPolicy.WIDTH, 1080, 1920, 0f, 800f), EPS);
    }

    // ------------------------------------------------------------ page mode

    @Test
    public void topInside_keepsHalfOfThePageOrTheView() {
        assertEquals(100f, ViewportMath.topInside(100f, 600f, 300f), EPS);
        // Above the page, as for a last page that cannot reach the top.
        assertEquals(0f, ViewportMath.topInside(-200f, 600f, 300f), EPS);
        assertEquals(450f, ViewportMath.topInside(590f, 600f, 300f), EPS);
        assertEquals(300f, ViewportMath.topInside(590f, 600f, 2000f), EPS);
    }

    // ------------------------------------------------------------ scale conversion

    @Test
    public void relativeScale_roundTrips() {
        float fit = 2.5f;
        for (float scale : new float[] {0.5f, 1f, 1.75f, 4f}) {
            float zoom = ViewportMath.toViewZoom(scale, fit);
            assertEquals(scale, ViewportMath.toRelativeScale(zoom, fit), EPS);
        }
    }

    @Test
    public void relativeScale_beforeFirstFit_isOne() {
        assertEquals(1f, ViewportMath.toRelativeScale(3f, 0f), EPS);
        assertEquals(1f, ViewportMath.toRelativeScale(0f, 2f), EPS);
    }

    // ------------------------------------------------------------ current page

    @Test
    public void mostVisiblePage_picksLargestVisibleArea() {
        // Page 3 shows 100 px at the top, page 4 the remaining 900 px.
        int page = ViewportMath.mostVisiblePage(
                new int[] {3, 4},
                new float[] {-500f, 100f},
                new float[] {100f, 1600f},
                1000f,
                3);
        assertEquals(4, page);
    }

    @Test
    public void mostVisiblePage_tie_goesToEarlierPage() {
        int page = ViewportMath.mostVisiblePage(
                new int[] {0, 1},
                new float[] {-500f, 500f},
                new float[] {500f, 1500f},
                1000f,
                0);
        assertEquals(0, page);
    }

    @Test
    public void mostVisiblePage_nothingVisible_returnsFallback() {
        assertEquals(7, ViewportMath.mostVisiblePage(
                new int[0], new float[0], new float[0], 1000f, 7));
    }

    // ------------------------------------------------------------ two pages

    @Test
    public void pagesPerRow_followsTheMode() {
        assertEquals(1, ViewportMath.pagesPerRow(PageMode.SINGLE, 5, 4000, 2f));
        assertEquals(2, ViewportMath.pagesPerRow(PageMode.DOUBLE, 5, 100, 2f));
        // 600 dp at density 2 is 1200 pixels.
        assertEquals(1, ViewportMath.pagesPerRow(PageMode.AUTO, 5, 1199, 2f));
        assertEquals(2, ViewportMath.pagesPerRow(PageMode.AUTO, 5, 1200, 2f));
    }

    @Test
    public void pagesPerRow_onePage_isOne() {
        assertEquals(1, ViewportMath.pagesPerRow(PageMode.DOUBLE, 1, 4000, 2f));
    }

    @Test
    public void rowWidth_isTheWidestPageOfEachColumnAndTheGap() {
        float[] widths = {400f, 300f, 200f, 500f, 450f};
        assertEquals(500f, ViewportMath.rowWidth(widths, 1, 8f), EPS);
        assertEquals(450f + 8f + 500f, ViewportMath.rowWidth(widths, 2, 8f), EPS);
        assertEquals(0f, ViewportMath.rowWidth(new float[0], 1, 8f), EPS);
    }

    @Test
    public void pageTop_isBelowTheTallestPageOfEachRowBefore() {
        float[] heights = {500f, 600f, 700f, 400f, 300f};
        assertEquals(0f, ViewportMath.pageTop(0, heights, 1, 8f), EPS);
        assertEquals(500f + 8f + 600f + 8f, ViewportMath.pageTop(2, heights, 1, 8f), EPS);
        assertEquals(0f, ViewportMath.pageTop(1, heights, 2, 8f), EPS);
        assertEquals(600f + 8f, ViewportMath.pageTop(3, heights, 2, 8f), EPS);
        assertEquals(600f + 8f + 700f + 8f, ViewportMath.pageTop(4, heights, 2, 8f), EPS);
    }

    @Test
    public void pageLeft_centersPagesAndMovesNarrowOnesWithTheView() {
        float[] widths = {400f, 200f};
        assertEquals(50f, ViewportMath.pageLeft(0, widths, 1, 8f, 0f, 500f), EPS);
        assertEquals(150f, ViewportMath.pageLeft(1, widths, 1, 8f, 100f, 300f), EPS);
        assertEquals(100f, ViewportMath.pageLeft(1, widths, 1, 8f, 150f, 100f), EPS);
        assertEquals(6f, ViewportMath.pageLeft(0, widths, 2, 8f, 0f, 620f), EPS);
        assertEquals(6f + 408f, ViewportMath.pageLeft(1, widths, 2, 8f, 0f, 620f), EPS);
    }

    /** Rows of 400 px with gaps of 8 px, scrolled by `offset` in a 1000 px view. */
    private static int currentPageOfPairs(float offset, Integer pinned) {
        int[] pages = {0, 1, 2, 3, 4, 5, 6};
        float[] tops = new float[pages.length];
        float[] bottoms = new float[pages.length];
        for (int i = 0; i < pages.length; i++) {
            tops[i] = (pages[i] / 2) * 408f - offset;
            bottoms[i] = tops[i] + 400f;
        }
        return ViewportMath.currentPageOfPairs(pages, tops, bottoms, 1000f, 0, pinned);
    }

    @Test
    public void currentPageOfPairs_isTheFirstOfTheMostVisiblePair() {
        assertEquals(0, currentPageOfPairs(0f, null));
        assertEquals(2, currentPageOfPairs(200f, null));
        assertEquals(4, currentPageOfPairs(600f, null));
    }

    @Test
    public void currentPageOfPairs_keepsThePinnedPageWhileItsPairIsShown() {
        assertEquals(1, currentPageOfPairs(0f, 1));
        // Another pair comes first, but all of the pinned one is visible.
        assertEquals(3, currentPageOfPairs(0f, 3));
        // Scrolled away from the pinned pair.
        assertEquals(2, currentPageOfPairs(200f, 1));
        assertEquals(4, currentPageOfPairs(600f, 3));
    }

    @Test
    public void scrollAfterZoom_keepsTheMiddle() {
        // 100 px scrolled in a view of 200 px: the middle is at 200 px, then at 500.
        assertEquals(400, ViewportMath.scrollAfterZoom(100, 200, 2.5f));
        assertEquals(100, ViewportMath.scrollAfterZoom(400, 200, 1 / 2.5f));
        assertEquals(7, ViewportMath.scrollAfterZoom(7, 200, 1f));
    }

    @Test
    public void mostVisiblePage_ignoresRoundingInATie() {
        // Positions from a phone: both rows are 602.19 px tall.
        int[] pages = {0, 1, 2, 3};
        float[] tops = {174f, 174f, 798.27f, 798.27f};
        float[] bottoms = {776.18976f, 776.18976f, 1400.4598f, 1400.4598f};
        assertEquals(0, ViewportMath.mostVisiblePage(pages, tops, bottoms, 2200f, 0));
    }

    /** The rows of {@link #currentPageOfPairs}, in a document of 7 pages. */
    private static boolean jumpArrived(int target, float offset) {
        int[] pages = {0, 1, 2, 3, 4, 5, 6};
        float[] tops = new float[pages.length];
        float[] bottoms = new float[pages.length];
        for (int i = 0; i < pages.length; i++) {
            tops[i] = (pages[i] / 2) * 408f - offset;
            bottoms[i] = tops[i] + 400f;
        }
        return ViewportMath.jumpArrived(target, 2, 7, pages, tops, bottoms, 700f);
    }

    @Test
    public void jumpArrived_waitsWhileTheTargetOnlyShowsBelow() {
        // The row of pages 2 and 3 starts at 408 of 700 px.
        assertFalse(jumpArrived(3, 0f));
        assertFalse(jumpArrived(6, 0f));
        assertTrue(jumpArrived(3, 408f));
        assertTrue(jumpArrived(1, 0f));
    }

    @Test
    public void jumpArrived_atTheEndOfTheDocument() {
        // The last row ends at 1624, so it cannot get to the top.
        assertTrue(jumpArrived(6, 924f));
    }

    // ------------------------------------------------------------ text layer availability

    @Test
    public void textLayerAvailable_android15_always() {
        assertTrue(ViewportMath.textLayerAvailable(35, 0));
        assertTrue(ViewportMath.textLayerAvailable(36, 0));
    }

    @Test
    public void textLayerAvailable_android11to14_needsExtension13() {
        assertTrue(ViewportMath.textLayerAvailable(31, 13));
        assertTrue(ViewportMath.textLayerAvailable(30, 15));
        assertFalse(ViewportMath.textLayerAvailable(34, 12));
    }

    @Test
    public void textLayerAvailable_android9and10_never() {
        // The emulator found androidx.pdf's Android 9 backport renders but
        // throws on search.
        assertFalse(ViewportMath.textLayerAvailable(28, 0));
        assertFalse(ViewportMath.textLayerAvailable(29, 0));
    }

    // ------------------------------------------------------------ match navigation

    @Test
    public void nextMatchIndex_wraps() {
        assertEquals(1, ViewportMath.nextMatchIndex(0, 3));
        assertEquals(0, ViewportMath.nextMatchIndex(2, 3));
        assertEquals(-1, ViewportMath.nextMatchIndex(0, 0));
    }

    @Test
    public void previousMatchIndex_wraps() {
        assertEquals(2, ViewportMath.previousMatchIndex(0, 3));
        assertEquals(0, ViewportMath.previousMatchIndex(1, 3));
        // No current match yet: previous starts from the end, like iOS.
        assertEquals(2, ViewportMath.previousMatchIndex(-1, 3));
        assertEquals(-1, ViewportMath.previousMatchIndex(0, 0));
    }

    // ------------------------------------------------------------ case-sensitive filter

    @Test
    public void matchesCaseSensitively_exactCase() {
        assertTrue(ViewportMath.matchesCaseSensitively("Hello World", 6, "World"));
        assertFalse(ViewportMath.matchesCaseSensitively("Hello world", 6, "World"));
    }

    @Test
    public void matchesCaseSensitively_failsOpenOnIndexMismatch() {
        assertTrue(ViewportMath.matchesCaseSensitively("short", 10, "World"));
        assertTrue(ViewportMath.matchesCaseSensitively(null, 0, "World"));
        assertTrue(ViewportMath.matchesCaseSensitively("abc", -1, "a"));
    }
}
