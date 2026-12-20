package io.endigo.plugins.pdfviewflutter.pdfium;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class PdfOutlineTest {

    /** Bookmarks by number; null stands for the root. */
    private static class Tree implements BookmarkTree {
        final Map<Long, Long> children = new HashMap<>();
        final Map<Long, Long> siblings = new HashMap<>();
        String title = "Title";

        @Override
        public Long firstChild(Long parent) {
            return children.get(parent);
        }

        @Override
        public Long nextSibling(long bookmark) {
            return siblings.get(bookmark);
        }

        @Override
        public String title(long bookmark) {
            return bookmark == 1 ? null : title + " " + bookmark;
        }

        @Override
        public long page(long bookmark) {
            return bookmark == 2 ? -1 : bookmark;
        }
    }

    private final Tree tree = new Tree();

    private List<Map<String, Object>> read() {
        return PdfOutlineKt.outlineEntries(tree);
    }

    @Test
    public void keepsTheTree_andLeavesOutMissingPages() {
        tree.children.put(null, 1L);
        tree.siblings.put(1L, 2L);
        tree.children.put(2L, 3L);
        List<Map<String, Object>> entries = read();
        assertEquals(2, entries.size());
        assertEquals("", entries.get(0).get("title"));
        assertEquals(1L, entries.get(0).get("pageIndex"));
        assertEquals("Title 2", entries.get(1).get("title"));
        assertNull(entries.get(1).get("pageIndex"));
        Map<?, ?> child = (Map<?, ?>) ((List<?>) entries.get(1).get("children")).get(0);
        assertEquals("Title 3", child.get("title"));
        assertEquals(3L, child.get("pageIndex"));
    }

    @Test
    public void readsEveryBookmarkOfALoopOnce() {
        tree.children.put(null, 1L);
        tree.siblings.put(1L, 2L);
        tree.siblings.put(2L, 1L);
        tree.children.put(2L, 2L);
        assertEquals(2, read().size());
    }

    @Test
    public void stopsAtTheLimits() {
        tree.children.put(null, 1L);
        for (long i = 1; i < 100_000; i++) tree.siblings.put(i, i + 1);
        assertEquals(10_000, read().size());

        tree.title = "x".repeat(100_000);
        assertEquals(10, read().size());

        tree.siblings.clear();
        tree.title = "";
        for (long i = 1; i < 100_000; i++) tree.children.put(i, i + 1);
        int depth = 0;
        for (List<?> entries = read(); !entries.isEmpty(); depth++) {
            entries = (List<?>) ((Map<?, ?>) entries.get(0)).get("children");
        }
        assertEquals(32, depth);
    }
}
