package io.endigo.plugins.pdfviewflutter;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assume.assumeTrue;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;

import androidx.pdf.PdfPoint;
import androidx.pdf.selection.ContextMenuComponent;
import androidx.pdf.selection.PdfSelectionMenuKeys;
import androidx.pdf.selection.SelectionMenuComponent;
import androidx.pdf.selection.SelectionMenuSession;
import androidx.pdf.view.PdfView;

import org.junit.BeforeClass;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

import io.flutter.plugin.common.MethodCall;

import kotlin.Unit;

/** The app's own actions in the selection menu of a real {@code PdfView}. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 35)
public class FlutterPDFViewSelectionActionsTest {

    private OpenPdfView opened;

    @BeforeClass
    public static void needsJava18() {
        assumeTrue(Integer.parseInt(System.getProperty("java.specification.version")) >= 18);
    }

    private void open(Map<String, Object> params) throws Exception {
        opened = new OpenPdfView(params, 600);
    }

    private void selectWord() throws Exception {
        opened.pdfView.getSelectionStateManager$pdf_viewer()
                .maybeSelectContentAtPoint(new PdfPoint(0, 15f, 25f));
        OpenPdfView.settle();
        assertEquals("owl", opened.invoke("getSelectedText", null));
    }

    private static SelectionMenuComponent item(Object key, String title) {
        return new SelectionMenuComponent(key, title, null, session -> Unit.INSTANCE);
    }

    private List<ContextMenuComponent> menu() {
        List<ContextMenuComponent> items = new ArrayList<>(Arrays.asList(
                item(PdfSelectionMenuKeys.SmartActionKey, "Call"),
                item(PdfSelectionMenuKeys.CopyKey, "Copy"),
                item(PdfSelectionMenuKeys.SelectAllKey, "Select all")));
        for (PdfView.SelectionMenuItemPreparer preparer
                : opened.pdfView.getSelectionMenuItemPreparers$pdf_viewer()) {
            preparer.onPrepareSelectionMenuItems(items);
        }
        return items;
    }

    private List<String> titles() {
        return menu().stream()
                .map(item -> ((SelectionMenuComponent) item).getLabel())
                .collect(Collectors.toList());
    }

    @Test
    public void actionsFollowTheItemsOfTheSystemInTheirOrder() throws Exception {
        open(Collections.singletonMap("selectionActions", Arrays.asList("Highlight", "Define")));
        selectWord();
        assertEquals(Arrays.asList("Call", "Copy", "Select all", "Highlight", "Define"), titles());
        opened.set("enableCopy", false);
        assertEquals(Arrays.asList("Select all", "Highlight", "Define"), titles());
    }

    @Test
    public void actionsFollowChangesOfTheList() throws Exception {
        open(new HashMap<>());
        selectWord();
        assertEquals(Arrays.asList("Call", "Copy", "Select all"), titles());
        opened.set("selectionActions", Arrays.asList("Define", "Define"));
        assertEquals(Arrays.asList("Call", "Copy", "Select all", "Define", "Define"), titles());
        opened.set("selectionActions", Collections.emptyList());
        assertEquals(Arrays.asList("Call", "Copy", "Select all"), titles());
    }

    @Test
    public void withoutSelectedText_thereAreNoActions() throws Exception {
        open(Collections.singletonMap("selectionActions", Collections.singletonList("Define")));
        assertEquals(Arrays.asList("Call", "Copy", "Select all"), titles());
    }

    @Test
    public void choosingAnActionReportsTheSelectionAndClearsIt() throws Exception {
        open(Collections.singletonMap("selectionActions", Arrays.asList("Highlight", "Define")));
        selectWord();
        Object areas = opened.invoke("getSelectedTextAreas", null);
        List<ContextMenuComponent> menu = menu();
        SelectionMenuComponent define = (SelectionMenuComponent) menu.get(menu.size() - 1);
        opened.events.clear();
        SelectionMenuSession session = mock(SelectionMenuSession.class);
        define.getOnClick().invoke(session);
        OpenPdfView.settle();

        verify(session).close();
        assertNull(opened.invoke("getSelectedText", null));
        List<MethodCall> events = opened.events.stream()
                .filter(event -> event.method.equals("onSelectionAction"))
                .collect(Collectors.toList());
        assertEquals(1, events.size());
        assertEquals(1, (int) events.get(0).argument("index"));
        assertEquals("Define", events.get(0).argument("title"));
        assertEquals("owl", events.get(0).argument("text"));
        assertEquals(areas, events.get(0).argument("areas"));
        assertTrue(areas.toString(), areas.toString().contains("[10.0, 20.0, 40.0, 32.0]"));
    }
}
