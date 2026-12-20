package com.github.barteksc.pdfviewer;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.mockito.Mockito.mock;

import com.shockwave.pdfium.PdfDocument;
import com.shockwave.pdfium.PdfiumCore;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.util.List;

import io.endigo.plugins.pdfviewflutter.pdfium.BookmarkTree;
import kotlin.jvm.functions.Function1;

/** Whether the private members of PdfiumAndroid that PdfBookmarks needs are there. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class PdfBookmarksTest {

    private final PDFView view = mock(PDFView.class);

    private void setField(String name, Object value) throws Exception {
        Field field = PdfFile.class.getDeclaredField(name);
        field.setAccessible(true);
        field.set(view.pdfFile, value);
    }

    @Test
    public void reachesTheNativeMethods() throws Exception {
        assertTrue(PdfBookmarks.Companion.getAreReadable());
        view.pdfFile = mock(PdfFile.class);
        setField("pdfDocument", mock(PdfDocument.class));
        setField("pdfiumCore", mock(PdfiumCore.class));
        List<Function1<BookmarkTree, Object>> steps = List.of(
                tree -> tree.firstChild(null),
                tree -> tree.firstChild(1L),
                tree -> tree.nextSibling(1L),
                tree -> tree.title(1L),
                tree -> tree.page(1L));
        for (Function1<BookmarkTree, Object> step : steps) {
            // There is no PDFium here, but the call got as far as looking for it.
            InvocationTargetException error = assertThrows(
                    InvocationTargetException.class,
                    () -> PdfBookmarks.Companion.read(view, step));
            assertEquals(UnsatisfiedLinkError.class, error.getCause().getClass());
        }
    }

    @Test
    public void withoutADocument_isNull() {
        assertNull(PdfBookmarks.Companion.read(view, tree -> "read"));
        view.pdfFile = mock(PdfFile.class);
        assertNull(PdfBookmarks.Companion.read(view, tree -> "read"));
    }
}
