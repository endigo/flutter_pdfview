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
        for (event in listOf("PdfLoad", "PdfPageChanged", "PdfError", "PdfTap")) {
            events["top$event"] = mapOf("registrationName" to "on$event")
        }
        return events
    }
}
