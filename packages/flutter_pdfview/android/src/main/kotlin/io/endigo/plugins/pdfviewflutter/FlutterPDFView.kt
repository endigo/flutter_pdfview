package io.endigo.plugins.pdfviewflutter

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.ext.SdkExtensions
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.system.Os
import android.util.Log
import android.util.SparseArray
import android.view.ContextThemeWrapper
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.PixelCopy
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.Window
import android.widget.FrameLayout

import androidx.annotation.VisibleForTesting
import androidx.pdf.Highlight
import androidx.pdf.PdfDocument
import androidx.pdf.PdfPasswordException
import androidx.pdf.PdfPoint
import androidx.pdf.PdfRect
import androidx.pdf.SandboxedPdfLoader
import androidx.pdf.content.ExternalLink
import androidx.pdf.event.PdfTrackingEvent
import androidx.pdf.event.RequestFailureEvent
import androidx.pdf.exceptions.RequestFailedException
import androidx.pdf.selection.ContextMenuComponent
import androidx.pdf.selection.PdfSelectionMenuKeys
import androidx.pdf.selection.Selection
import androidx.pdf.selection.model.TextSelection
import androidx.pdf.view.PdfView

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.atomic.AtomicReference

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.platform.PlatformView

import kotlin.math.roundToInt

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Android engine built on Jetpack androidx.pdf: Android's own PDF renderer,
 * loaded in a sandboxed service, behind `PdfView`. It replaces
 * AndroidPdfViewer/PDFium (now the opt-in `flutter_pdfview_android_pdfium`
 * package) and speaks the same method-channel contract, plus the text layer.
 *
 * Not available here, by design of `PdfView`: horizontal paging
 * (`swipeHorizontal`, `pageFling`, `pageSnap` are ignored), pages from right to
 * left (`rtl` is ignored) and Android < 9.
 */
