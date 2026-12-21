package io.endigo.plugins.pdfviewflutter.pdfium

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.ColorDrawable
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.PointF
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.FrameLayout

import androidx.annotation.VisibleForTesting

import com.github.barteksc.pdfviewer.PDFView
import com.github.barteksc.pdfviewer.PDFView.Configurator
import com.github.barteksc.pdfviewer.PdfBookmarks
import com.github.barteksc.pdfviewer.pagePointAt
import com.github.barteksc.pdfviewer.pageRect
import com.github.barteksc.pdfviewer.pageSizeInPoints
import com.github.barteksc.pdfviewer.scroll.DefaultScrollHandle
import com.github.barteksc.pdfviewer.setDoubleTapEnabled
import com.github.barteksc.pdfviewer.source.DocumentSource
import com.github.barteksc.pdfviewer.source.FileSource
import com.github.barteksc.pdfviewer.util.Constants
import com.github.barteksc.pdfviewer.util.FitPolicy
import com.shockwave.pdfium.PdfPasswordException
import com.shockwave.pdfium.util.SizeF

import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.platform.PlatformView

class FlutterPDFView(
    private val context: Context,
    messenger: BinaryMessenger,
    id: Int,
    creationParams: Map<String, Any?>
) : PlatformView, MethodCallHandler {

    private var pdfView: PDFView?
    private var configurator: Configurator? = null
    private val methodChannel: MethodChannel
    private val linkHandler: PDFLinkHandler
    private val onDrawArgs: MutableMap<String, Any> = HashMap()
    private var lastDrawTime: Long = 0
    private val displayDensity: Float
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Mutable so a password set later still reaches the deferred first load. */
    private val params: MutableMap<String, Any?> = HashMap(creationParams)

    /** Pending `unlock`, settled from onLoad / onError once the reload lands. */
    private var pendingUnlockResult: Result? = null

    /**
     * `setPage` results whose deferred jump has not run yet. [dispose] cancels
     * the main-handler queue, so it settles these with `false` instead of
     * leaving the Dart caller awaiting forever.
     */
    private val pendingSetPageResults: MutableList<Result> = ArrayList()

    /** Creation / runtime page alignment (#250, #272). Default centers short docs. */
    private var pageAlignment: PageAlignment = getPageAlignment(params)

    /**
     * Active color transform, or null for light mode. Stored as the matrix
     * (not a boolean) so another mode is one more constant.
     */
    private var colorMatrix: FloatArray? = null

    /** Last background requested by Dart (pre-compensation), or null. */
    private var requestedBackgroundColor: Int? = null

    @Volatile
    private var disposed = false

    @Volatile
    private var documentLoadStarted = false

    /** Width/height at the moment load started — used to detect a first-layout resize. */
    private var loadWidth = 0
    private var loadHeight = 0

    /** True once onRender has revealed the view (or load failed and we un-hide). */
    @Volatile
    private var contentRevealed = false

    /** Remains attached after load so a late size settle can re-fit (#127). */
    private var sizeSettleListener: View.OnLayoutChangeListener? = null

    /**
     * Whether long-press is left enabled (#285). AndroidPdfViewer has no
     * selection UI, so `false` only suppresses the long-press callback — there is
     * nothing to select either way. `disableLongpress()` is Configurator-only, so
     * a runtime change takes effect on the next document load.
     */
    private var enableTextSelection: Boolean =
        getBoolean(params, "enableTextSelection", DEFAULT_ENABLE_TEXT_SELECTION)
    private var sizeSettleTimeout: Runnable? = null
    private val assetTempLock = Any()
    private var assetTempFile: File? = null
    private val viewId: Int = id

    /** Holds the PDF view with the marks of the app on top of it. */
    private val container = FrameLayout(context)
    private val annotationLayer = AnnotationLayer(context, ::placeOf)

    /** Measuring a page opens it, so the sizes are kept; null for a damaged page. */
    private val pageSizes = HashMap<Int, SizeF?>()

    /** `animatePageChanges: false` (#295). */
    private val pageSwipe = PageSwipe(context, ::jumpsToPages, ::turnPage)

    init {
        val view = object : PDFView(context, null) {
            override fun dispatchTouchEvent(event: MotionEvent): Boolean =
                pageSwipe.onTouchEvent(event) { super.dispatchTouchEvent(it) }

            // Called for every move and zoom. The marks must move in the same frame.
            override fun invalidate() {
                super.invalidate()
                annotationLayer.invalidate()
            }
        }
        pdfView = view
        for (child in listOf(view, annotationLayer)) {
            container.addView(
                child,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                ),
            )
        }
        annotationLayer.show(params["annotations"])
        // Stay invisible until first successful render so transitions / first
        // layout do not flash an empty or wrongly-fitted surface (#40, #127).
        // Also avoids premature Hybrid Composition draws (#263, #280).
        view.visibility = View.INVISIBLE
        displayDensity = context.resources.displayMetrics.density
        val preventLinkNavigation = getBoolean(params, "preventLinkNavigation")

        methodChannel = MethodChannel(messenger, "plugins.endigo.io/pdfview_$id")
        methodChannel.setMethodCallHandler(this)

        linkHandler = PDFLinkHandler(context, view, methodChannel, preventLinkNavigation)

        // Quality defaults match Dart PDFView so incomplete param maps still render
        // with ARGB_8888, antialiasing, and live re-render while pinching (#158).
        view.useBestQuality(
            getBoolean(params, "useBestQuality", DEFAULT_USE_BEST_QUALITY)
        )
        view.enableRenderDuringScale(
            getBoolean(params, "enableRenderDuringScale", DEFAULT_ENABLE_RENDER_DURING_SCALE)
        )
        applyDisplayQualityDefaults(displayDensity, params)

        logUnsupportedSettings(params)

        requestedBackgroundColor = (params["backgroundColor"] as? Number)?.toInt()
        colorMatrix = matrixForColorMode(params["colorMode"] as? String)
        applyColorTheme(reloadPages = false)

        // Defer load until the view has a non-zero size so Pdfium does not render
        // into a zero-sized / unattached surface (#298 blank, #280 quick-open crash).
        val initialLayoutListener = object : View.OnLayoutChangeListener {
            override fun onLayoutChange(
                v: View, left: Int, top: Int, right: Int, bottom: Int,
                oldLeft: Int, oldTop: Int, oldRight: Int, oldBottom: Int
            ) {
                val currentView = pdfView
                if (documentLoadStarted || disposed || currentView == null) {
                    return
                }
                if (right - left <= 0 || bottom - top <= 0) {
                    return
                }
                currentView.removeOnLayoutChangeListener(this)
                loadDocument()
                // Keep INVISIBLE until onRender — do not flash mid-load (#40).
            }
        }
        view.addOnLayoutChangeListener(initialLayoutListener)
        // Fallback if layout already has size (e.g. recycled view / tests).
        view.post {
            val currentView = pdfView
            if (disposed || currentView == null || documentLoadStarted) {
                return@post
            }
            if (currentView.width > 0 && currentView.height > 0) {
                currentView.removeOnLayoutChangeListener(initialLayoutListener)
                loadDocument()
            }
        }
    }

    /** AndroidPdfViewer shows one page at a time, the first one at the left. */
    private fun logUnsupportedSettings(settings: Map<String, Any?>) {
        val pageMode = settings["pageMode"]
        if (pageMode != null && pageMode != "single") {
            Log.w(TAG, "pageMode: $pageMode is not supported by the PDFium engine; showing single pages.")
        }
        if (getBoolean(settings, "rtl")) {
            Log.w(
                TAG,
                "rtl is not supported by the PDFium engine; pages are shown from left to right.",
            )
        }
    }

    private fun revealContent() {
        if (contentRevealed || disposed) {
            return
        }
        contentRevealed = true
        pdfView?.visibility = View.VISIBLE
    }

    /**
     * When the first non-zero layout is not the final size (common with hybrid
     * composition and nested containers), re-apply default fit so the first
     * painted frame matches the settled bounds (#127).
     */
    private fun attachSizeSettleListener(view: PDFView) {
        sizeSettleListener?.let { view.removeOnLayoutChangeListener(it) }
        val listener = View.OnLayoutChangeListener { v, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if (disposed || pdfView == null) {
                return@OnLayoutChangeListener
            }
            val newW = right - left
            val newH = bottom - top
            val oldW = oldRight - oldLeft
            val oldH = oldBottom - oldTop
            if (newW <= 0 || newH <= 0) {
                return@OnLayoutChangeListener
            }
            // Only care about meaningful size changes after load.
            if (loadWidth <= 0 || loadHeight <= 0) {
                return@OnLayoutChangeListener
            }
            val sizeChanged =
                kotlin.math.abs(newW - loadWidth) > 1 || kotlin.math.abs(newH - loadHeight) > 1
            val grewFromPrevious =
                kotlin.math.abs(newW - oldW) > 1 || kotlin.math.abs(newH - oldH) > 1
            if (!sizeChanged || !grewFromPrevious) {
                return@OnLayoutChangeListener
            }
            // User still at default fit zoom (1f) — re-fit to new size.
            val current = pdfView ?: return@OnLayoutChangeListener
            if (current.pageCount <= 0) {
                return@OnLayoutChangeListener
            }
            if (!isAtDefaultZoom(current)) {
                // User has zoomed; stop watching for settle re-fit.
                sizeSettleListener?.let { current.removeOnLayoutChangeListener(it) }
                sizeSettleListener = null
                return@OnLayoutChangeListener
            }
            loadWidth = newW
            loadHeight = newH
            try {
                // jumpTo + zoomTo(1) forces AndroidPdfViewer to recompute fit
                // against the new viewport after the late size settle.
                current.zoomTo(1f)
                current.loadPages()
                current.invalidate()
            } catch (e: Exception) {
                Log.w(TAG, "size-settle re-fit", e)
            }
        }
        sizeSettleListener = listener
        view.addOnLayoutChangeListener(listener)
        val timeout = Runnable {
            val current = pdfView
            val settle = sizeSettleListener
            if (current != null && settle != null) {
                current.removeOnLayoutChangeListener(settle)
            }
            sizeSettleListener = null
            sizeSettleTimeout = null
        }
        sizeSettleTimeout = timeout
        mainHandler.postDelayed(timeout, SIZE_SETTLE_WINDOW_MS)
    }

    private fun loadDocument() {
        val view = pdfView
        if (disposed || view == null || documentLoadStarted) {
            return
        }
        documentLoadStarted = true
        loadWidth = view.width
        loadHeight = view.height
        var config: Configurator? = null
        if (params["filePath"] != null) {
            val filePath = params["filePath"] as String
            // Prefer fromFile for absolute filesystem paths (#266 No content provider).
            val uri = getURI(filePath)
            config = if ("file" == uri.scheme || uri.scheme == null) {
                val file = File(if (filePath.startsWith("file:")) uri.path ?: filePath else filePath)
                if (file.exists()) {
                    view.fromFile(file)
                } else {
                    view.fromUri(uri)
                }
            } else {
                view.fromUri(uri)
            }
        } else if (params["assetPath"] != null) {
            val asset = params["assetPath"] as String
            val key = assetLookupKey(asset)
            config = view.fromSource(
                DocumentSource { ctx, core, password ->
                    val file = resolveAssetTempFile(ctx, key, asset)
                    FileSource(file).createDocument(ctx, core, password)
                },
            )
        } else if (params["pdfData"] != null) {
            val data = params["pdfData"] as ByteArray
            config = view.fromBytes(data)
        }

        if (config != null) {
            // PageAlignment.top disables AndroidPdfViewer's autoSpacing "center each
            // page in the viewport" pads (#250). Keep a small fixed gap when the user
            // still asked for spacing between multi-page documents. Optional Dart
            // `spacing` (#335) overrides the historical default when present.
            val userAutoSpacing = getBoolean(params, "autoSpacing")
            val topAlign = pageAlignment == PageAlignment.TOP
            val effectiveAutoSpacing = userAutoSpacing && !topAlign
            val interPageSpacingDp = resolveInterPageSpacingDp(
                autoSpacing = userAutoSpacing,
                topAlign = topAlign,
                spacing = getIntOrNull(params, "spacing"),
            )
            // Do not call nightMode() — hardware-layer colorMode is applied via
            // applyColorTheme(); composing both would double-invert.
            config
                .enableSwipe(getBoolean(params, "enableSwipe"))
                .swipeHorizontal(getBoolean(params, "swipeHorizontal"))
                .password(getString(params, "password"))
                .autoSpacing(effectiveAutoSpacing)
                .spacing(interPageSpacingDp)
                .pageFling(getBoolean(params, "pageFling"))
                .pageSnap(getBoolean(params, "pageSnap"))
                .pageFitPolicy(getFitPolicy(params))
                .enableAnnotationRendering(true)
                .scrollHandle(
                    if (getBoolean(params, "showScrollIndicators")) DefaultScrollHandle(context) else null
                )
                .linkHandler(linkHandler)
                .enableAntialiasing(
                    getBoolean(params, "enableAntialiasing", DEFAULT_ENABLE_ANTIALIASING)
                )
                .enableDoubletap(getBoolean(params, "enableDoubleTap", true))
                .defaultPage(getInt(params, "defaultPage"))
                // First-class tap callback (#133). Return false so links and
                // double-tap zoom still receive the event.
                .onTap { event ->
                    if (!disposed) {
                        methodChannel.invokeMethod("onTap", null)
                        reportPageTap(event)
                    }
                    false
                }
                .apply {
                    // Nothing to select in 3.2.8; this only stops the long-press
                    // callback from firing (#108, #285).
                    if (!enableTextSelection) {
                        disableLongpress()
                    }
                }
                .onPageChange { page, total ->
                    if (disposed) return@onPageChange
                    val args: MutableMap<String, Any> = HashMap()
                    args["page"] = page
                    args["total"] = total
                    methodChannel.invokeMethod("onPageChanged", args)
                }
                .onError { t ->
                    // Always settle a pending unlock, even after dispose, so an
                    // awaiting Dart caller is never left hanging.
                    completeUnlock(false)
                    if (disposed) return@onError
                    // Un-hide so the host is not stuck with an invisible view
                    // after a failed open.
                    revealContent()
                    if (isPasswordError(t)) {
                        notifyPasswordRequired()
                    }
                    val args: MutableMap<String, Any> = HashMap()
                    args["error"] = t.toString()
                    methodChannel.invokeMethod("onError", args)
                }.onPageError { page, t ->
                    if (disposed) return@onPageError
                    val args: MutableMap<String, Any> = HashMap()
                    args["page"] = page
                    args["error"] = t.toString()
                    methodChannel.invokeMethod("onPageError", args)
                }.onRender { pages ->
                    if (disposed) return@onRender
                    // First painted frame — safe to show (#40). Then watch for a
                    // late size settle that needs a re-fit (#127).
                    revealContent()
                    attachSizeSettleListener(view)
                    // One more pass on the next frame in case the surface size
                    // changed between load and first draw; then re-center the
                    // secondary axis and apply PageAlignment.top (#197, #250).
                    view.post {
                        if (disposed || pdfView == null) return@post
                        try {
                            if (isAtDefaultZoom(view) &&
                                (view.width != loadWidth || view.height != loadHeight) &&
                                view.width > 0 && view.height > 0
                            ) {
                                loadWidth = view.width
                                loadHeight = view.height
                                view.zoomTo(1f)
                                view.loadPages()
                            }
                            applyPagePlacement(view)
                            view.invalidate()
                        } catch (e: Exception) {
                            Log.w(TAG, "post-render re-fit", e)
                        }
                    }
                    val args: MutableMap<String, Any> = HashMap()
                    args["pages"] = pages
                    methodChannel.invokeMethod("onRender", args)
                }.onDraw { _, _, _, _ ->
                    if (disposed) return@onDraw
                    // Monotonic: a wall-clock rollback would otherwise suppress onDraw.
                    val now = SystemClock.uptimeMillis()
                    if (now - lastDrawTime < DRAW_THROTTLE_MS) return@onDraw
                    lastDrawTime = now
                    onDrawArgs.clear()
                    onDrawArgs["pdfXOffset"] = view.currentXOffset / displayDensity
                    onDrawArgs["pdfYOffset"] = view.currentYOffset / displayDensity
                    onDrawArgs["pdfScale"] = view.zoom
                    methodChannel.invokeMethod("onDraw", onDrawArgs)
                }.onLoad { nbPages ->
                    // The document opened, so a pending unlock succeeded.
                    completeUnlock(true)
                    if (disposed) return@onLoad
                    pageSizes.clear()
                    val args: MutableMap<String, Any> = HashMap()
                    args["pages"] = nbPages
                    methodChannel.invokeMethod("onLoadComplete", args)
                }.load()

            val effectiveMax = getFloat(params, "maxZoom", DEFAULT_MAX_ZOOM)
            var effectiveMin = getFloat(params, "minZoom", DEFAULT_MIN_ZOOM)
            if (effectiveMin > effectiveMax) {
                effectiveMin = effectiveMax
            }
            view.maxZoom = effectiveMax
            view.minZoom = effectiveMin
        } else {
            // No usable source — reveal so the host is not stuck hidden.
            revealContent()
            // No load callback will ever settle an unlock queued before this.
            completeUnlock(false)
        }
        configurator = config
    }

    override fun getView(): View = container

    private fun placeOf(page: Int): PagePlace? {
        val view = pdfView?.takeIf { it.visibility == View.VISIBLE } ?: return null
        val rect = view.pageRect(page) ?: return null
        if (!RectF.intersects(rect, RectF(0f, 0f, view.width.toFloat(), view.height.toFloat()))) {
            return null
        }
        val size = pageSizes.getOrPut(page) { view.pageSizeInPoints(page) } ?: return null
        return PagePlace(rect, rect.width() / size.width)
    }

    override fun onMethodCall(methodCall: MethodCall, result: Result) {
        when (methodCall.method) {
            "pageCount" -> getPageCount(result)
            "currentPageSize" -> getCurrentPageSize(result)
            "getPosition" -> getPosition(result)
            "getScale" -> getScale(result)
            "setPosition" -> setPosition(methodCall, result)
            "setScale" -> setScale(methodCall, result)
            "getScreenshot" -> getScreenshot(methodCall, result)
            "reload" -> reload(result)
            "unlock" -> unlock(methodCall, result)
            "currentPage" -> getCurrentPage(result)
            "setPage" -> setPage(methodCall, result)
            "updateSettings" -> updateSettings(methodCall, result)
            "setZoomLimits" -> setZoomLimits(methodCall, result)
            "isOutlineSupported" -> result.success(PdfBookmarks.areReadable)
            "getOutline" -> getOutline(result)
            "isTextLayerSupported" -> result.success(false)
            // #137 / #285: AndroidPdfViewer 3.2.8 ships a libpdfium that exports
            // the FPDFText_* family, but PdfiumCore binds none of it in Java, so
            // there is no text to search or select. Fail loudly rather than
            // returning an empty result, which an app would read as "this
            // document contains no matches".
            "searchText",
            "nextMatch",
            "previousMatch",
            "setCurrentMatch",
            "getSelectedText",
            "getSelectedTextAreas" -> textLayerUnsupported(result)
            // Clearing nothing is a truthful outcome, so these stay no-ops.
            "clearSearch", "clearSelection" -> result.success(null)
            else -> result.notImplemented()
        }
    }

    private fun textLayerUnsupported(result: Result) {
        result.error(
            TEXT_LAYER_UNSUPPORTED_CODE,
            "flutter_pdfview_android_pdfium has no text layer: AndroidPdfViewer " +
                "$ANDROID_PDF_VIEWER_VERSION does not bind Pdfium's FPDFText_* API in Java. " +
                "Check PDFViewController.isTextLayerSupported() before offering search or " +
                "selection UI. See https://github.com/endigo/flutter_pdfview/issues/137",
            null,
        )
    }

    fun getPageCount(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(0)
            return
        }
        result.success(view.pageCount)
    }

    private fun getOutline(result: Result) {
        val view = pdfView
        if (disposed || view == null || view.pageCount == 0) {
            result.error("INVALID_STATE", "No document is open", null)
            return
        }
        if (!PdfBookmarks.areReadable) {
            result.notImplemented()
            return
        }
        result.success(PdfBookmarks.read(view, ::outlineEntries).orEmpty())
    }

    fun getCurrentPageSize(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.error("INVALID_STATE", "PDFView disposed", null)
            return
        }
        if (view.pageCount == 0) {
            result.error("INVALID_STATE", "No pages loaded", null)
            return
        }
        val size = view.getPageSize(view.currentPage)
        if (size == null) {
            result.error("FAIL", "Could not get page size", null)
            return
        }
        result.success(floatArrayOf(size.width, size.height))
    }

    fun getPosition(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.error("INVALID_STATE", "PDFView disposed", null)
            return
        }
        val xOffset = view.currentXOffset / displayDensity
        val yOffset = view.currentYOffset / displayDensity

        result.success(floatArrayOf(xOffset, yOffset))
    }

    fun getScale(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(1.0f)
            return
        }
        result.success(view.zoom)
    }

    fun setPosition(call: MethodCall, result: Result) {
        val view = pdfView
        if (disposed || view == null || view.pageCount <= 0) {
            result.success(false)
            return
        }
        val xOffset = call.argument<Number>("xPos")?.toFloat() ?: 0f
        val yOffset = call.argument<Number>("yPos")?.toFloat() ?: 0f
        view.moveTo(xOffset * displayDensity, yOffset * displayDensity)
        view.loadPages()
        result.success(true)
    }

    fun setScale(call: MethodCall, result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(false)
            return
        }
        val zoom = call.argument<Number>("scale")?.toFloat() ?: 1f

        // zoomTo alone keeps the offset in pixels, which is then another page.
        view.zoomCenteredTo(zoom, PointF(view.width / 2f, view.height / 2f))
        view.loadPages()
        result.success(true)
    }

    fun setZoomLimits(call: MethodCall, result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(false)
            return
        }
        val minZoom = call.argument<Double>("minZoom")
        val midZoom = call.argument<Double>("midZoom")
        val maxZoom = call.argument<Double>("maxZoom")
        val minZ = minZoom ?: 1.0
        val midZ = midZoom ?: 1.0
        val maxZ = maxZoom ?: 1.0
        if (minZ <= 0 || midZ <= 0 || maxZ <= 0 || minZ > midZ || midZ > maxZ) {
            result.error("INVALID_ARGS", "Expected 0 < minZoom ≤ midZoom ≤ maxZoom", null)
            return
        }
        view.minZoom = minZ.toFloat()
        view.midZoom = midZ.toFloat()
        view.maxZoom = maxZ.toFloat()
        result.success(true)
    }

    fun getScreenshot(call: MethodCall, result: Result) {
        val pdfFileName = call.argument<String>("fileName")
        if (pdfFileName == null || pdfFileName.isEmpty()) {
            result.error("FAIL", "fileName is required", null)
            return
        }
        val outputFile = File(pdfFileName)
        if (outputFile.parentFile == null) {
            result.error("FAIL", "fileName must include a directory path", null)
            return
        }
        val view = pdfView
        if (disposed || view == null) {
            result.error("FAIL", "PDFView is not laid out yet", null)
            return
        }
        val width = view.width
        val height = view.height
        if (width <= 0 || height <= 0) {
            result.error("FAIL", "PDFView is not laid out yet", null)
            return
        }

        // Prefer PixelCopy of the real window pixels when the hybrid-composition
        // platform view is attached (#175). Fall back to a software-layer draw.
        val window = findWindow(context)
        if (window != null &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            view.isAttachedToWindow
        ) {
            val location = IntArray(2)
            view.getLocationInWindow(location)
            val srcRect = Rect(
                location[0],
                location[1],
                location[0] + width,
                location[1] + height
            )
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                PixelCopy.request(
                    window,
                    srcRect,
                    bitmap,
                    { copyResult ->
                        if (disposed) {
                            bitmap.recycle()
                            result.error("FAIL", "PDFView disposed", null)
                            return@request
                        }
                        if (copyResult == PixelCopy.SUCCESS) {
                            writeScreenshot(outputFile, bitmap, result)
                        } else {
                            bitmap.recycle()
                            val fallback = loadBitmapFromPDFView()
                            if (fallback == null) {
                                result.error(
                                    "FAIL",
                                    "Failed to generate image",
                                    "PixelCopy result=$copyResult"
                                )
                            } else {
                                writeScreenshot(outputFile, fallback, result)
                            }
                        }
                    },
                    mainHandler
                )
                return
            } catch (e: IllegalArgumentException) {
                // Window not ready / invalid rect — fall through to software draw.
                bitmap.recycle()
                Log.w(TAG, "PixelCopy unavailable, using software capture", e)
            }
        }

        try {
            val bmp = loadBitmapFromPDFView()
            if (bmp == null) {
                result.error("FAIL", "PDFView is not laid out yet", null)
                return
            }
            writeScreenshot(outputFile, bmp, result)
        } catch (e: Exception) {
            result.error("FAIL", "Failed to generate image", e.message)
        }
    }

    private fun writeScreenshot(outputFile: File, bmp: Bitmap, result: Result) {
        try {
            val parent = outputFile.parentFile
            if (parent != null && !parent.exists()) {
                parent.mkdirs()
            }
            FileOutputStream(outputFile, false).use { fileOut ->
                bmp.compress(Bitmap.CompressFormat.PNG, 100, fileOut)
            }
            result.success(outputFile.absolutePath)
        } catch (e: Exception) {
            result.error("FAIL", "Failed to generate image", e.message)
        } finally {
            bmp.recycle()
        }
    }

    /**
     * Rasterizes the PDFView into an ARGB bitmap.
     *
     * A plain [View.draw] into a software [Canvas] returns a blank white image when
     * the view (or its children) uses a hardware layer — which is the default under
     * Flutter hybrid composition (`initExpensiveAndroidView`). Temporarily force a
     * software layer so Pdfium page bitmaps are actually drawn into the capture (#175).
     * Drawing-cache APIs are intentionally avoided; they are broken for the same reason.
     */
    fun loadBitmapFromPDFView(): Bitmap? {
        val view = pdfView
        if (disposed || view == null) {
            return null
        }
        val width = view.width
        val height = view.height
        if (width <= 0 || height <= 0) {
            return null
        }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val background = view.background
        if (background is ColorDrawable) {
            canvas.drawColor(background.color)
        } else if (background != null) {
            background.setBounds(0, 0, width, height)
            background.draw(canvas)
        } else {
            canvas.drawColor(Color.WHITE)
        }
        try {
            // LAYER_TYPE_SOFTWARE rebuilds the display list into a CPU bitmap so
            // subsequent draw() copies real page content instead of an empty HW layer.
            view.setLayerType(View.LAYER_TYPE_SOFTWARE, null)
            // View.draw bypasses the hardware layer paint, so without saveLayer
            // screenshots would silently stay light-mode while dark is on screen.
            val matrix = colorMatrix
            if (matrix != null) {
                canvas.saveLayer(null, colorFilterPaint(matrix))
                view.draw(canvas)
                canvas.restore()
            } else {
                view.draw(canvas)
            }
            annotationLayer.draw(canvas)
        } finally {
            // Restoring only the layer type would drop the color-filter paint
            // used by dark themes. Reapply the complete theme configuration.
            applyColorTheme(reloadPages = false)
        }
        return bitmap
    }

    private fun findWindow(context: Context): Window? {
        var ctx: Context? = context
        while (ctx is ContextWrapper) {
            if (ctx is Activity) {
                return ctx.window
            }
            ctx = ctx.baseContext
        }
        return null
    }

    fun reload(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(false)
            return
        }
        val config = configurator
        if (config != null) {
            // Recycle before reloading to free Pdfium memory (#261).
            try {
                view.recycle()
            } catch (e: Exception) {
                Log.w(TAG, "recycle before reload", e)
            }
            config.load()
            result.success(true)
        } else {
            result.success(false)
        }
    }

    fun unlock(call: MethodCall, result: Result) {
        val password = call.argument<String>("password")
        if (password == null) {
            result.error("INVALID_ARGS", "password is required", null)
            return
        }
        applyPassword(password, result)
    }

    /**
     * Reloads the document with [password], settling [result] from onLoad /
     * onError. The `updateSettings` path passes null and relies on callbacks.
     */
    private fun applyPassword(password: String?, result: Result?) {
        if (disposed) {
            result?.success(false)
            return
        }
        // A still-pending unlock loses its reload to this one.
        completeUnlock(false)
        params["password"] = password

        val view = pdfView
        val config = configurator
        if (config == null) {
            if (documentLoadStarted) {
                // No usable document source, so there is nothing to reopen.
                result?.success(false)
                return
            }
            // The deferred first load picks the password up from params.
            pendingUnlockResult = result
            return
        }
        if (view == null) {
            result?.success(false)
            return
        }

        pendingUnlockResult = result
        config.password(password)
        // Recycle first so Pdfium releases the previous (locked) document (#261).
        try {
            view.recycle()
        } catch (e: Exception) {
            Log.w(TAG, "recycle before password reload", e)
        }
        config.load()
    }

    private fun completeUnlock(success: Boolean) {
        val pending = pendingUnlockResult ?: return
        pendingUnlockResult = null
        pending.success(success)
    }

    private fun notifyPasswordRequired() {
        val password = params["password"] as? String
        val args: MutableMap<String, Any> = HashMap()
        args["incorrect"] = !password.isNullOrEmpty()
        methodChannel.invokeMethod("onPasswordRequired", args)
    }

    fun getCurrentPage(result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(0)
            return
        }
        result.success(view.currentPage)
    }

    fun setPage(call: MethodCall, result: Result) {
        val view = pdfView
        if (disposed || view == null) {
            result.success(false)
            return
        }
        val page = call.argument<Int>("page") ?: run {
            result.success(false)
            return
        }
        // #251: optional animated scroll; default false matches historical jumpTo(page).
        val withAnimation = call.argument<Boolean>("withAnimation") ?: false
        // #182: After an AlertDialog the Hybrid Composition surface may still
        // be reattaching; jump on the next frame so the page change sticks.
        // Complete the method channel only after jumpTo so await setPage()
        // followed by getCurrentPage() observes the new page.
        pendingSetPageResults.add(result)
        val jump = Runnable {
            // Already settled by dispose(); replying twice would throw.
            if (!pendingSetPageResults.remove(result)) {
                return@Runnable
            }
            val current = pdfView
            if (disposed || current == null) {
                result.success(false)
                return@Runnable
            }
            try {
                current.jumpTo(page, withAnimation)
                // #197: jumpTo keeps the previous secondary-axis offset, so after
                // a pan/zoom the new page can sit left-aligned. Re-center X (or Y
                // in horizontal mode) and re-apply PageAlignment.top when needed.
                applyPagePlacement(current)
                current.loadPages()
                current.invalidate()
                result.success(true)
            } catch (e: Exception) {
                Log.w(TAG, "setPage failed", e)
                result.success(false)
            }
        }
        if (view.width > 0 && view.height > 0) {
            view.post(jump)
        } else {
            mainHandler.post(jump)
        }
    }

    private fun reportPageTap(event: MotionEvent) {
        val point = pdfView?.pagePointAt(event.x, event.y) ?: return
        methodChannel.invokeMethod(
            "onPageTap",
            mapOf("page" to point.page, "x" to point.x.toDouble(), "y" to point.y.toDouble()),
        )
    }

    /** Whether a swipe shows the next page without dragging it in. */
    private fun jumpsToPages(): Boolean {
        val view = pdfView ?: return false
        return !getBoolean(params, "animatePageChanges", true) &&
            !view.isSwipeVertical && view.isSwipeEnabled && view.pageCount > 0 && isAtDefaultZoom(view)
    }

    private fun turnPage(direction: Int) {
        val view = pdfView ?: return
        val page = view.currentPage + direction
        if (disposed || page < 0 || page >= view.pageCount) return
        view.jumpTo(page, false)
        applyPagePlacement(view)
        view.loadPages()
        view.invalidate()
    }

    /**
     * Re-centers the secondary axis (#197) and optionally pins the primary axis
     * to the start for [PageAlignment.TOP] when the document is shorter than the
     * viewport (#250, #272).
     *
     * AndroidPdfViewer's [PDFView.moveTo] always vertical-centers short
     * documents and [PDFView.jumpTo] preserves the previous X offset, so we
     * recompute offsets here after load / setPage.
     */
    private fun applyPagePlacement(view: PDFView) {
        if (disposed || view.pageCount <= 0 || view.width <= 0 || view.height <= 0) {
            return
        }
        try {
            // Preserve the primary-axis offset from jumpTo / current scroll; only
            // recompute the secondary axis (#197). For short docs + TOP, force
            // primary to 0 after moveTo undoes library vertical-centering (#250).
            val secondary = centeredSecondaryOffset(view)
            if (view.isSwipeVertical) {
                view.moveTo(secondary, view.currentYOffset)
            } else {
                view.moveTo(view.currentXOffset, secondary)
            }
            if (pageAlignment == PageAlignment.TOP) {
                forcePrimaryOffsetIfShort(view, isVertical = view.isSwipeVertical)
            }
        } catch (e: Exception) {
            Log.w(TAG, "applyPagePlacement", e)
        }
    }

    /**
     * Offset that centers the max-page strip on the secondary axis (X when
     * swiping vertically, Y when swiping horizontally).
     */
    private fun centeredSecondaryOffset(view: PDFView): Float {
        var maxSecondary = 0f
        for (i in 0 until view.pageCount) {
            val size = view.getPageSize(i) ?: continue
            val dim = if (view.isSwipeVertical) size.width else size.height
            if (dim > maxSecondary) {
                maxSecondary = dim
            }
        }
        val scaled = view.toCurrentScale(maxSecondary)
        return if (view.isSwipeVertical) {
            centerSecondaryOffset(view.width.toFloat(), scaled)
        } else {
            centerSecondaryOffset(view.height.toFloat(), scaled)
        }
    }

    /**
     * [PDFView.moveTo] overwrites the primary offset when content fits the
     * viewport (centers it). For [PageAlignment.TOP] we write 0 after moveTo so
     * free space sits below / after the content.
     */
    private fun forcePrimaryOffsetIfShort(view: PDFView, isVertical: Boolean) {
        if (!documentFitsAlongPrimary(view, isVertical)) {
            return
        }
        try {
            val fieldName = if (isVertical) "currentYOffset" else "currentXOffset"
            val field = PDFView::class.java.getDeclaredField(fieldName)
            field.isAccessible = true
            field.setFloat(view, 0f)
            view.loadPages()
            view.invalidate()
        } catch (e: Exception) {
            Log.w(TAG, "forcePrimaryOffsetIfShort", e)
        }
    }

    /** True when the tight document length is smaller than the viewport. */
    private fun documentFitsAlongPrimary(view: PDFView, isVertical: Boolean): Boolean {
        val pageCount = view.pageCount
        var length = 0f
        val spacingPx = view.spacingPx.toFloat() * view.zoom
        for (i in 0 until pageCount) {
            val size = view.getPageSize(i) ?: continue
            length += if (isVertical) {
                view.toCurrentScale(size.height)
            } else {
                view.toCurrentScale(size.width)
            }
            if (i < pageCount - 1) {
                length += spacingPx
            }
        }
        val viewport = if (isVertical) view.height.toFloat() else view.width.toFloat()
        return length < viewport - 1f
    }

    @Suppress("UNCHECKED_CAST")
    private fun updateSettings(methodCall: MethodCall, result: Result) {
        applySettings(methodCall.arguments as Map<String, Any?>)
        result.success(null)
    }

    private fun applySettings(settings: Map<String, Any?>) {
        val view = pdfView
        if (disposed || view == null) {
            return
        }
        logUnsupportedSettings(settings)
        var colorThemeDirty = false
        var zoomLimitsDirty = false
        for (key in settings.keys) {
            when (key) {
                "enableSwipe" -> {
                    val enabled = getBoolean(settings, key, true)
                    params[key] = enabled
                    configurator?.enableSwipe(enabled)
                    view.setSwipeEnabled(enabled)
                }
                "colorMode" -> {
                    colorMatrix = matrixForColorMode(settings[key] as? String)
                    colorThemeDirty = true
                }
                "backgroundColor" -> {
                    val bg = settings[key]
                    requestedBackgroundColor = if (bg is Number) bg.toInt() else null
                    colorThemeDirty = true
                }
                "pageFling" -> {
                    val enabled = getBoolean(settings, key, true)
                    params[key] = enabled
                    configurator?.pageFling(enabled)
                    view.setPageFling(enabled)
                }
                "animatePageChanges" -> params[key] = getBoolean(settings, key, true)
                "annotations" -> annotationLayer.show(settings[key])
                "enableDoubleTap" -> {
                    val enabled = getBoolean(settings, key, true)
                    params[key] = enabled
                    configurator?.enableDoubletap(enabled)
                    view.setDoubleTapEnabled(enabled)
                }
                "pageSnap" -> {
                    val enabled = getBoolean(settings, key, true)
                    params[key] = enabled
                    configurator?.pageSnap(enabled)
                    view.setPageSnap(enabled)
                }
                "preventLinkNavigation" -> {
                    linkHandler.setPreventLinkNavigation(getBoolean(settings, key))
                }
                "pageAlignment" -> {
                    pageAlignment = getPageAlignment(settings)
                    view.post {
                        if (!disposed && pdfView != null) {
                            applyPagePlacement(view)
                        }
                    }
                }
                "maxZoom" -> {
                    val maxZoom = getFloat(settings, key, DEFAULT_MAX_ZOOM)
                    params[key] = maxZoom
                    view.maxZoom = maxZoom
                    zoomLimitsDirty = true
                }
                "minZoom" -> {
                    val minZoom = getFloat(settings, key, DEFAULT_MIN_ZOOM)
                    params[key] = minZoom
                    view.minZoom = minZoom
                    zoomLimitsDirty = true
                }
                "password" -> applyPassword(settings[key] as? String, null)
                "enableTextSelection" ->
                    enableTextSelection =
                        getBoolean(settings, key, DEFAULT_ENABLE_TEXT_SELECTION)
                else -> Unit
            }
        }
        if (zoomLimitsDirty && view.minZoom > view.maxZoom) {
            view.minZoom = view.maxZoom
        }
        if (colorThemeDirty) {
            applyColorTheme(reloadPages = true)
        }
    }

    /** Paint that applies [matrix] as a color filter, for layers and saveLayer. */
    private fun colorFilterPaint(matrix: FloatArray) = Paint().apply {
        colorFilter = ColorMatrixColorFilter(ColorMatrix(matrix.copyOf()))
    }

    /** True while the user is still at the fitted zoom (1f), within rounding. */
    private fun isAtDefaultZoom(view: PDFView) = kotlin.math.abs(view.zoom - 1f) < 0.02f

    /**
     * Apply [colorMatrix] as a hardware-layer [ColorMatrixColorFilter] and set
     * the gutter background.
     *
     * Because M is an involution, dark mode sets the view background to
     * `M(requestedBackgroundColor)` so the layer renders the color Dart asked
     * for. Sepia can only darken, so a background lighter than its paper comes
     * out as the paper. Background is always `null` (never TRANSPARENT): AndroidPdfViewer
     * self-fills only when `getBackground() == null`; with a dark layer that
     * fill becomes black.
     */
    private fun applyColorTheme(reloadPages: Boolean) {
        val view = pdfView
        if (disposed || view == null) {
            return
        }
        val matrix = colorMatrix
        if (matrix != null) {
            view.setLayerType(View.LAYER_TYPE_HARDWARE, colorFilterPaint(matrix))
        } else {
            view.setLayerType(View.LAYER_TYPE_NONE, null)
        }
        val bg = requestedBackgroundColor?.let {
            when {
                matrix === PdfColorMatrix.SEPIA -> PdfColorMatrix.beforeSepia(it)
                matrix != null -> PdfColorMatrix.transformColor(it, matrix)
                else -> it
            }
        }
        if (bg != null) {
            view.setBackgroundColor(bg)
        } else {
            view.background = null
        }
        if (reloadPages && view.pageCount > 0) {
            // Cached page bitmaps must be flushed; invalidate alone is not enough.
            view.loadPages()
            view.invalidate()
        }
    }

    private fun resolveAssetTempFile(ctx: Context, assetKey: String, asset: String): File {
        synchronized(assetTempLock) {
            if (disposed) throw IOException("View disposed")
            assetTempFile?.takeIf { it.exists() }?.let { return it }
        }
        val dir = File(ctx.cacheDir, "flutter_pdfview").apply { mkdirs() }
        val temp = File.createTempFile("pdfview_pdfium_${viewId}_", ".pdf", dir)
        var published = false
        try {
            val input = try {
                ctx.assets.open(assetKey)
            } catch (error: FileNotFoundException) {
                throw FileNotFoundException(assetNotFoundMessage(asset)).apply { initCause(error) }
            }
            input.use {
                FileOutputStream(temp).use { output -> it.copyTo(output) }
            }
            synchronized(assetTempLock) {
                if (disposed) throw IOException("View disposed")
                assetTempFile?.takeIf { it.exists() }?.let { return it }
                assetTempFile = temp
                published = true
            }
            return temp
        } finally {
            if (!published) temp.delete()
        }
    }

    private fun matrixForColorMode(mode: String?): FloatArray? {
        return when (mode) {
            "dark" -> PdfColorMatrix.LUMINANCE_INVERT
            "sepia" -> PdfColorMatrix.SEPIA
            else -> null // "light", null, or unknown → light
        }
    }

    override fun dispose() {
        // #261 memory leak / #263 surface lock / #280 EGL race:
        // Hide first so Flutter stops drawing into the platform surface, then
        // recycle Pdfium resources on the main thread and drop channel handlers.
        disposed = true
        // Settle an unlock that will never load now, so its caller stops waiting.
        completeUnlock(false)
        // Same for page jumps still queued: the queue is cleared just below.
        val pendingPages = ArrayList(pendingSetPageResults)
        pendingSetPageResults.clear()
        for (pending in pendingPages) {
            pending.success(false)
        }
        methodChannel.setMethodCallHandler(null)
        // Remove only our own timeout so in-flight PixelCopy callbacks still run and recycle their bitmaps.
        sizeSettleTimeout?.let { mainHandler.removeCallbacks(it) }
        sizeSettleTimeout = null
        val view = pdfView
        val settle = sizeSettleListener
        sizeSettleListener = null
        pdfView = null
        configurator = null
        synchronized(assetTempLock) {
            assetTempFile?.delete()
            assetTempFile = null
        }
        if (view != null) {
            if (settle != null) {
                try {
                    view.removeOnLayoutChangeListener(settle)
                } catch (ignored: Exception) {
                }
            }
            try {
                view.visibility = View.GONE
            } catch (ignored: Exception) {
            }
            // Defer one frame so an in-flight PlatformViewWrapper.draw can finish.
            // Always use the main-thread handler: View.post() is dropped when the
            // view is already detached from a window, which would leak Pdfium (#261).
            // removeCallbacksAndMessages above already ran, so this post is not cancelled.
            mainHandler.post {
                try {
                    view.recycle()
                } catch (e: Exception) {
                    Log.w(TAG, "dispose recycle", e)
                }
            }
        }
    }

    override fun onFlutterViewAttached(flutterView: View) {
        // Ensure pages re-render when reattached after dialog/rotation (#9, #182).
        val view = pdfView
        if (!disposed && view != null && view.pageCount > 0) {
            view.post {
                if (!disposed && pdfView != null) {
                    try {
                        view.loadPages()
                        view.invalidate()
                    } catch (e: Exception) {
                        Log.w(TAG, "onFlutterViewAttached", e)
                    }
                }
            }
        }
    }

    /** Dart [PageAlignment] mirrored for creation-param parsing. */
    enum class PageAlignment {
        CENTER,
        TOP,
    }

    companion object {
        const val TAG = "FlutterPDFView"

        private const val DEFAULT_MAX_ZOOM = 4.0f
        private const val DEFAULT_MIN_ZOOM = 1.0f
        private const val DRAW_THROTTLE_MS = 16L // ~1 frame at 60fps
        /** How deep to look for a wrapped Pdfium password failure. */
        private const val MAX_CAUSE_DEPTH = 8
        /** How long to watch for a late first-layout size settle after onRender. */
        private const val SIZE_SETTLE_WINDOW_MS = 750L
        /** Fixed inter-page gap (dp) when top-align disables autoSpacing but user wants gaps. */
        private const val TOP_ALIGN_SPACING_DP = 8

        /** Matches Dart [PDFView.useBestQuality] default (ARGB_8888 vs RGB_565). */
        const val DEFAULT_USE_BEST_QUALITY = true

        /** Matches Dart [PDFView.enableAntialiasing] default. */
        const val DEFAULT_ENABLE_ANTIALIASING = true

        /** Matches Dart [PDFView.enableRenderDuringScale] default. */
        const val DEFAULT_ENABLE_RENDER_DURING_SCALE = true

        /** Matches Dart [PDFView.enableTextSelection] default. */
        const val DEFAULT_ENABLE_TEXT_SELECTION = true

        /**
         * Mirrors `kPdfTextLayerUnsupportedCode` in the platform interface. Dart
         * turns this code into an `UnsupportedError`.
         */
        const val TEXT_LAYER_UNSUPPORTED_CODE = "text_layer_unsupported"

        /** Reported in the unsupported-text-layer message so it stays accurate. */
        const val ANDROID_PDF_VIEWER_VERSION = "3.2.8"

        /**
         * Matches Dart [PDFView.thumbnailRatio] default. AndroidPdfViewer's own
         * static default is 0.3, which looks soft while high-res tiles load (#158).
         */
        const val DEFAULT_THUMBNAIL_RATIO = 0.8f

        /** AndroidPdfViewer library baseline for [Constants.Cache.CACHE_SIZE]. */
        const val BASE_PAGE_PART_CACHE_SIZE = 120

        /** AndroidPdfViewer library baseline for [Constants.Cache.THUMBNAILS_CACHE_SIZE]. */
        const val BASE_THUMBNAIL_CACHE_SIZE = 8

        /**
         * Applies process-wide AndroidPdfViewer [Constants] for render quality.
         *
         * - [Constants.THUMBNAIL_RATIO]: from params when in (0, 1], else Dart's 0.8
         *   default (library default 0.3 is notably soft on modern phones).
         * - Cache sizes: raised modestly on high-DPI displays. A dense viewport
         *   covers more 256px page tiles; keeping more of them reduces the common
         *   "only some of the page is sharp after zoom" effect without supersampling
         *   (which would 2–4× bitmap memory). Growth is capped (~+80 tiles ≈ +20MB
         *   worst case for ARGB_8888 256² tiles).
         *
         * These statics are process-wide (AndroidPdfViewer design). We only ever
         * raise cache sizes so concurrent views do not shrink a larger setting.
         */
        @JvmStatic
        @VisibleForTesting
        fun applyDisplayQualityDefaults(density: Float, params: Map<String, Any?>) {
            val thumbnailRatioObj = params["thumbnailRatio"]
            if (thumbnailRatioObj is Number) {
                val thumbnailRatio = thumbnailRatioObj.toFloat()
                // A ratio outside (0, 1] makes AndroidPdfViewer create zero-sized or
                // oversized thumbnail bitmaps, which throws at render time.
                if (thumbnailRatio > 0f && thumbnailRatio <= 1f) {
                    Constants.THUMBNAIL_RATIO = thumbnailRatio
                }
            } else {
                Constants.THUMBNAIL_RATIO = DEFAULT_THUMBNAIL_RATIO
            }

            val sizes = cacheSizesForDensity(density)
            val cacheSize = sizes[0]
            val thumbnailCacheSize = sizes[1]
            if (Constants.Cache.CACHE_SIZE < cacheSize) {
                Constants.Cache.CACHE_SIZE = cacheSize
            }
            if (Constants.Cache.THUMBNAILS_CACHE_SIZE < thumbnailCacheSize) {
                Constants.Cache.THUMBNAILS_CACHE_SIZE = thumbnailCacheSize
            }
        }

        /**
         * Page-part and thumbnail cache sizes for a display density.
         *
         * Returns `{pagePartCache, thumbnailCache}` — library baselines at 1× density;
         * steps up at 2× / 2.5× / 3.5× (roughly xhdpi / xxhdpi / high-end xxxhdpi+).
         */
        @JvmStatic
        @VisibleForTesting
        fun cacheSizesForDensity(density: Float): IntArray {
            return when {
                density >= 3.5f -> intArrayOf(200, 16)
                density >= 2.5f -> intArrayOf(180, 12)
                density >= 2.0f -> intArrayOf(150, 10)
                else -> intArrayOf(BASE_PAGE_PART_CACHE_SIZE, BASE_THUMBNAIL_CACHE_SIZE)
            }
        }

        /** Whether [t] (or anything it wraps) is Pdfium's password failure. */
        @JvmStatic
        @VisibleForTesting
        fun isPasswordError(t: Throwable?): Boolean {
            var cause = t
            var depth = 0
            // Bounded so a cyclic cause chain cannot spin.
            while (cause != null && depth < MAX_CAUSE_DEPTH) {
                if (cause is PdfPasswordException) {
                    return true
                }
                // Forks of PdfiumAndroid repackage it under their own name.
                if (cause.javaClass.simpleName == "PdfPasswordException") {
                    return true
                }
                cause = cause.cause
                depth++
            }
            return false
        }

        @JvmStatic
        @VisibleForTesting
        fun getBoolean(params: Map<String, Any?>, key: String): Boolean {
            return getBoolean(params, key, false)
        }

        /**
         * Reads a boolean creation param, returning [defaultValue] when the key is
         * missing or the value is null.
         */
        @JvmStatic
        @VisibleForTesting
        fun getBoolean(params: Map<String, Any?>, key: String, defaultValue: Boolean): Boolean {
            return params[key] as Boolean? ?: defaultValue
        }

        @JvmStatic
        @VisibleForTesting
        fun getPageAlignment(params: Map<String, Any?>): PageAlignment {
            return when (getString(params, "pageAlignment")) {
                "PageAlignment.top" -> PageAlignment.TOP
                else -> PageAlignment.CENTER
            }
        }

        /**
         * Secondary-axis offset that centers a [scaledMax] strip in [viewport].
         * Exposed for unit tests of the #197 centering math.
         */
        @JvmStatic
        @VisibleForTesting
        fun centerSecondaryOffset(viewport: Float, scaledMax: Float): Float {
            return (viewport - scaledMax) / 2f
        }

        @JvmStatic
        @VisibleForTesting
        fun getString(params: Map<String, Any?>, key: String): String? {
            return if (params.containsKey(key)) params[key] as String? else ""
        }

        @JvmStatic
        @VisibleForTesting
        fun getInt(params: Map<String, Any?>, key: String): Int {
            return params[key] as Int? ?: 0
        }

        /**
         * Reads an optional integer creation param. Missing / null → null so the
         * caller can keep a platform default (#335 spacing).
         */
        @JvmStatic
        @VisibleForTesting
        fun getIntOrNull(params: Map<String, Any?>, key: String): Int? {
            return (params[key] as? Number)?.toInt()
        }

        /**
         * Resolves the fixed inter-page gap in dp for AndroidPdfViewer.spacing().
         *
         * - [autoSpacing] false → 0 (no gaps).
         * - [spacing] non-null → that value (user override, #335).
         * - else with [topAlign] → [TOP_ALIGN_SPACING_DP] (historical #250/#272).
         * - else → 0 (library autoSpacing pads handle center mode).
         */
        @JvmStatic
        @VisibleForTesting
        fun resolveInterPageSpacingDp(
            autoSpacing: Boolean,
            topAlign: Boolean,
            spacing: Int?,
        ): Int {
            if (!autoSpacing) {
                return 0
            }
            if (spacing != null) {
                return maxOf(0, spacing)
            }
            return if (topAlign) TOP_ALIGN_SPACING_DP else 0
        }

        @JvmStatic
        @VisibleForTesting
        fun getFloat(params: Map<String, Any?>, key: String, defaultValue: Float): Float {
            val value = params[key]
            if (value is Number) {
                return value.toFloat()
            }
            return defaultValue
        }

        @JvmStatic
        @VisibleForTesting
        fun getFitPolicy(params: Map<String, Any?>): FitPolicy {
            return when (getString(params, "fitPolicy")) {
                "FitPolicy.WIDTH" -> FitPolicy.WIDTH
                "FitPolicy.HEIGHT" -> FitPolicy.HEIGHT
                else -> FitPolicy.BOTH
            }
        }

        /** Where Flutter packs the asset [asset] inside the APK. */
        @JvmStatic
        fun assetLookupKey(asset: String): String =
            io.flutter.FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)

        @JvmStatic
        fun assetNotFoundMessage(asset: String): String =
            "cannot create document: Asset not found: $asset. Is it listed under flutter/assets in pubspec.yaml?"

        @JvmStatic
        @VisibleForTesting
        fun getURI(uri: String?): Uri {
            if (uri == null || uri.isEmpty()) {
                return Uri.EMPTY
            }
            // Absolute filesystem paths without a scheme (common with path_provider /
            // temp downloads) must use file:// — Uri.parse alone can yield a path
            // that ContentResolver rejects with "No content provider" (#266).
            if (uri.startsWith("/") || uri.startsWith("file:/")) {
                if (uri.startsWith("file:")) {
                    return Uri.parse(uri)
                }
                return Uri.fromFile(File(uri))
            }
            val parsed = Uri.parse(uri)
            if (parsed.scheme.isNullOrEmpty()) {
                return Uri.fromFile(File(uri))
            }
            return parsed
        }
    }
}
