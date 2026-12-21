package com.github.barteksc.pdfviewer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyFloat;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import android.graphics.RectF;

import com.github.barteksc.pdfviewer.exception.PageRenderingException;
import com.shockwave.pdfium.util.SizeF;

import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

/**
 * Where a tap is on a page. Page 1 measures 300 x 400 points, is shown 600 x 800
 * pixels large at zoom 1, and starts 1000 pixels into the document, 50 from its
 * other edge. The document is zoomed to 2 and scrolled.
 */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class PdfViewAccessTest {

    private final PDFView view = mock(PDFView.class);
    private final PdfFile file = mock(PdfFile.class);

    @Before
    public void setUp() {
        view.pdfFile = file;
        when(view.getZoom()).thenReturn(2f);
        when(file.getPageAtOffset(anyFloat(), eq(2f))).thenReturn(1);
        when(file.getPageOffset(1, 2f)).thenReturn(2000f);
        when(file.getSecondaryPageOffset(1, 2f)).thenReturn(100f);
        when(file.getScaledPageSize(1, 2f)).thenReturn(new SizeF(1200, 1600));
        // As PDFium maps it: y grows upwards on the page and downwards in pixels.
        when(file.mapRectToDevice(eq(1), anyInt(), anyInt(), eq(10000), eq(10000), any(RectF.class)))
                .thenReturn(new RectF(0, 10000, 1000 * 10000 / 300f, 10000 - 1000 * 10000 / 400f));
    }

    private void assertPoint(float x, float y, PagePoint point) {
        assertNotNull(point);
        assertEquals(1, point.getPage());
        assertEquals(x, point.getX(), 0.05);
        assertEquals(y, point.getY(), 0.05);
    }

    @Test
    public void vertical_countsFromTheTopLeftOfThePage() {
        when(view.isSwipeVertical()).thenReturn(true);
        when(view.getCurrentXOffset()).thenReturn(-100f);
        when(view.getCurrentYOffset()).thenReturn(-1900f);
        assertPoint(0, 0, PdfViewAccessKt.pagePointAt(view, 0, 100));
        assertPoint(100, 50, PdfViewAccessKt.pagePointAt(view, 400, 300));
    }

    @Test
    public void horizontal_countsFromTheTopLeftOfThePage() {
        when(view.isSwipeVertical()).thenReturn(false);
        when(view.getCurrentXOffset()).thenReturn(-1900f);
        when(view.getCurrentYOffset()).thenReturn(-100f);
        assertPoint(0, 0, PdfViewAccessKt.pagePointAt(view, 100, 0));
        assertPoint(50, 100, PdfViewAccessKt.pagePointAt(view, 300, 400));
    }

    @Test
    public void pageRect_isWhereThePageShows() {
        when(file.getPagesCount()).thenReturn(2);
        when(view.getCurrentXOffset()).thenReturn(-100f);
        when(view.getCurrentYOffset()).thenReturn(-1900f);
        when(view.isSwipeVertical()).thenReturn(true);
        assertEquals(new RectF(0, 100, 1200, 1700), PdfViewAccessKt.pageRect(view, 1));
        when(view.isSwipeVertical()).thenReturn(false);
        assertEquals(new RectF(1900, -1800, 3100, -200), PdfViewAccessKt.pageRect(view, 1));
        assertNull(PdfViewAccessKt.pageRect(view, 2));

        SizeF points = PdfViewAccessKt.pageSizeInPoints(view, 1);
        assertEquals(300, points.getWidth(), 0.05);
        assertEquals(400, points.getHeight(), 0.05);
    }

    /** The library throws when a page that could not be opened is measured. */
    @Test
    public void damagedPage_isNull() throws Exception {
        when(view.isSwipeVertical()).thenReturn(true);
        when(view.getCurrentYOffset()).thenReturn(-1900f);
        // As for every tap after the first one, which makes openPage throw.
        when(file.openPage(1)).thenReturn(false);
        when(file.pageHasError(1)).thenReturn(true);
        when(file.mapRectToDevice(eq(1), anyInt(), anyInt(), anyInt(), anyInt(), any(RectF.class)))
                .thenThrow(new NullPointerException());
        assertNull(PdfViewAccessKt.pagePointAt(view, 400, 300));

        when(file.openPage(1)).thenThrow(new PageRenderingException(1, new RuntimeException()));
        assertNull(PdfViewAccessKt.pagePointAt(view, 400, 300));
    }

    @Test
    public void besideThePage_isNull() {
        when(view.isSwipeVertical()).thenReturn(true);
        when(view.getCurrentXOffset()).thenReturn(0f);
        when(view.getCurrentYOffset()).thenReturn(-1900f);
        assertNull(PdfViewAccessKt.pagePointAt(view, 50, 300));
        assertNull(PdfViewAccessKt.pagePointAt(view, 400, 50));
        view.pdfFile = null;
        assertNull(PdfViewAccessKt.pagePointAt(view, 400, 300));
    }
}