class FlutterPDFView(
    private val context: Context,
    messenger: BinaryMessenger,
    id: Int,
    creationParams: Map<String, Any?>,
) : PlatformView, MethodCallHandler {

    /** Mutable so a password given later is used by every reopen. */
    private val params: MutableMap<String, Any?> = HashMap(creationParams)

    private val methodChannel = MethodChannel(messenger, "plugins.endigo.io/pdfview_$id")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val displayDensity = context.resources.displayMetrics.density
    private val viewId = id
    private var pdfContext = themedPdfContext(context, isDarkMode = params["colorMode"] == "dark")

    private val container = TouchInterceptLayout(context)
    private var pdfView: PdfView? = null

    private val annotationLayer = AnnotationLayer(context, ::placeOf)

    /** Where the pages with marks were when the marks were last drawn. */
    private var markedPlaces: List<Pair<RectF, Float>?> = emptyList()

    /** Redraws the marks before a frame in which their pages moved. */
    private val followPages = ViewTreeObserver.OnPreDrawListener {
        val places = annotationLayer.pages.map { page -> placeOf(page)?.let { it.rect to it.scale } }
        if (places != markedPlaces) {
            markedPlaces = places
            annotationLayer.invalidate()
        }
        true
    }

    private val followPagesWhileAttached = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(view: View) {
            view.viewTreeObserver.addOnPreDrawListener(followPages)
        }

        override fun onViewDetachedFromWindow(view: View) {
            view.viewTreeObserver.removeOnPreDrawListener(followPages)
        }
    }

    @Volatile
    private var disposed = false

    // ---------------------------------------------------------------- document
    private var document: PdfDocument? = null
    private var loadJob: Job? = null
    private var openGeneration = 0L
    private var pageCount = 0
    private var pageWidths = FloatArray(0)
    private var pageHeights = FloatArray(0)
    private var maxPageHeight = 0f

    /**
     * Copy of `pdfData` or of an asset on disk: `PdfRenderer` needs a seekable
     * file descriptor, which neither bytes nor a (possibly compressed) APK
     * asset can provide.
     */
    private var dataFile: File? = null

    private var activeUnlockCanceller: (() -> Unit)? = null

    private val initialOpen = Runnable {
        if (!disposed && openGeneration == 0L) {
            openDocument(passwordParam(), result = null)
        }
    }

    // ---------------------------------------------------------------- layout
    private val fitPolicy = getFitPolicy(params)
    private var pageMode = getPageMode(params)

    /**
     * The page a jump was aimed at. While its pair is shown it is the current
     * page, which otherwise is the first of the pair.
     */
    private var pinnedPage: Int? = null

    /**
     * The page of a jump that has not arrived. PdfView first measures the pages
     * on the way, and reports the ones it still shows until then.
     */
    private var jumpTarget: Int? = null
    private var changingLayout = false
    private var pageAlignment = getPageAlignment(params)
    private var minZoomFactor = getFloat(params, "minZoom", DEFAULT_MIN_ZOOM)
    private var maxZoomFactor = getFloat(params, "maxZoom", DEFAULT_MAX_ZOOM)

    /** Absolute zoom of "page fitted per [fitPolicy]"; 0 until measured. */
    private var fitZoom = 0f
    private var lastRelativeScale = 1f
    private var lastFitWidth = 0
    private var lastFitHeight = 0
    private var applyingFitZoom = false
    private var hasAppliedInitialFit = false
    private var defaultPage = getInt(params, "defaultPage")
    private var firstContentLoaded = false
    private var stallRestarts = 0
    private val stallCheck = Runnable { restartStalledLoad() }
    private var currentPage = -1
    private var lastDrawTime = 0L
    private val onDrawArgs: MutableMap<String, Any> = HashMap()

    // ---------------------------------------------------------------- behaviour
    private val showScrollIndicators = getBoolean(params, "showScrollIndicators")
    private var enableSwipe = getBoolean(params, "enableSwipe", true)
    private var preventLinkNavigation = getBoolean(params, "preventLinkNavigation")
    private var enableTextSelection =
        getBoolean(params, "enableTextSelection", DEFAULT_ENABLE_TEXT_SELECTION)
    private var enableCopy = getBoolean(params, "enableCopy", DEFAULT_ENABLE_COPY)
    private var enableDoubleTap = getBoolean(params, "enableDoubleTap", true)

    private val containerAttachListener = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(v: View) {
            scheduleStallCheck()
        }

        override fun onViewDetachedFromWindow(v: View) = Unit
    }

    private val containerLayoutListener =
        View.OnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            if ((right - left) != (oldRight - oldLeft) || (bottom - top) != (oldBottom - oldTop)) {
                pdfView?.let {
                    if (!applyPagesPerRow(it)) {
                        applyFitZoom(it)
                        showPinnedPage(it)
                    }
                }
                if (oldRight - oldLeft <= 0 || oldBottom - oldTop <= 0) {
                    // First real size: give the load a fresh window to show content.
                    scheduleStallCheck()
                }
            }
        }

    /** Active color transform, or null for light mode. */
    private var colorMatrix: FloatArray? = null
    private var requestedBackgroundColor: Int? = null

    // ---------------------------------------------------------------- text layer
    private class SearchMatch(val page: Int, val bounds: List<RectF>, val text: String)

    /** Whether this device's renderer can search / select (see [ViewportMath.textLayerAvailable]). */
    private val textLayerAvailable: Boolean =
        ViewportMath.textLayerAvailable(Build.VERSION.SDK_INT, sExtensionVersion())

    /**
     * Whether the renderer can open a document with a password. Same platform
     * requirement as the text layer (LoadParams: Android 15, or S extension
     * 13). Found on the Android 9 emulator: there, a wrong password fails
     * normally but an open that would succeed with a password never returns.
     */
    private val passwordOpenAvailable: Boolean = textLayerAvailable

    private var searchMatches: List<SearchMatch> = emptyList()
    private var currentSearchIndex = -1
    private var searchJob: Job? = null
    private var lastReportedSelectionText: String? = null

    init {
        methodChannel.setMethodCallHandler(this)

        if (getBoolean(params, "swipeHorizontal")) {
            Log.w(
                TAG,
                "swipeHorizontal is not supported by the androidx.pdf engine; pages scroll " +
                    "vertically. Add flutter_pdfview_android_pdfium for horizontal paging.",
            )
        }

        if (getBoolean(params, "rtl")) {
            Log.w(
                TAG,
                "rtl is not supported by the androidx.pdf engine; pages are shown " +
                    "from left to right.",
            )
        }

        requestedBackgroundColor = (params["backgroundColor"] as? Number)?.toInt()
        colorMatrix = matrixForColorMode(params["colorMode"] as? String)

        installContainerListeners()
        pdfView = createPdfView()
        annotationLayer.show(params["annotations"])
        container.addView(
            annotationLayer,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        container.addOnAttachStateChangeListener(followPagesWhileAttached)
        if (container.isAttachedToWindow) {
            container.viewTreeObserver.addOnPreDrawListener(followPages)
        }
        // Defer until Dart attaches its MethodChannel handler in onPlatformViewCreated.
        mainHandler.post(initialOpen)
    }

    private fun createPdfView(): PdfView {
        val view = PdfView(pdfContext, null, 0)
        container.addView(
            view,
            0,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        applyPagePlacement(view)
        if (!showScrollIndicators) {
            hideFastScroller(view)
        }
        applyColorTheme(view)
        installPdfViewListeners(view)
        return view
    }

    private fun replacePdfView(): PdfView {
        container.removeView(pdfView)
        return createPdfView().also {
            pdfView = it
            annotationLayer.invalidate()
        }
    }

    /**
     * Where [page] is drawn now. Asked at draw time rather than kept from the last
     * viewport callback: PdfView can move pages without one, for example when it
     * learns their real size.
     */
    private fun placeOf(page: Int): PagePlace? {
        val view = pdfView ?: return null
        if (page !in 0 until pageCount) return null
        val width = pageWidths[page]
        val height = pageHeights[page]
        if (width <= 0f || height <= 0f) return null
        val corner = view.pdfToViewPoint(PdfPoint(page, 0f, 0f)) ?: return null
        val zoom = view.zoom
        val left = view.left + corner.x
        val top = view.top + corner.y
        return PagePlace(RectF(left, top, left + width * zoom, top + height * zoom), zoom)
    }

    override fun getView(): View = container

    // ================================================================ loading

    private fun passwordParam(): String? = (params["password"] as? String)?.takeIf { it.isNotEmpty() }

    /**
     * URI of the document to open. `pdfData` and Flutter assets are written to
     * a private file first (once per view; deleted on dispose).
     */
    private suspend fun documentUri(): Uri? {
        val filePath = params["filePath"] as? String
        if (filePath != null) {
            return getURI(filePath)
        }
        val existing = dataFile
        if (existing != null && existing.exists()) {
            return Uri.fromFile(existing)
        }
        val assetPath = params["assetPath"] as? String
        val data = params["pdfData"] as? ByteArray
        if (assetPath == null && data == null) return null
        val pendingFile = AtomicReference<File?>()
        try {
            val file = withContext(Dispatchers.IO) {
                val dir = File(context.cacheDir, DATA_DIR).apply { mkdirs() }
                val temp = File.createTempFile("pdfview_${viewId}_", ".pdf", dir)
                pendingFile.set(temp)
                if (assetPath != null) {
                    val input = try {
                        context.assets.open(assetLookupKey(assetPath))
                    } catch (e: java.io.FileNotFoundException) {
                        throw java.io.FileNotFoundException(assetNotFoundMessage(assetPath))
                    }
                    input.use {
                        FileOutputStream(temp).use { output -> it.copyTo(output) }
                    }
                } else {
                    temp.writeBytes(data!!)
                }
                temp
            }
            if (disposed) {
                return null
            }
            dataFile = file
            pendingFile.set(null)
            return Uri.fromFile(file)
        } finally {
            pendingFile.getAndSet(null)?.delete()
        }
    }

    private fun isActiveOpen(generation: Long): Boolean = !disposed && generation == openGeneration

    private fun closeQuietly(doc: PdfDocument, reason: String) {
        try {
            doc.close()
        } catch (e: Exception) {
            Log.w(TAG, "$reason: close document", e)
        }
    }

    // androidx.pdf does not guard a document's pages against simultaneous requests: one can
    // close a page that another is drawing, which leaves it blank or with a default size.
    private fun newLoader() = SandboxedPdfLoader(context, Dispatchers.IO.limitedParallelism(1))

    private fun openDocument(password: String?, result: Result?) {
        val generation = ++openGeneration
        activeUnlockCanceller?.invoke()
        loadJob?.cancel()

        var settled = false
        lateinit var cancelThis: () -> Unit
        fun settle(success: Boolean) {
            if (!settled) {
                settled = true
                if (activeUnlockCanceller === cancelThis) {
                    activeUnlockCanceller = null
                }
                result?.success(success)
            }
        }
        cancelThis = { settle(false) }
        if (result != null) {
            activeUnlockCanceller = cancelThis
        }

        loadJob = scope.launch {
            var opened: PdfDocument? = null
            try {
                val uri = documentUri()
                if (!isActiveOpen(generation)) {
                    settle(false)
                    return@launch
                }
                if (uri == null) {
                    reportError("cannot create document: No filePath, assetPath or pdfData provided.")
                    settle(false)
                    return@launch
                }
                // Never hand a password to a renderer that cannot use one (it
                // would hang); an unencrypted file still opens without it.
                val effectivePassword = if (passwordOpenAvailable) password else null
                Log.i(
                    TAG,
                    "Opening $uri (password: ${password != null}, used: ${effectivePassword != null})",
                )
                // NonCancellable ensures a doc returned right at cancellation is recorded and closed.
                val doc = withContext(NonCancellable) {
                    newLoader().openDocument(uri, effectivePassword).also { opened = it }
                }
                Log.i(TAG, "Opened document: ${doc.pageCount} pages")
                if (!isActiveOpen(generation)) {
                    settle(false)
                    return@launch
                }
                val infos = doc.getPageInfos(0 until doc.pageCount)
                if (!isActiveOpen(generation)) {
                    settle(false)
                    return@launch
                }
                opened = null
                onDocumentOpened(doc, infos)
                settle(true)
            } catch (e: CancellationException) {
                settle(false)
                throw e
            } catch (e: PdfPasswordException) {
                Log.i(TAG, "Password required or incorrect: ${e.message}")
                if (isActiveOpen(generation)) {
                    if (password != null && !passwordOpenAvailable) {
                        reportError(PASSWORD_UNSUPPORTED_MESSAGE)
                    } else {
                        notifyPasswordRequired(passwordSupplied = !password.isNullOrEmpty())
                        reportError(e.toString())
                    }
                }
                settle(false)
            } catch (e: java.io.FileNotFoundException) {
                Log.w(TAG, "openDocument", e)
                if (isActiveOpen(generation)) {
                    reportError(e.message ?: e.toString())
                }
                settle(false)
            } catch (e: Exception) {
                Log.w(TAG, "openDocument", e)
                if (isActiveOpen(generation)) {
                    reportError(e.toString())
                }
                settle(false)
            } finally {
                opened?.let { closeQuietly(it, "openDocument") }
            }
        }
    }

    private fun onDocumentOpened(opened: PdfDocument, infos: List<PdfDocument.PageInfo>) {
        var view = pdfView ?: run {
            closeQuietly(opened, "onDocumentOpened")
            return
        }
        val previous = document
        document = opened
        pageCount = opened.pageCount
        pageWidths = FloatArray(pageCount)
        pageHeights = FloatArray(pageCount)
        for (info in infos) {
            if (info.pageNum in 0 until pageCount) {
                pageWidths[info.pageNum] = info.width.toFloat()
                pageHeights[info.pageNum] = info.height.toFloat()
            }
        }
        maxPageHeight = pageHeights.maxOrNull() ?: 0f

        firstContentLoaded = false
        stallRestarts = 0
        hasAppliedInitialFit = false
        if (previous != null) {
            lastRelativeScale = 1f
        }
        lastFitWidth = 0
        lastFitHeight = 0
        currentPage = -1

        if (previous != null) {
            // Detach the old PdfView before closing previous so onDetachedFromWindow() cancels its tile jobs first.
            view = replacePdfView()
            closeQuietly(previous, "onDocumentOpened")
        }
        pinnedPage = null
        jumpTarget = null
        view.pagesPerRow = resolvePagesPerRow()
        view.pdfDocument = opened
        // After the document is attached: PdfView rejects highlight changes
        // while it has none.
        clearSearchState(notify = false)
        applyFitZoom(view)
        Log.i(
            TAG,
            "Document attached: view ${container.width}x${container.height}, fitZoom=$fitZoom, " +
                "attached=${view.isAttachedToWindow}",
        )

        methodChannel.invokeMethod("onLoadComplete", mapOf("pages" to pageCount))
        scheduleStallCheck()
    }

    /**
     * Seen on the emulators: PdfView sometimes never reports first content
     * for a document, even while attached and laid out, and setting the
     * document again does not always help. Once the view is attached and has
     * a size, a load that has reported nothing after [STALL_CHECK_MS] is
     * restarted once by setting the document again; if that also reports
     * nothing, the first render is completed here. The document is open and
     * measured by then, which is what `onRender` has always meant (1.x fired
     * it after the initial layout), and search and navigation work on the
     * document either way.
     */
    private fun scheduleStallCheck() {
        mainHandler.removeCallbacks(stallCheck)
        if (disposed || firstContentLoaded || document == null) return
        mainHandler.postDelayed(stallCheck, STALL_CHECK_MS)
    }

    private fun restartStalledLoad() {
        val view = pdfView ?: return
        val doc = document ?: return
        if (disposed || firstContentLoaded || view.pdfDocument !== doc) return
        if (!view.isAttachedToWindow || container.width <= 0 || container.height <= 0) {
            // Not showable yet: attach and layout reschedule the check.
            return
        }
        if (stallRestarts >= MAX_STALL_RESTARTS) {
            Log.w(TAG, "No first content after $stallRestarts restart(s); completing the first render")
            onFirstContentLoad()
            return
        }
        stallRestarts++
        Log.i(TAG, "No first content yet; recreating PdfView (restart $stallRestarts)")
        // PdfView.setPdfDocument(null) is a no-op; recreate the view to restart rendering.
        val replacement = replacePdfView()
        hasAppliedInitialFit = false
        replacement.pagesPerRow = resolvePagesPerRow()
        replacement.pdfDocument = doc
        applyFitZoom(replacement)
        replacement.invalidate()
        scheduleStallCheck()
    }

    private fun onFirstContentLoad() {
        val view = pdfView ?: return
        if (disposed || document == null || firstContentLoaded) return
        Log.i(TAG, "First content loaded")
        mainHandler.removeCallbacks(stallCheck)
        // Re-apply before flipping firstContentLoaded to override PdfView.setInitialZoomScroll().
        applyFitZoom(view)
        firstContentLoaded = true
        if (defaultPage > 0 && pageCount > 0) {
            val page = defaultPage.coerceIn(0, pageCount - 1)
            jumpTarget = page
            pinnedPage = page
            // Before the scroll, which may arrive at once: the page before this one
            // can still show above it, and is then the first visible page.
            updateCurrentPage(view, force = true)
            view.scrollToPage(page)
        } else {
            updateCurrentPage(view, force = true)
        }
        methodChannel.invokeMethod("onRender", mapOf("pages" to pageCount))
    }

    // ================================================================ listeners

    private fun installPdfViewListeners(view: PdfView) {
        view.addOnFirstContentLoadListener {
            if (pdfView === view) onFirstContentLoad()
        }

        view.addOnViewportChangedListener(object : PdfView.OnViewportChangedListener {
            override fun onViewportChanged(
                firstVisiblePage: Int,
                visiblePagesCount: Int,
                pageLocations: SparseArray<RectF>,
                zoomLevel: Float,
            ) {
                if (disposed || pdfView !== view || refreshingPages) return
                annotationLayer.invalidate()
                refreshPagesSoon()
                // Ignore PdfView.onLayout() resize zoom before containerLayoutListener re-fits.
                if (!applyingFitZoom &&
                    firstContentLoaded &&
                    hasAppliedInitialFit &&
                    fitZoom > 0f &&
                    container.width == lastFitWidth &&
                    container.height == lastFitHeight &&
                    zoomLevel.isFinite() &&
                    zoomLevel > 0f
                ) {
                    lastRelativeScale = ViewportMath.toRelativeScale(zoomLevel, fitZoom)
                }
                updateCurrentPage(view, firstVisiblePage, pageLocations)
                reportDraw(view)
            }
        })

        view.requestFailedListener = object : PdfView.EventListener {
            override fun onEvent(event: PdfTrackingEvent) {
                if (disposed || pdfView !== view) return
                val failure = event as? RequestFailureEvent ?: return
                val requestError = failure.exception as? RequestFailedException
                val page = requestError?.requestMetadata?.pageRange?.first
                    ?: currentPage.coerceAtLeast(0)
                val error = (requestError?.throwable ?: failure.exception).toString()
                methodChannel.invokeMethod("onPageError", mapOf("page" to page, "error" to error))
            }
        }

        view.setLinkClickListener(object : PdfView.LinkClickListener {
            override fun onLinkClicked(externalLink: ExternalLink): Boolean {
                handleExternalLink(externalLink.uri.toString())
                // Always handled here: only http(s) is opened, and only when the
                // app has not asked to handle links itself.
                return true
            }
        })

        view.addOnSelectionChangedListener(object : PdfView.OnSelectionChangedListener {
            override fun onSelectionChanged(newSelection: Selection?) {
                if (pdfView === view) onSelectionChanged(view, newSelection)
            }
        })

        view.addSelectionMenuItemPreparer(object : PdfView.SelectionMenuItemPreparer {
            override fun onPrepareSelectionMenuItems(components: MutableList<ContextMenuComponent>) {
                if (!enableCopy) {
                    components.removeAll { it.key in COPY_MENU_KEYS }
                }
            }
        })
    }

    private fun isNearSelectionHandle(x: Float, y: Float): Boolean {
        val view = pdfView ?: return false
        val selection = view.currentSelection as? TextSelection ?: return false
        val first = selection.bounds.firstOrNull() ?: return false
        val last = selection.bounds.last()
        val touch = view.viewToPdfPoint(x - view.left, y - view.top) ?: return false
        // Match the handle targets in androidx.pdf's SelectionStateManager.
        val size = (48 * view.resources.displayMetrics.density).roundToInt() / view.zoom
        return (touch.pageNum == first.pageNum &&
            touch.x >= first.left - size && touch.x < first.left &&
            touch.y >= first.bottom && touch.y < first.bottom + size) ||
            (touch.pageNum == last.pageNum &&
                touch.x >= last.right && touch.x < last.right + size &&
                touch.y >= last.bottom && touch.y < last.bottom + size)
    }

    private fun restartPinch(event: MotionEvent) {
        val view = pdfView ?: return
        val remainingIndex = 1 - event.actionIndex
        val properties = MotionEvent.PointerProperties()
        val coords = MotionEvent.PointerCoords()
        event.getPointerProperties(remainingIndex, properties)
        event.getPointerCoords(remainingIndex, coords)
        coords.x -= view.left
        coords.y -= view.top
        val down = MotionEvent.obtain(
            event.downTime, event.eventTime, MotionEvent.ACTION_DOWN, 1,
            arrayOf(properties), arrayOf(coords), event.metaState, event.buttonState,
            event.xPrecision, event.yPrecision, event.deviceId, event.edgeFlags,
            event.source, event.flags,
        )
        try {
            view.dispatchTouchEvent(down)
        } finally {
            down.recycle()
        }
    }

    private fun reportPageTap(event: MotionEvent) {
        val view = pdfView ?: return
        // PdfView counts in points of the page as shown, from its top left.
        val point = view.viewToPdfPoint(event.x - view.left, event.y - view.top) ?: return
        methodChannel.invokeMethod(
            "onPageTap",
            mapOf("page" to point.pageNum, "x" to point.x.toDouble(), "y" to point.y.toDouble()),
        )
    }

    private fun installContainerListeners() {
        val tapDetector = GestureDetector(
            context,
            object : GestureDetector.SimpleOnGestureListener() {
                override fun onSingleTapConfirmed(e: MotionEvent): Boolean {
                    if (!disposed) {
                        methodChannel.invokeMethod("onTap", null)
                        reportPageTap(e)
                    }
                    return false
                }

                override fun onDoubleTap(e: MotionEvent): Boolean {
                    if (!enableDoubleTap) {
                        // PdfView has no switch for it. Without its first tap,
                        // the second one is the start of a new gesture.
                        cancelPdfViewTouch(e)
                    }
                    return false
                }
            },
        )
        val touchSlop = ViewConfiguration.get(context).scaledTouchSlop.toFloat()
        var swipeDownX = 0f
        var swipeDownY = 0f
        var blockingSwipe = false
        var draggingSelectionHandle = false
        container.interceptor = { event ->
            tapDetector.onTouchEvent(event)
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                // From here on the reader decides where to go.
                jumpTarget = null
            }
            if (enableSwipe) {
                blockingSwipe = false
                draggingSelectionHandle = false
                false
            } else {
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        swipeDownX = event.x
                        swipeDownY = event.y
                        blockingSwipe = false
                        draggingSelectionHandle = isNearSelectionHandle(event.x, event.y)
                        false
                    }
                    MotionEvent.ACTION_POINTER_DOWN -> {
                        if (blockingSwipe && event.pointerCount == 2) {
                            // Restore the down cancelled when the one-finger swipe was blocked.
                            restartPinch(event)
                            blockingSwipe = false
                        }
                        blockingSwipe
                    }
                    MotionEvent.ACTION_POINTER_UP -> {
                        if (event.pointerCount == 2) {
                            val remainingIndex = 1 - event.actionIndex
                            swipeDownX = event.getX(remainingIndex)
                            swipeDownY = event.getY(remainingIndex)
                        }
                        blockingSwipe
                    }
                    MotionEvent.ACTION_MOVE -> {
                        if (blockingSwipe) {
                            true
                        } else if (event.pointerCount > 1 || draggingSelectionHandle) {
                            false
                        } else if (kotlin.math.abs(event.x - swipeDownX) > touchSlop ||
                            kotlin.math.abs(event.y - swipeDownY) > touchSlop
                        ) {
                            blockingSwipe = true
                            cancelPdfViewTouch(event)
                            true
                        } else {
                            false
                        }
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        val wasBlocking = blockingSwipe
                        blockingSwipe = false
                        draggingSelectionHandle = false
                        wasBlocking
                    }
                    else -> blockingSwipe
                }
            }
        }

        container.addOnAttachStateChangeListener(containerAttachListener)
        container.addOnLayoutChangeListener(containerLayoutListener)
    }

    /** Ends the gesture the `PdfView` is following, without its effect. */
    private fun cancelPdfViewTouch(event: MotionEvent) {
        val cancel = MotionEvent.obtain(event).apply {
            action = MotionEvent.ACTION_CANCEL
        }
        try {
            pdfView?.dispatchTouchEvent(cancel)
        } finally {
            cancel.recycle()
        }
    }

    private fun updateCurrentPage(
        view: PdfView,
        firstVisiblePage: Int = view.firstVisiblePage,
        pageLocations: SparseArray<RectF>? = null,
        force: Boolean = false,
    ) {
        if (pageCount <= 0 || changingLayout) return
        // After a resize PdfView changes its zoom before its scroll position, and
        // reports pages in between. The pages are fitted to the new size next.
        if (hasAppliedInitialFit &&
            (container.width != lastFitWidth || container.height != lastFitHeight)
        ) {
            return
        }
        val pairs = view.pagesPerRow == 2
        var page = jumpTarget ?: if (pairs) pinnedPage ?: firstVisiblePage else firstVisiblePage
        if (pageLocations != null && pageLocations.size() > 0) {
            val n = pageLocations.size()
            val pages = IntArray(n)
            val tops = FloatArray(n)
            val bottoms = FloatArray(n)
            for (i in 0 until n) {
                pages[i] = pageLocations.keyAt(i)
                val rect = pageLocations.valueAt(i)
                tops[i] = rect.top
                bottoms[i] = rect.bottom
            }
            val height = view.height.toFloat()
            jumpTarget?.let { target ->
                val arrived = ViewportMath.jumpArrived(
                    target, view.pagesPerRow, pageCount, pages, tops, bottoms, height,
                )
                if (!arrived) return
                jumpTarget = null
            }
            page = if (pairs) {
                ViewportMath.currentPageOfPairs(
                    pages, tops, bottoms, height, firstVisiblePage, pinnedPage,
                )
            } else {
                ViewportMath.mostVisiblePage(pages, tops, bottoms, height, firstVisiblePage)
            }
        }
        page = page.coerceIn(0, pageCount - 1)
        if (page != pinnedPage) {
            pinnedPage = null
        }
        if ((page != currentPage || force) && firstContentLoaded) {
            currentPage = page
            methodChannel.invokeMethod(
                "onPageChanged",
                mapOf("page" to page, "total" to pageCount),
            )
        }
    }

    private fun reportDraw(view: PdfView) {
        // Monotonic: a wall-clock rollback would otherwise suppress onDraw.
        val now = SystemClock.uptimeMillis()
        if (now - lastDrawTime < DRAW_THROTTLE_MS) return
        lastDrawTime = now
        onDrawArgs.clear()
        onDrawArgs["pdfXOffset"] = -view.scrollX / displayDensity
        onDrawArgs["pdfYOffset"] = -view.scrollY / displayDensity
        onDrawArgs["pdfScale"] = ViewportMath.toRelativeScale(view.zoom, fitZoom)
        methodChannel.invokeMethod("onDraw", onDrawArgs)
    }

    private fun handleExternalLink(uri: String) {
        if (disposed) return
        if (!preventLinkNavigation && isBrowserScheme(Uri.parse(uri).scheme)) {
            // Only browser links are launched: file:// throws on API 24+, and
            // intent:// / content:// can reach host-app components.
            try {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri))
                    .addCategory(Intent.CATEGORY_BROWSABLE)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
            } catch (e: ActivityNotFoundException) {
                Log.w(TAG, "No activity for link $uri", e)
            } catch (e: RuntimeException) {
                Log.w(TAG, "Failed to open link $uri", e)
            }
        }
        methodChannel.invokeMethod("onLinkHandler", uri)
    }

    // ================================================================ zoom / placement

    private inline fun withApplyingFitZoom(block: () -> Unit) {
        applyingFitZoom = true
        try {
            block()
        } finally {
            applyingFitZoom = false
        }
    }

    /**
     * Runs [change] and scrolls so that the middle of the view stays the same:
     * setting PdfView's zoom leaves its scroll position in pixels, which is then
     * another place in the document. With [keepTop], a view at the top stays there.
     */
    private inline fun keepingPlace(view: PdfView, keepTop: Boolean, change: () -> Unit) {
        val zoom = view.zoom
        val x = view.scrollX
        val y = view.scrollY
        val wasChanging = changingLayout
        // The pages seen between the two steps are not where the reader is.
        changingLayout = true
        try {
            change()
        } finally {
            changingLayout = wasChanging
        }
        val ratio = view.zoom / zoom
        if (!firstContentLoaded || ratio == 1f) return
        view.scrollTo(
            ViewportMath.scrollAfterZoom(x, view.width, ratio),
            if (keepTop && y <= 0) y else ViewportMath.scrollAfterZoom(y, view.height, ratio),
        )
    }

    private fun clampRelativeScale(scale: Float): Float =
        scale.coerceIn(minZoomFactor.coerceAtMost(maxZoomFactor), maxZoomFactor)

    private fun resolvePagesPerRow(): Int =
        ViewportMath.pagesPerRow(pageMode, pageCount, container.width, displayDensity)

    /**
     * Shows one or two pages side by side, after [pageMode] or the width of the
     * view changed. The current page stays current, what was at the top of the
     * view stays there, and the zoom stays the same relative to the fitted size.
     * Returns whether anything changed.
     */
    private fun applyPagesPerRow(view: PdfView): Boolean {
        val pagesPerRow = resolvePagesPerRow()
        if (pagesPerRow == view.pagesPerRow) return false
        val page = currentPage
        val scale = lastRelativeScale
        val place = placeOnPage(view, page)
        changingLayout = true
        try {
            withApplyingFitZoom { view.pagesPerRow = pagesPerRow }
            lastRelativeScale = scale
            applyFitZoom(view)
            place?.let { scrollToPlace(view, page, it) }
        } finally {
            changingLayout = false
        }
        pinnedPage = page.takeIf { it >= 0 }
        return true
    }

    /** The place on [page], in points, at the middle of the top of the view. */
    private fun placeOnPage(view: PdfView, page: Int): PointF? {
        if (!firstContentLoaded || page < 0) return null
        val corner = view.pdfToViewPoint(PdfPoint(page, 0f, 0f)) ?: return null
        return PointF((view.width / 2f - corner.x) / view.zoom, -corner.y / view.zoom)
    }

    /** Undoes [placeOnPage] at another zoom, keeping the page in view. */
    private fun scrollToPlace(view: PdfView, page: Int, place: PointF) {
        val corner = view.pdfToViewPoint(PdfPoint(page, 0f, 0f)) ?: return
        val x = place.x.coerceIn(0f, pageWidths[page])
        val y = ViewportMath.topInside(place.y, pageHeights[page], view.height / view.zoom)
        view.scrollBy(
            (corner.x + x * view.zoom - view.width / 2f).roundToInt(),
            (corner.y + y * view.zoom).roundToInt(),
        )
    }

    /**
     * Scrolls to the pinned page when a smaller view no longer shows it: while all
     * pages of a document fit, any of them can be current without being at the top.
     */
    private fun showPinnedPage(view: PdfView) {
        val page = pinnedPage ?: return
        val top = view.pdfToViewPoint(PdfPoint(page, 0f, 0f))?.y ?: return
        val bottom = top + pageHeights[page] * view.zoom
        if (top >= view.height / 2f || bottom <= view.height / 2f) {
            view.scrollBy(0, top.roundToInt())
        }
    }

    private fun applyFitZoom(view: PdfView) {
        val width = container.width
        val height = container.height
        val rowWidth = ViewportMath.rowWidth(
            pageWidths, view.pagesPerRow, view.horizontalPageSpacing.toFloat(),
        )
        val newFit = ViewportMath.fitZoom(fitPolicy, width, height, rowWidth, maxPageHeight)
        if (newFit <= 0f) return
        val relative = clampRelativeScale(
            if (lastRelativeScale.isFinite() && lastRelativeScale > 0f) lastRelativeScale else 1f,
        )
        fitZoom = newFit
        lastRelativeScale = relative
        lastFitWidth = width
        lastFitHeight = height
        keepingPlace(view, keepTop = true) {
            withApplyingFitZoom {
                applyZoomLimits(view)
                zoomTo(view, ViewportMath.toViewZoom(relative, fitZoom))
            }
        }
        hasAppliedInitialFit = true
    }

    /**
     * Sets the zoom of [view], fetches the pages at it and redraws. PdfView's zoom
     * setter does neither, so the page would stay at the old zoom until something
     * else does, while the marks above it follow the new zoom at once.
     */
    private fun zoomTo(view: PdfView, zoom: Float) {
        view.zoom = zoom
        refreshPages(view)
        view.invalidate()
    }

    /**
     * Makes PdfView fetch its pages at the current zoom. After a change it does so
     * only when the view also moved vertically or shows other pages, which a zoom
     * at the top of the document does not do: a page could then stay blank. Moving
     * one pixel and back counts as moving. PdfView keeps the scroll position inside
     * the document, so this goes up where it cannot go down.
     */
    private fun refreshPages(view: PdfView) {
        val x = view.scrollX
        val y = view.scrollY
        refreshingPages = true
        try {
            view.scrollTo(x, y + 1)
            if (view.scrollY == y) view.scrollTo(x, y - 1)
            view.scrollTo(x, y)
        } finally {
            refreshingPages = false
        }
    }

    /** True while [refreshPages] moves the view, which is not the reader moving. */
    private var refreshingPages = false

    private val pageRefresh = Runnable {
        val view = pdfView
        if (!disposed && view != null) refreshPages(view)
    }

    /**
     * Refreshes the pages a few times after the view moved. PdfView fetches no
     * page while it is still measuring the pages around the view, and does not
     * look again when it is done: the page shown could stay blank until the
     * reader scrolled. It does not say when it is done, so this looks again later.
     */
    private fun refreshPagesSoon() {
        mainHandler.removeCallbacks(pageRefresh)
        for (delay in PAGE_REFRESH_DELAYS_MS) mainHandler.postDelayed(pageRefresh, delay)
    }

    private fun applyZoomLimits(view: PdfView) {
        lastRelativeScale = clampRelativeScale(lastRelativeScale)
        if (fitZoom <= 0f) return
        val min = ViewportMath.toViewZoom(minZoomFactor.coerceAtMost(maxZoomFactor), fitZoom)
        val max = ViewportMath.toViewZoom(maxZoomFactor, fitZoom)
        view.minZoom = min
        // PdfView raises a minimum below 0.5, and throws on the next pinch or
        // double tap if its maximum is then smaller.
        view.maxZoom = maxOf(max, view.minZoom)
        val clampedZoom = view.zoom.coerceIn(min, max)
        if (clampedZoom != view.zoom) {
            keepingPlace(view, keepTop = false) {
                withApplyingFitZoom { zoomTo(view, clampedZoom) }
            }
        }
    }

    private fun applyPagePlacement(view: PdfView) {
        view.verticalAlignment = if (pageAlignment == PageAlignment.TOP) {
            PdfView.VERTICAL_ALIGNMENT_TOP
        } else {
            PdfView.VERTICAL_ALIGNMENT_CENTER
        }
        val spacingDp = resolvePageSpacingDp(
            autoSpacing = getBoolean(params, "autoSpacing", true),
            spacing = getIntOrNull(params, "spacing"),
        )
        if (spacingDp != null) {
            view.verticalPageSpacing = (spacingDp * displayDensity).toInt()
            view.horizontalPageSpacing = view.verticalPageSpacing
        }
    }

    private fun hideFastScroller(view: PdfView) {
        view.fastScrollVerticalThumbDrawable = ColorDrawable(Color.TRANSPARENT)
        view.fastScrollPageIndicatorBackgroundDrawable = ColorDrawable(Color.TRANSPARENT)
    }

    // ================================================================ color

    /**
     * Applies [colorMatrix] as a hardware-layer color filter, compensating the
     * gutter background so it still shows the color Dart asked for (the matrix is
     * an involution). Same approach as the PDFium engine.
     *
     * Sepia can only darken, so there the background is drawn by the container,
     * outside the filtered layer. Without one it is the color of the paper.
     */
    private fun applyColorTheme(target: PdfView? = pdfView) {
        val view = target ?: return
        val matrix = colorMatrix
        val sepia = matrix === PdfColorMatrix.SEPIA
        container.setBackgroundColor(
            if (sepia) requestedBackgroundColor ?: PdfColorMatrix.SEPIA_PAPER else Color.TRANSPARENT,
        )
        if (matrix != null) {
            view.setLayerType(View.LAYER_TYPE_HARDWARE, colorFilterPaint(matrix))
            view.setBackgroundColor(
                requestedBackgroundColor?.takeIf { !sepia }
                    ?.let { PdfColorMatrix.transformColor(it, matrix) }
                    ?: Color.TRANSPARENT,
            )
        } else {
            view.setLayerType(View.LAYER_TYPE_NONE, null)
            view.setBackgroundColor(requestedBackgroundColor ?: Color.TRANSPARENT)
        }
        view.invalidate()
    }

    /** Paint that applies [matrix] as a color filter, for layers and saveLayer. */
    private fun colorFilterPaint(matrix: FloatArray) = Paint().apply {
        colorFilter = ColorMatrixColorFilter(ColorMatrix(matrix.copyOf()))
    }

    private fun matrixForColorMode(mode: String?): FloatArray? =
        when (mode) {
            "dark" -> PdfColorMatrix.LUMINANCE_INVERT
            "sepia" -> PdfColorMatrix.SEPIA
            else -> null
        }

    // ================================================================ method channel

    override fun onMethodCall(methodCall: MethodCall, result: Result) {
        if (disposed) {
            result.success(null)
            return
        }
        if (!textLayerAvailable && methodCall.method in TEXT_QUERY_METHODS) {
            textLayerUnsupported(result)
            return
        }
        when (methodCall.method) {
            "pageCount" -> result.success(pageCount)
            "currentPageSize" -> getCurrentPageSize(result)
            "getPosition" -> getPosition(result)
            "getScale" -> result.success(
                pdfView?.let { ViewportMath.toRelativeScale(it.zoom, fitZoom) } ?: 1f,
            )
            "setPosition" -> setPosition(methodCall, result)
            "setScale" -> setScale(methodCall, result)
            "getScreenshot" -> getScreenshot(methodCall, result)
            "reload" -> {
                openDocument(passwordParam(), result = null)
                result.success(true)
            }
            "unlock" -> unlock(methodCall, result)
            "currentPage" -> result.success(currentPage.coerceAtLeast(0))
            "setPage" -> setPage(methodCall, result)
            "updateSettings" -> {
                @Suppress("UNCHECKED_CAST")
                applySettings(methodCall.arguments as? Map<String, Any?> ?: emptyMap())
                result.success(null)
            }
            "setZoomLimits" -> setZoomLimits(methodCall, result)
            "getLayoutFeatures" -> result.success(listOf("doublePage"))
            "isTextLayerSupported" -> result.success(textLayerAvailable)
            "searchText" -> searchText(methodCall, result)
            "nextMatch" -> result.success(
                activateMatch(ViewportMath.nextMatchIndex(currentSearchIndex, searchMatches.size)),
            )
            "previousMatch" -> result.success(
                activateMatch(
                    ViewportMath.previousMatchIndex(currentSearchIndex, searchMatches.size),
                ),
            )
            "setCurrentMatch" -> result.success(
                activateMatch(methodCall.argument<Number>("index")?.toInt() ?: -1),
            )
            "clearSearch" -> {
                clearSearchState(notify = true)
                result.success(null)
            }
            "getSelectedText" -> result.success(selectedText())
            "getSelectedTextAreas" -> result.success(selectedTextAreas())
            "clearSelection" -> {
                clearSelection()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun getCurrentPageSize(result: Result) {
        val page = currentPage.coerceAtLeast(0)
        if (pageCount == 0 || page >= pageCount) {
            result.error("INVALID_STATE", "No pages loaded", null)
            return
        }
        // Same unit as the PDFium engine: pixels at the fitted zoom.
        val zoom = if (fitZoom > 0f) fitZoom else 1f
        result.success(floatArrayOf(pageWidths[page] * zoom, pageHeights[page] * zoom))
    }

    private fun getPosition(result: Result) {
        val view = pdfView ?: run {
            result.error("INVALID_STATE", "PDFView disposed", null)
            return
        }
        // Negative scroll offsets, as AndroidPdfViewer reported them.
        result.success(
            floatArrayOf(-view.scrollX / displayDensity, -view.scrollY / displayDensity),
        )
    }

    private fun setPosition(call: MethodCall, result: Result) {
        val view = pdfView ?: run {
            result.success(false)
            return
        }
        val x = call.argument<Number>("xPos")?.toFloat() ?: 0f
        val y = call.argument<Number>("yPos")?.toFloat() ?: 0f
        jumpTarget = null
        view.scrollTo((-x * displayDensity).toInt(), (-y * displayDensity).toInt())
        result.success(true)
    }

    private fun setScale(call: MethodCall, result: Result) {
        val view = pdfView ?: run {
            result.success(false)
            return
        }
        val scale = call.argument<Number>("scale")?.toFloat() ?: 1f
        if (!scale.isFinite() || scale <= 0f) {
            result.error("INVALID_ARGS", "scale must be > 0", null)
            return
        }
        val clamped = clampRelativeScale(scale)
        lastRelativeScale = clamped
        if (fitZoom > 0f) {
            keepingPlace(view, keepTop = false) {
                withApplyingFitZoom {
                    zoomTo(view, ViewportMath.toViewZoom(clamped, fitZoom))
                }
            }
        }
        result.success(true)
    }

    private fun setZoomLimits(call: MethodCall, result: Result) {
        val min = call.argument<Number>("minZoom")?.toFloat() ?: 1f
        val mid = call.argument<Number>("midZoom")?.toFloat() ?: 1f
        val max = call.argument<Number>("maxZoom")?.toFloat() ?: 1f
        if (!min.isFinite() || !mid.isFinite() || !max.isFinite() ||
            min <= 0f || mid <= 0f || max <= 0f || min > mid || mid > max
        ) {
            result.error("INVALID_ARGS", "Expected 0 < minZoom ≤ midZoom ≤ maxZoom", null)
            return
        }
        // PdfView's double tap has its own targets, so midZoom is validated
        // for compatibility but has no effect.
        minZoomFactor = min
        maxZoomFactor = max
        pdfView?.let { applyZoomLimits(it) }
        result.success(true)
    }

    private fun setPage(call: MethodCall, result: Result) {
        val page = call.argument<Number>("page")?.toInt()
        val view = pdfView
        if (page == null || view == null) {
            result.success(false)
            return
        }
        if (!firstContentLoaded) {
            // Applied once the first content is laid out.
            defaultPage = page
            result.success(true)
            return
        }
        // PdfView has no instant/animated choice; withAnimation is accepted.
        val target = page.coerceIn(0, (pageCount - 1).coerceAtLeast(0))
        jumpToPage(view, target) { view.scrollToPage(target) }
        result.success(true)
    }

    /**
     * Runs [scroll], which brings [page] into view. Of two pages shown side by
     * side, that one becomes current.
     */
    private inline fun jumpToPage(view: PdfView, page: Int, scroll: () -> Unit) {
        pinnedPage = page
        jumpTarget = page
        scroll()
        if (view.pagesPerRow == 2) {
            // Reported here as well, because nothing scrolls when the page was on
            // screen already.
            pinnedPage = page
            updateCurrentPage(view)
        }
    }

    private fun unlock(call: MethodCall, result: Result) {
        val password = call.argument<String>("password")
        if (password == null) {
            result.error("INVALID_ARGS", "password is required", null)
            return
        }
        params["password"] = password
        openDocument(password.takeIf { it.isNotEmpty() }, result)
    }

    private fun notifyPasswordRequired(passwordSupplied: Boolean) {
        methodChannel.invokeMethod("onPasswordRequired", mapOf("incorrect" to passwordSupplied))
    }

    private fun reportError(message: String) {
        methodChannel.invokeMethod("onError", mapOf("error" to message))
    }

    private fun applySettings(settings: Map<String, Any?>) {
        val view = pdfView ?: return
        var colorThemeDirty = false
        for ((key, value) in settings) {
            when (key) {
                "enableSwipe" -> enableSwipe = getBoolean(settings, key, true)
                "colorMode" -> {
                    colorMatrix = matrixForColorMode(value as? String)
                    pdfContext = themedPdfContext(context, isDarkMode = value == "dark")
                    colorThemeDirty = true
                }
                "backgroundColor" -> {
                    requestedBackgroundColor = (value as? Number)?.toInt()
                    colorThemeDirty = true
                }
                "preventLinkNavigation" -> preventLinkNavigation = getBoolean(settings, key)
                "pageAlignment" -> {
                    pageAlignment = getPageAlignment(settings)
                    applyPagePlacement(view)
                }
                "pageMode" -> {
                    pageMode = getPageMode(settings)
                    applyPagesPerRow(view)
                }
                "maxZoom" -> maxZoomFactor = getFloat(settings, key, DEFAULT_MAX_ZOOM)
                "minZoom" -> minZoomFactor = getFloat(settings, key, DEFAULT_MIN_ZOOM)
                "password" -> {
                    params["password"] = value as? String
                    openDocument(passwordParam(), result = null)
                }
                "enableTextSelection" -> {
                    enableTextSelection =
                        getBoolean(settings, key, DEFAULT_ENABLE_TEXT_SELECTION)
                    if (!enableTextSelection) {
                        clearSelection()
                    }
                }
                "enableCopy" -> enableCopy = getBoolean(settings, key, DEFAULT_ENABLE_COPY)
                "enableDoubleTap" -> enableDoubleTap = getBoolean(settings, key, true)
                "annotations" -> annotationLayer.show(value)
                // pageFling / pageSnap only apply to horizontal paging, which
                // this engine does not have, as little as rtl; anything
                // unknown is ignored rather than failing the rebuild that sent it.
                else -> Unit
            }
        }
        if (settings.containsKey("minZoom") || settings.containsKey("maxZoom")) {
            applyZoomLimits(view)
        }
        if (colorThemeDirty) {
            applyColorTheme()
        }
    }

    // ================================================================ text layer

    private fun searchText(call: MethodCall, result: Result) {
        val query = call.argument<String>("query") ?: ""
        val caseSensitive = call.argument<Boolean>("caseSensitive") ?: false
        val doc = document
        searchJob?.cancel()
        if (query.isEmpty() || doc == null) {
            clearSearchState(notify = true)
            result.success(emptyList<Map<String, Any?>>())
            return
        }
        searchJob = scope.launch {
            val matches = try {
                findMatches(doc, query, caseSensitive)
            } catch (e: CancellationException) {
                result.success(emptyList<Map<String, Any?>>())
                throw e
            } catch (e: UnsupportedOperationException) {
                // The renderer refused despite the version check; report it as
                // the documented "no text layer" outcome, not a failure.
                Log.w(TAG, "searchText unsupported on this device", e)
                textLayerUnsupported(result)
                return@launch
            } catch (e: Exception) {
                Log.w(TAG, "searchText", e)
                result.error("SEARCH_FAILED", e.toString(), null)
                return@launch
            }
            if (disposed || document !== doc) {
                result.success(emptyList<Map<String, Any?>>())
                return@launch
            }
            searchMatches = matches
            if (matches.isEmpty()) {
                currentSearchIndex = -1
                applyHighlights(emptyList())
                reportSearchResultChanged(-1, 0)
                result.success(emptyList<Map<String, Any?>>())
                return@launch
            }
            // Activate the first hit so the user sees a result immediately.
            activateMatch(0)
            result.success(matches.indices.mapNotNull { matchMap(it) })
        }
    }

    private suspend fun findMatches(
        doc: PdfDocument,
        query: String,
        caseSensitive: Boolean,
    ): List<SearchMatch> {
        val matches = ArrayList<SearchMatch>()
        for (page in 0 until doc.pageCount) {
            // One page per request, so that pages can be drawn during a long search.
            val pageHits = doc.searchDocument(query, page..page).get(page) ?: continue
            if (pageHits.isEmpty()) continue
            // PdfRenderer searches case-insensitively; narrow the hits against
            // the page text when the caller asked for an exact-case match.
            val pageText = if (caseSensitive) {
                doc.getPageContent(page)?.textContents?.joinToString("") { it.text }
            } else {
                null
            }
            for (hit in pageHits) {
                if (caseSensitive &&
                    !ViewportMath.matchesCaseSensitively(pageText, hit.textStartIndex, query)
                ) {
                    continue
                }
                val text = pageText
                    ?.takeIf { hit.textStartIndex >= 0 && hit.textStartIndex + query.length <= it.length }
                    ?.substring(hit.textStartIndex, hit.textStartIndex + query.length)
                    ?: query
                matches.add(SearchMatch(page, hit.bounds.map { RectF(it) }, text))
            }
        }
        return matches
    }

    /** Makes match [index] current, highlights every match and scrolls to it. */
    private fun activateMatch(index: Int): Map<String, Any?>? {
        val view = pdfView ?: return null
        if (index !in searchMatches.indices) return null
        currentSearchIndex = index
        val highlights = ArrayList<Highlight>()
        searchMatches.forEachIndexed { i, match ->
            val color = if (i == index) CURRENT_MATCH_COLOR else MATCH_COLOR
            for (rect in match.bounds) {
                highlights.add(Highlight(PdfRect(match.page, rect), color))
            }
        }
        applyHighlights(highlights)
        val target = searchMatches[index]
        val first = target.bounds.firstOrNull()
        jumpToPage(view, target.page) {
            if (first != null) {
                view.scrollToPosition(PdfPoint(target.page, first.left, first.top))
            } else {
                view.scrollToPage(target.page)
            }
        }
        reportSearchResultChanged(index, searchMatches.size)
        return matchMap(index)
    }

    /**
     * Sets the search highlights. PdfView throws IllegalStateException when it
     * has no document attached, so this is a no-op until one is.
     */
    private fun applyHighlights(highlights: List<Highlight>) {
        val view = pdfView ?: return
        if (view.pdfDocument == null) return
        view.setHighlights(highlights)
    }

    private fun matchMap(index: Int): Map<String, Any?>? {
        val match = searchMatches.getOrNull(index) ?: return null
        return mapOf("pageIndex" to match.page, "matchIndex" to index, "text" to match.text)
    }

    private fun clearSearchState(notify: Boolean) {
        searchJob?.cancel()
        searchMatches = emptyList()
        currentSearchIndex = -1
        applyHighlights(emptyList())
        // Deliberately leaves any user text selection alone, like iOS.
        if (notify) {
            reportSearchResultChanged(-1, 0)
        }
    }

    private fun reportSearchResultChanged(currentIndex: Int, total: Int) {
        methodChannel.invokeMethod(
            "onSearchResultChanged",
            mapOf("currentIndex" to currentIndex, "total" to total),
        )
    }

    /** Reports that this device's renderer has no text layer (#137, #285). */
    private fun textLayerUnsupported(result: Result) {
        result.error(
            TEXT_LAYER_UNSUPPORTED_CODE,
            "Text search and selection need Android 15, or Android 11+ with the PDF system " +
                "update (S extension 13). Check PDFViewController.isTextLayerSupported() first.",
            null,
        )
    }

    private fun sExtensionVersion(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S)
        } else {
            0
        }

    private fun selectedText(): String? {
        if (!enableTextSelection) return null
        return (pdfView?.currentSelection as? TextSelection)?.text?.toString()
    }

    private fun selectedTextAreas(): List<Map<String, Any>> {
        if (!enableTextSelection) return emptyList()
        val bounds = (pdfView?.currentSelection as? TextSelection)?.bounds.orEmpty()
        return bounds.groupBy { it.pageNum }.map { (page, rects) ->
            mapOf(
                "page" to page,
                "rects" to rects.map {
                    listOf(it.left.toDouble(), it.top.toDouble(), it.right.toDouble(), it.bottom.toDouble())
                },
            )
        }
    }

    private fun onSelectionChanged(view: PdfView, selection: Selection?) {
        if (disposed) return
        if (selection != null && !enableTextSelection) {
            // PdfView has no switch for text selection; drop it as it appears.
            view.clearCurrentSelection()
            return
        }
        val text = (selection as? TextSelection)?.text?.toString()
        if (text == lastReportedSelectionText) return
        lastReportedSelectionText = text
        methodChannel.invokeMethod("onTextSelectionChanged", mapOf("text" to text))
    }

    private fun clearSelection() {
        pdfView?.clearCurrentSelection()
        val hadSelection = lastReportedSelectionText != null
        lastReportedSelectionText = null
        if (hadSelection) {
            methodChannel.invokeMethod("onTextSelectionChanged", mapOf("text" to null))
        }
    }

    // ================================================================ screenshot

    private fun getScreenshot(call: MethodCall, result: Result) {
        val fileName = call.argument<String>("fileName")
        if (fileName.isNullOrEmpty()) {
            result.error("FAIL", "fileName is required", null)
            return
        }
        val outputFile = File(fileName)
        if (outputFile.parentFile == null) {
            result.error("FAIL", "fileName must include a directory path", null)
            return
        }
        val target = container
        val width = target.width
        val height = target.height
        if (width <= 0 || height <= 0) {
            result.error("FAIL", "PDFView is not laid out yet", null)
            return
        }
        // Prefer PixelCopy of the real window pixels under hybrid composition
        // (#175); fall back to a software draw.
        val window = findWindow(context)
        if (window != null && target.isAttachedToWindow) {
            val location = IntArray(2)
            target.getLocationInWindow(location)
            val srcRect = Rect(location[0], location[1], location[0] + width, location[1] + height)
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            try {
                PixelCopy.request(window, srcRect, bitmap, { copyResult ->
                    if (disposed) {
                        bitmap.recycle()
                        result.error("FAIL", "PDFView disposed", null)
                        return@request
                    }
                    if (copyResult == PixelCopy.SUCCESS) {
                        writeScreenshot(outputFile, bitmap, result)
                    } else {
                        bitmap.recycle()
                        val fallback = drawToBitmap(target)
                        if (fallback == null) {
                            result.error("FAIL", "Failed to generate image", "PixelCopy result=$copyResult")
                        } else {
                            writeScreenshot(outputFile, fallback, result)
                        }
                    }
                }, mainHandler)
                return
            } catch (e: IllegalArgumentException) {
                bitmap.recycle()
                Log.w(TAG, "PixelCopy unavailable, using software capture", e)
            }
        }
        // Width and height were checked above, so this cannot return null.
        writeScreenshot(outputFile, drawToBitmap(target)!!, result)
    }

    private fun drawToBitmap(target: View): Bitmap? {
        val width = target.width
        val height = target.height
        if (width <= 0 || height <= 0) return null
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val matrix = colorMatrix
        canvas.drawColor(
            requestedBackgroundColor ?: when {
                matrix === PdfColorMatrix.SEPIA -> PdfColorMatrix.SEPIA_PAPER
                matrix != null -> Color.BLACK
                else -> Color.WHITE
            },
        )
        if (matrix != null) {
            // View.draw bypasses the hardware layer paint, so apply the theme here,
            // to the PdfView only: the container draws the background in sepia.
            canvas.saveLayer(null, colorFilterPaint(matrix))
            (pdfView ?: target).draw(canvas)
            canvas.restore()
            annotationLayer.draw(canvas)
        } else {
            target.draw(canvas)
        }
        return bitmap
    }

    private fun writeScreenshot(outputFile: File, bitmap: Bitmap, result: Result) {
        scope.launch {
            try {
                val path = withContext(Dispatchers.IO) {
                    val parent = outputFile.absoluteFile.parentFile!!
                    parent.mkdirs()
                    val temp = File.createTempFile("pdfview_", ".png", parent)
                    try {
                        FileOutputStream(temp).use {
                            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) {
                                throw IOException("PNG encoding failed")
                            }
                        }
                        Os.rename(temp.absolutePath, outputFile.absolutePath)
                    } finally {
                        temp.delete()
                    }
                    outputFile.absolutePath
                }
                result.success(path)
            } catch (e: CancellationException) {
                result.error("FAIL", "PDFView disposed", null)
                throw e
            } catch (e: Exception) {
                result.error("FAIL", "Failed to generate image", e.message)
            } finally {
                bitmap.recycle()
            }
        }
    }

    private fun findWindow(context: Context): Window? {
        var ctx: Context? = context
        while (ctx is ContextWrapper) {
            if (ctx is Activity) return ctx.window
            ctx = ctx.baseContext
        }
        return null
    }

    // ================================================================ lifecycle

    override fun dispose() {
        disposed = true
        openGeneration++
        mainHandler.removeCallbacks(initialOpen)
        mainHandler.removeCallbacks(stallCheck)
        mainHandler.removeCallbacks(pageRefresh)
        activeUnlockCanceller?.invoke()
        methodChannel.setMethodCallHandler(null)
        container.interceptor = null
        container.removeOnAttachStateChangeListener(containerAttachListener)
        container.removeOnLayoutChangeListener(containerLayoutListener)
        container.removeOnAttachStateChangeListener(followPagesWhileAttached)
        container.viewTreeObserver.removeOnPreDrawListener(followPages)
        scope.cancel()
        pdfView = null
        // Remove PdfView before closing doc so onDetachedFromWindow() cancels tile jobs first.
        try {
            container.removeAllViews()
        } catch (e: Exception) {
            Log.w(TAG, "dispose: detach view", e)
        }
        val doc = document
        document = null
        doc?.let { closeQuietly(it, "dispose") }
        dataFile?.delete()
        dataFile = null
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
        private const val DRAW_THROTTLE_MS = 16L
        private const val STALL_CHECK_MS = 1500L

        /** When to refresh the pages after the view last moved; see [refreshPagesSoon]. */
        private val PAGE_REFRESH_DELAYS_MS = longArrayOf(100L, 300L, 700L, 1500L, 3000L)
        private const val MAX_STALL_RESTARTS = 1
        private const val DATA_DIR = "flutter_pdfview"

        /** Matches Dart [PDFView.enableTextSelection] default. */
        const val DEFAULT_ENABLE_TEXT_SELECTION = true

        /** Matches Dart [PDFView.enableCopy] default. */
        const val DEFAULT_ENABLE_COPY = true

        /**
         * Mirrors `kPdfTextLayerUnsupportedCode` in the platform interface; Dart
         * turns it into an `UnsupportedError`.
         */
        const val TEXT_LAYER_UNSUPPORTED_CODE = "text_layer_unsupported"

        /** Error for a password the device's renderer cannot use. */
        const val PASSWORD_UNSUPPORTED_MESSAGE =
            "This PDF is password-protected. Opening protected PDFs with flutter_pdfview's " +
                "default Android engine needs Android 15, or Android 11+ with the PDF system " +
                "update (S extension 13). Add flutter_pdfview_android_pdfium to support " +
                "older devices."

        /** Text-layer queries that throw where there is no text layer. */
        private val TEXT_QUERY_METHODS = setOf(
            "searchText", "nextMatch", "previousMatch", "setCurrentMatch", "getSelectedText",
            "getSelectedTextAreas",
        )

        /** Every match is tinted; the current one stronger. */
        private const val MATCH_COLOR = 0x55FFEB3B
        private const val CURRENT_MATCH_COLOR = 0x99FF9800.toInt()

        /** Selection-menu items that let text leave the document. */
        private val COPY_MENU_KEYS: Set<Any> = setOf(
            PdfSelectionMenuKeys.CopyKey,
            PdfSelectionMenuKeys.CopyLinkKey,
            PdfSelectionMenuKeys.SmartActionKey,
        )

        // PdfView's fast scroller and error Snackbar require Material3/AppCompat theme attrs.
        @JvmStatic
        @JvmOverloads
        @VisibleForTesting
        fun themedPdfContext(base: Context, isDarkMode: Boolean = false): Context {
            val attrs = intArrayOf(
                androidx.appcompat.R.attr.colorPrimary,
                com.google.android.material.R.attr.colorSurfaceContainerHigh,
            )
            val typed = base.obtainStyledAttributes(attrs)
            val hasMaterial3 = try {
                typed.hasValue(0) && typed.hasValue(1)
            } finally {
                typed.recycle()
            }
            if (hasMaterial3) return base
            val themeRes = if (isDarkMode) {
                com.google.android.material.R.style.Theme_Material3_Dark_NoActionBar
            } else {
                com.google.android.material.R.style.Theme_Material3_Light_NoActionBar
            }
            return ContextThemeWrapper(base, themeRes)
        }

        @JvmStatic
        @VisibleForTesting
        fun isBrowserScheme(scheme: String?): Boolean =
            scheme != null && (scheme.equals("http", ignoreCase = true) ||
                scheme.equals("https", ignoreCase = true))

        /**
         * Inter-page gap in dp for `PdfView.verticalPageSpacing`, or null to keep
         * PdfView's own default.
         *
         * - [autoSpacing] false → 0 (pages touch, as before).
         * - [spacing] given → that value (#335), never negative.
         * - otherwise → null.
         */
        @JvmStatic
        @VisibleForTesting
        fun resolvePageSpacingDp(autoSpacing: Boolean, spacing: Int?): Int? {
            if (!autoSpacing) return 0
            if (spacing != null) return maxOf(0, spacing)
            return null
        }

        @JvmStatic
        @VisibleForTesting
        fun getBoolean(params: Map<String, Any?>, key: String): Boolean =
            getBoolean(params, key, false)

        /** Boolean param, [defaultValue] when the key is missing or null. */
        @JvmStatic
        @VisibleForTesting
        fun getBoolean(params: Map<String, Any?>, key: String, defaultValue: Boolean): Boolean {
            return params[key] as Boolean? ?: defaultValue
        }

        @JvmStatic
        @VisibleForTesting
        fun getPageMode(params: Map<String, Any?>): PageMode =
            when (params["pageMode"]) {
                "double" -> PageMode.DOUBLE
                "auto" -> PageMode.AUTO
                else -> PageMode.SINGLE
            }

        @JvmStatic
        @VisibleForTesting
        fun getPageAlignment(params: Map<String, Any?>): PageAlignment =
            when (getString(params, "pageAlignment")) {
                "PageAlignment.top" -> PageAlignment.TOP
                else -> PageAlignment.CENTER
            }

        @JvmStatic
        @VisibleForTesting
        fun getString(params: Map<String, Any?>, key: String): String? =
            if (params.containsKey(key)) params[key] as String? else ""

        @JvmStatic
        @VisibleForTesting
        fun getInt(params: Map<String, Any?>, key: String): Int = params[key] as Int? ?: 0

        /** Optional int param: missing / null → null (#335 spacing). */
        @JvmStatic
        @VisibleForTesting
        fun getIntOrNull(params: Map<String, Any?>, key: String): Int? {
            if (!params.containsKey(key)) return null
            return when (val value = params[key]) {
                is Int -> value
                is Number -> value.toInt()
                else -> null
            }
        }

        @JvmStatic
        @VisibleForTesting
        fun getFloat(params: Map<String, Any?>, key: String, defaultValue: Float): Float {
            val value = params[key]
            return if (value is Number) value.toFloat() else defaultValue
        }

        @JvmStatic
        @VisibleForTesting
        fun getFitPolicy(params: Map<String, Any?>): FitPolicy =
            when (getString(params, "fitPolicy")) {
                "FitPolicy.WIDTH" -> FitPolicy.WIDTH
                "FitPolicy.HEIGHT" -> FitPolicy.HEIGHT
                else -> FitPolicy.BOTH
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
            if (uri == null || uri.isEmpty()) return Uri.EMPTY
            // Absolute filesystem paths without a scheme (path_provider / temp
            // downloads) must use file:// (#266 "No content provider").
            if (uri.startsWith("/") || uri.startsWith("file:/")) {
                if (uri.startsWith("file:")) return Uri.parse(uri)
                return Uri.fromFile(File(uri))
            }
            val parsed = Uri.parse(uri)
            if (parsed.scheme.isNullOrEmpty()) return Uri.fromFile(File(uri))
            return parsed
        }
    }
}
