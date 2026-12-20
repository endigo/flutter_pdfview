package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import com.shockwave.pdfium.PdfDocument;

import org.junit.Test;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;

public class PdfOutlineTest {

    private static PdfDocument.Bookmark bookmark(
            String title, long page, PdfDocument.Bookmark... children) {
        PdfDocument.Bookmark bookmark = mock(PdfDocument.Bookmark.class);
        when(bookmark.getTitle()).thenReturn(title);
        when(bookmark.getPageIdx()).thenReturn(page);
        when(bookmark.getChildren()).thenReturn(Arrays.asList(children));
        return bookmark;
    }

    @Test
    public void keepsTheTree_andLeavesOutMissingPages() {
        List<Map<String, Object>> entries = PdfOutlineKt.outlineEntries(
                Arrays.asList(bookmark("Animals", -1, bookmark("Birds", 3)), bookmark(null, 5)), 0);
        assertEquals("Animals", entries.get(0).get("title"));
        assertNull(entries.get(0).get("pageIndex"));
        List<?> children = (List<?>) entries.get(0).get("children");
        Map<?, ?> birds = (Map<?, ?>) children.get(0);
        assertEquals("Birds", birds.get("title"));
        assertEquals(3L, birds.get("pageIndex"));
        assertEquals("", entries.get(1).get("title"));
    }

    @Test
    public void stopsAtTheDepthLimit() {
        assertTrue(PdfOutlineKt.outlineEntries(
                Collections.singletonList(bookmark("Too deep", 0)), 32).isEmpty());
    }
}
