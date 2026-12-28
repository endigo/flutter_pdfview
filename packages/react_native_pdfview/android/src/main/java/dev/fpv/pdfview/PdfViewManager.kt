package dev.fpv.pdfview

import com.facebook.react.uimanager.annotations.ReactProp
import com.facebook.react.uimanager.SimpleViewManager
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.viewmanagers.RNEnginePdfViewManagerDelegate
import com.facebook.react.viewmanagers.RNEnginePdfViewManagerInterface

internal class PdfViewManager : SimpleViewManager<PdfView>(), RNEnginePdfViewManagerInterface<PdfView> {
    private val delegate = RNEnginePdfViewManagerDelegate(this)
    override fun getDelegate() = delegate
    override fun getName() = "RNEnginePdfView"
    override fun createViewInstance(context: ThemedReactContext) = PdfView(context)

    @ReactProp(name = "highlights")
    override fun setHighlights(view: PdfView, value: String?) { view.marks.highlight(value); view.invalidate() }
    @ReactProp(name = "activeMatch")
    override fun setActiveMatch(view: PdfView, value: Int) { view.marks.active = value; view.invalidate() }
    @ReactProp(name = "handles")
    override fun setHandles(view: PdfView, value: String?) { view.marks.select(value); view.invalidate() }
    @ReactProp(name = "disableSelection")
    override fun setDisableSelection(view: PdfView, value: Boolean) { view.selectionEnabled = !value }
    override fun copyText(view: PdfView, text: String?) = view.copyText(text.orEmpty())

    @ReactProp(name = "dark")
    override fun setDark(view: PdfView, value: Boolean) { view.dark = value }
    @ReactProp(name = "horizontal")
    override fun setHorizontal(view: PdfView, value: Boolean) { view.options = view.options.copy(horizontal = value) }
    @ReactProp(name = "enablePaging")
    override fun setEnablePaging(view: PdfView, value: Boolean) { view.options = view.options.copy(paging = value) }
    @ReactProp(name = "rtl")
    override fun setRtl(view: PdfView, value: Boolean) { view.options = view.options.copy(rtl = value) }
    @ReactProp(name = "fitPolicy")
    override fun setFitPolicy(view: PdfView, value: String?) { view.options = view.options.copy(fit = value ?: "width") }
    @ReactProp(name = "disableDoubleTapZoom")
    override fun setDisableDoubleTapZoom(view: PdfView, value: Boolean) { view.doubleTap = !value }
    override fun query(view: PdfView, requestId: Int, operation: String?, page: Int, width: Int) =
        view.query(requestId, operation.orEmpty(), page, width)
    override fun goToPoint(view: PdfView, page: Int, x: Float, y: Float) =
        view.jump(page, PagePoint(page, x.toDouble(), y.toDouble()))

    @ReactProp(name = "sourceVersion")
    override fun setSourceVersion(view: PdfView, value: Int) { view.sourceVersion = value }
    @ReactProp(name = "source")
    override fun setSource(view: PdfView, value: String?) { view.source = value.orEmpty() }
    @ReactProp(name = "password")
    override fun setPassword(view: PdfView, value: String?) { view.password = value.orEmpty() }
    @ReactProp(name = "hasPassword")
    override fun setHasPassword(view: PdfView, value: Boolean) { view.hasPassword = value }
    @ReactProp(name = "requestedPage")
    override fun setRequestedPage(view: PdfView, value: Int) { view.requestedPage = value }
    @ReactProp(name = "spacing")
    override fun setSpacing(view: PdfView, value: Float) { view.spacing = value }
    @ReactProp(name = "minZoom")
    override fun setMinZoom(view: PdfView, value: Float) { view.minZoom = value.toDouble() }
    @ReactProp(name = "maxZoom")
    override fun setMaxZoom(view: PdfView, value: Float) { view.maxZoom = value.toDouble() }
    override fun setPage(view: PdfView, page: Int) = view.jump(page)
    override fun setZoom(view: PdfView, zoom: Float) = view.zoom(zoom.toDouble())

    override fun onAfterUpdateTransaction(view: PdfView) {
        super.onAfterUpdateTransaction(view)
        view.applyProps()
    }

    override fun onDropViewInstance(view: PdfView) {
        view.dispose()
        super.onDropViewInstance(view)
    }

    override fun getExportedCustomDirectEventTypeConstants(): MutableMap<String, Any> {
        val events = super.getExportedCustomDirectEventTypeConstants() ?: mutableMapOf()
        for (event in listOf("PdfLoad", "PdfPageChanged", "PdfError", "PdfTap", "PdfResult", "PdfProgress", "PdfSelect")) {
            events["top$event"] = mapOf("registrationName" to "on$event")
        }
        return events
    }
}
