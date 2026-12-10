import Flutter
import PDFKit
import UIKit

#if canImport(flutter_pdfview_objc)
// SwiftPM forbids mixed-language targets, so the `@try`/`@catch` shim lives in
// its own target and has to be imported. Under CocoaPods the shim is compiled
// into the same pod and reaches Swift through the underlying module, where this
// import does not exist.
import flutter_pdfview_objc
#endif

// MARK: - NSException bridging

/// Runs `body`, reporting any raised `NSException` instead of letting it unwind
/// through Swift frames (which would trap).
///
/// Swift has no `@try`/`@catch`; every call site below mirrors one that the
/// Objective-C implementation guarded the same way.
///
/// Internal rather than file-private so `FPVThemedPage` can guard its own PDFKit
/// calls the same way.
func catchingNSException(_ body: () -> Void, onException: (NSError) -> Void) {
    do {
        try FPVExceptionCatcher.catchException(body)
    } catch {
        onException(error as NSError)
    }
}

extension NSError {
    /// Equivalent of `exception.reason`, including the `"(null)"` that
    /// `NSLog(@"%@", exception.reason)` printed when there was none.
    var pdfExceptionReason: String {
        userInfo[FPVExceptionReasonKey] as? String ?? "(null)"
    }

    /// Equivalent of `NSLog(@"%@", exception)`.
    var pdfExceptionDescription: String {
        userInfo[FPVExceptionDescriptionKey] as? String ?? localizedDescription
    }
}

// MARK: - Argument decoding

private extension Dictionary where Key == String, Value == Any {
    func number(_ key: String) -> NSNumber? {
        self[key] as? NSNumber
    }

    /// Matches Objective-C's `[args[key] boolValue]`: a missing key is `NO`.
    func bool(_ key: String) -> Bool {
        number(key)?.boolValue ?? false
    }

    /// Matches Objective-C's `[args[key] doubleValue]`: a missing key is `0`.
    func double(_ key: String) -> Double {
        number(key)?.doubleValue ?? 0
    }

    /// Matches Objective-C's `[args[key] integerValue]`: a missing key is `0`.
    func integer(_ key: String) -> Int {
        number(key)?.intValue ?? 0
    }

    /// Matches Objective-C's `[args[key] floatValue]`: a missing key is `0`.
    func float(_ key: String) -> Float {
        number(key)?.floatValue ?? 0
    }

    /// Decodes the ARGB integer that Flutter's `Color.value` produces.
    func color(_ key: String) -> UIColor? {
        guard let argb = number(key)?.uint32Value else { return nil }
        let a = CGFloat((argb & 0xFF00_0000) >> 24) / 255.0
        let r = CGFloat((argb & 0x00FF_0000) >> 16) / 255.0
        let g = CGFloat((argb & 0x0000_FF00) >> 8) / 255.0
        let b = CGFloat(argb & 0x0000_00FF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }
}

// MARK: - Factory

@objc(FLTPDFViewFactory)
final class PDFViewFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    /// Maps a Flutter asset key (`assets/a.pdf`) to its path in the app bundle.
    private let assetKeyLookup: (String) -> String

    init(
        messenger: FlutterBinaryMessenger,
        assetKeyLookup: @escaping (String) -> String
    ) {
        self.messenger = messenger
        self.assetKeyLookup = assetKeyLookup
        super.init()
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }

    func create(
        withFrame frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?
    ) -> FlutterPlatformView {
        PDFViewController(
            frame: frame,
            viewIdentifier: viewId,
            arguments: args,
            binaryMessenger: messenger,
            assetKeyLookup: assetKeyLookup
        )
    }
}

// MARK: - Platform view / method channel

@objc(FLTPDFViewController)
final class PDFViewController: NSObject, FlutterPlatformView {
    private var pdfView: FlutterPDFView!
    private let channel: FlutterMethodChannel
    private let assetKeyLookup: (String) -> String

    init(
        frame: CGRect,
        viewIdentifier viewId: Int64,
        arguments args: Any?,
        binaryMessenger messenger: FlutterBinaryMessenger,
        assetKeyLookup: @escaping (String) -> String
    ) {
        self.assetKeyLookup = assetKeyLookup
        channel = FlutterMethodChannel(
            name: "plugins.endigo.io/pdfview_\(viewId)",
            binaryMessenger: messenger
        )
        super.init()

        pdfView = FlutterPDFView(frame: frame, arguments: args, controller: self)

        catchingNSException {
            if let backgroundColor = (args as? [String: Any])?.color("backgroundColor") {
                pdfView.view().backgroundColor = backgroundColor
            }
        } onException: { error in
            NSLog("Exception while setting background color: %@", error.pdfExceptionDescription)
        }

        channel.setMethodCallHandler { [weak self] call, result in
            self?.onMethodCall(call, result: result)
        }
    }

    private func onMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "pageCount":
            pdfView.getPageCount(call, result: result)
        case "currentPageSize":
            pdfView.getCurrentPageSize(call, result: result)
        case "getPosition":
            pdfView.getPosition(call, result: result)
        case "getScale":
            pdfView.getScale(call, result: result)
        case "setPosition":
            pdfView.setPosition(call, result: result)
        case "setScale":
            pdfView.setScale(call, result: result)
        case "currentPage":
            pdfView.getCurrentPage(call, result: result)
        case "setPage":
            pdfView.setPage(call, result: result)
        case "updateSettings":
            pdfView.onUpdateSettings(call, result: result)
        case "setZoomLimits":
            pdfView.setZoomLimits(call, result: result)
        case "reload":
            pdfView.reload(call, result: result)
        case "unlock":
            pdfView.unlock(call, result: result)
        case "getScreenshot":
            pdfView.getScreenshot(call, result: result)
        case "isTextLayerSupported":
            result(true)
        case "searchText":
            pdfView.searchText(call, result: result)
        case "nextMatch":
            pdfView.nextMatch(call, result: result)
        case "previousMatch":
            pdfView.previousMatch(call, result: result)
        case "setCurrentMatch":
            pdfView.setCurrentMatch(call, result: result)
        case "clearSearch":
            pdfView.clearSearch(call, result: result)
        case "getSelectedText":
            pdfView.getSelectedText(call, result: result)
        case "clearSelection":
            pdfView.clearSelection(call, result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func invokeChannelMethod(_ name: String, arguments args: Any?) {
        channel.invokeMethod(name, arguments: args)
    }

    /// The bundle path of the Flutter asset [asset], or nil when the app does
    /// not bundle it.
    func bundlePath(forAsset asset: String) -> String? {
        Bundle.main.path(forResource: assetKeyLookup(asset), ofType: nil)
    }

    func view() -> UIView {
        pdfView
    }

    deinit {
        // Unregister from the messenger; otherwise the engine keeps one dead
        // handler per created platform view for the app's lifetime (#261).
        channel.setMethodCallHandler(nil)
    }
}

// MARK: - PDFKit view with copy / selection control

/// PDFKit's `PDFView` always offers the system edit menu for selected text.
/// Subclassing lets #108 refuse the copy-ish actions without tearing down the
/// text layer, so selection can stay usable while copying is blocked.
final class FPVPDFView: PDFView {
    /// When false, copy / cut / share / look-up actions are refused (#108).
    var enableCopy = true

    override func copy(_ sender: Any?) {
        guard enableCopy else { return }
        super.copy(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard !enableCopy else {
            return super.canPerformAction(action, withSender: sender)
        }
        if Self.isBlockedAction(action) {
            return false
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard !enableCopy else { return }
        // On iOS 16+, PDFKit's internal PDFDocumentView presents edit menus via
        // UIEditMenuInteraction / UIMenuBuilder; strip lookup, share, services
        // and standard-edit copy/cut commands along the responder chain.
        builder.remove(menu: .lookup)
        builder.remove(menu: .share)
        builder.remove(menu: .services)
        builder.replaceChildren(ofMenu: .standardEdit) { children in
            children.filter { !Self.isBlockedMenuElement($0) }
        }
    }

    private static func isBlockedAction(_ action: Selector) -> Bool {
        // `copy:` and `cut:` are public selectors. The share / define / look-up
        // entries are private and have been renamed across iOS releases, so they
        // are matched by substring — a miss only means an extra menu entry, never
        // a crash.
        if action == #selector(copy(_:)) || action == #selector(cut(_:)) {
            return true
        }
        let name = action.description.lowercased()
        for blocked in ["share", "define", "lookup", "translate", "searchweb"]
            where name.contains(blocked)
        {
            return true
        }
        return false
    }

    private static func isBlockedMenuElement(_ element: UIMenuElement) -> Bool {
        if let command = element as? UICommand {
            return isBlockedAction(command.action)
        }
        if let action = element as? UIAction {
            let id = action.identifier.rawValue.lowercased()
            for blocked in ["copy", "cut", "share", "define", "lookup", "translate", "searchweb"]
                where id.contains(blocked)
            {
                return true
            }
        }
        return false
    }
}

// MARK: - The view itself

@objc(FLTPDFView)
final class FlutterPDFView: UIView, PDFViewDelegate,
    UIGestureRecognizerDelegate, UIScrollViewDelegate
{
    /// How pages are scaled to the viewport (mirrors Dart [FitPolicy]).
    private enum FitPolicy {
        case width
        case height
        case both
    }

    /// How short documents sit in free space (mirrors Dart [PageAlignment]).
    private enum PageAlignment {
        case center
        case top
    }

    private weak var controller: PDFViewController?

    private let pdfView: FPVPDFView
    private var document: FPVPDFDocument?
    /// Non-UIKit `PDFDocumentDelegate` so background render threads never
    /// retain or release `FlutterPDFView`.
    private let documentThemeBridge = FPVDocumentThemeBridge()
    private var scrollView: UIScrollView?
    private var pageCount: NSNumber?
    private var preventLinkNavigation = false
    private var autoSpacing = false
    /// User-supplied inter-page gap in points (#335). `nil` keeps historical
    /// platform defaults (4 top+bottom, or 8 bottom-only with top alignment).
    private var spacing: CGFloat?
    private var defaultPage: PDFPage?
    private var defaultPageSet = false
    private var isIPad = false
    private var isScrolling = false
    private var didLoadComplete = false
    private var contentOffsetObservation: NSKeyValueObservation?
    private var maxScaleFactor: CGFloat = 0
    private var minScaleFactor: CGFloat = 0
    private var hasSentInitialPage = false
    private var fitPolicy: FitPolicy = .width
    private var pageAlignment: PageAlignment = .center
    /// Last view size we laid out against — used to re-fit after the temporary
    /// non-zero frame (#268) expands to the real Flutter bounds (#150 / #127).
    private var lastLayoutSize: CGSize = .zero
    /// Fit scale applied for `lastLayoutSize` (before user zoom multiplier).
    private var lastFitScale: CGFloat = 0
    /// Whether we have successfully applied an initial fit at a real size.
    private var hasAppliedInitialFit = false
    /// Whether `finishDocumentSetup()` has already run for this document.
    private var hasFinishedSetup = false
    /// Creation arguments the deferred setup needs once the document unlocks.
    private var defaultPageIndex = 0
    private var showScrollIndicators = false
    private var useHorizontalPaging = false
    /// Creation-time paging inputs, kept so a runtime `enableSwipe` update can
    /// re-derive the display mode exactly like `loadDocument` does.
    private var pageFling = false
    private var swipeHorizontal = false
    /// `enableSwipe` from the creation args, superseded by
    /// [swipeEnabledOverride] once Dart pushes an update.
    private var swipeEnabledAtCreation = false
    /// Bottom `contentInset` the top-alignment path added on its last pass, so a
    /// later pass can recompute from the inset the system owns instead of only
    /// ever growing it.
    private var topAlignmentBottomInset: CGFloat = 0
    /// Creation args held until the view has a non-zero size (#190 / #127).
    private var pendingLoadArguments: [String: Any]?
    /// Ensures the document is opened at most once from creation args.
    private var documentLoadStarted = false
    /// Hide until first successful fit so callers do not see a flash of wrong
    /// scale or an empty surface during transitions (#40).
    private var isContentRevealed = false
    /// Resolved color mode, forwarded to `documentThemeBridge` for
    /// `FPVThemedPage` to read safely off the main thread.
    private(set) var isDarkMode: Bool {
        get { documentThemeBridge.isDarkMode }
        set { documentThemeBridge.isDarkMode = newValue }
    }
    /// Set while `rerenderPreservingPosition()` swaps the document out and back,
    /// so the page churn that causes is not reported to Dart as a page change.
    private var isRerendering = false
    /// Last `enableSwipe` pushed through `updateSettings`, re-applied after a
    /// re-render. `nil` until Dart updates it.
    private var swipeEnabledOverride: Bool?
    /// The swipe state currently in force: the update wins over creation.
    private var isSwipeEnabled: Bool { swipeEnabledOverride ?? swipeEnabledAtCreation }

    /// Whether the user may long-press to select text (#285).
    private var enableTextSelection = true
    /// Whether the system edit menu offers copy / share for a selection (#108).
    private var enableCopy = true

    /// Results of the active `findString` session (#137), in document order.
    private var searchSelections: [PDFSelection] = []
    /// Index into [searchSelections] of the active match, or -1 when none.
    private var currentSearchIndex = -1
    /// The match `activateSearchMatch` made the current selection, so ending
    /// the search can clear it without touching a selection the user made.
    private var searchOwnedSelection: PDFSelection?
    /// Last text reported through `onTextSelectionChanged`, to suppress repeats.
    private var lastReportedSelectionText: String?

    init(frame: CGRect, arguments args: Any?, controller: PDFViewController) {
        self.controller = controller

        // #268: PDFKit emits NaN CoreGraphics errors when PDFView is created with a
        // zero / empty frame (common for Flutter platform views before first layout).
        // Use a temporary non-zero frame; layoutSubviews will size it correctly.
        var pdfFrame = frame
        if pdfFrame.isEmpty || pdfFrame.size.width <= 0 || pdfFrame.size.height <= 0 {
            pdfFrame = CGRect(x: 0, y: 0, width: 100, height: 100)
        }
        pdfView = FPVPDFView(frame: pdfFrame)

        super.init(frame: frame)

        // Detect if device is iPad
        isIPad = UIDevice.current.userInterfaceIdiom == .pad

        pdfView.delegate = self
        // Keep blank until first real-size fit to avoid flash / wrong initial
        // scale when the platform view is still 0×0 or a placeholder (#40, #127).
        pdfView.isHidden = true
        backgroundColor = .clear
        // PDFKit is vector, but ensure the host layer is not stuck at 1× when the
        // Flutter platform view attaches before a window is available (#158).
        applyDisplayScale()

        // Removed by the existing deinit, which already calls
        // NotificationCenter.default.removeObserver(self).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSelectionChanged(_:)),
            name: .PDFViewSelectionChanged,
            object: pdfView
        )

        pendingLoadArguments = args as? [String: Any]
        // If Flutter already handed us a non-zero frame, open immediately;
        // otherwise wait for layoutSubviews (#190 blank until foreground).
        if hasUsableSize(bounds.size) {
            beginDocumentLoadIfNeeded()
        }
    }

    /// True when both dimensions are finite and large enough for PDFKit layout.
    private func hasUsableSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 1 && size.height > 1
    }

    private func beginDocumentLoadIfNeeded() {
        guard !documentLoadStarted else { return }
        documentLoadStarted = true
        let args = pendingLoadArguments
        pendingLoadArguments = nil
        loadDocument(arguments: args)
    }

    private func reportError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Reveal so a parent overlay / empty state is not stuck forever.
            self.revealContentIfNeeded()
            self.controller?.invokeChannelMethod(
                "onError",
                arguments: ["error": message]
            )
        }
    }

    private func revealContentIfNeeded() {
        guard !isContentRevealed else { return }
        isContentRevealed = true
        pdfView.isHidden = false
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Resolves a Flutter-provided path or `file:` / `file://` URI to a file URL.
    ///
    /// `URL(string:)` returns nil for unescaped characters (spaces, etc.). Falling
    /// back to `URL(fileURLWithPath:)` on the full `file://...` string would treat
    /// the scheme as part of the filesystem path and fail to open the document.
    private static func pdfURL(fromFilePath filePath: String) -> URL {
        guard filePath.hasPrefix("file:") else {
            return URL(fileURLWithPath: filePath)
        }

        if let url = URL(string: filePath), url.isFileURL, !url.path.isEmpty {
            return url
        }

        // Strip file: / file:// and optional host, then treat the remainder as a path.
        var path = filePath
        if path.hasPrefix("file://") {
            path = String(path.dropFirst(7))
        } else {
            path = String(path.dropFirst(5))
        }

        // file://localhost/Users/... → /Users/...
        if path.hasPrefix("localhost/") {
            path = String(path.dropFirst(9))
        } else if !path.isEmpty, !path.hasPrefix("/") {
            // file://hostname/path → /path
            if let slash = path.firstIndex(of: "/") {
                path = String(path[slash...])
            }
        }

        if let decoded = path.removingPercentEncoding {
            path = decoded
        }
        return URL(fileURLWithPath: path)
    }

    private func loadDocument(arguments args: [String: Any]?) {
        autoSpacing = args?.bool("autoSpacing") ?? false
        fitPolicy = Self.fitPolicy(fromArguments: args)
        pageAlignment = Self.pageAlignment(fromArguments: args)
        pageFling = args?.bool("pageFling") ?? false
        swipeEnabledAtCreation = args?.bool("enableSwipe") ?? false
        preventLinkNavigation = args?.bool("preventLinkNavigation") ?? false
        // Default to true when the key is absent, matching Dart.
        enableTextSelection = args?.number("enableTextSelection")?.boolValue ?? true
        enableCopy = args?.number("enableCopy")?.boolValue ?? true
        applyTextInteractionSettings()
        setColorMode(Self.colorMode(fromSettings: args) ?? .light)

        defaultPageIndex = args?.integer("defaultPage") ?? 0

        // A Flutter asset is opened in place from the app bundle: no copy, and
        // the bytes never pass through Dart.
        var assetFilePath: String?
        if args?["filePath"] as? String == nil, let asset = args?["assetPath"] as? String {
            guard let path = controller?.bundlePath(forAsset: asset) else {
                reportError(
                    "cannot create document: Asset not found: \(asset). Is it listed under flutter/assets in pubspec.yaml?"
                )
                return
            }
            assetFilePath = path
        }

        if let filePath = (args?["filePath"] as? String) ?? assetFilePath {
            // Support plain paths and file:// URIs (#266 parity with Android).
            // URL(string:) returns nil for unescaped characters (spaces, etc.);
            // never fall back to fileURLWithPath on a full "file://..." string.
            let url = Self.pdfURL(fromFilePath: filePath)
            // Harden open path (#190): missing / unreadable files used to leave a
            // blank PDFView with no onError until the app was backgrounded.
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(
                atPath: url.path,
                isDirectory: &isDirectory
            )
            if !exists || isDirectory.boolValue {
                reportError(
                    "cannot create document: File not found at \(url.path)."
                )
                return
            }
            if !FileManager.default.isReadableFile(atPath: url.path) {
                reportError(
                    "cannot create document: File is not readable at \(url.path)."
                )
                return
            }
            document = FPVPDFDocument(url: url)
            if document == nil {
                reportError(
                    "cannot create document: File not in PDF format or corrupted."
                )
                return
            }
        } else if let pdfData = args?["pdfData"] as? FlutterStandardTypedData {
            if pdfData.data.isEmpty {
                reportError("cannot create document: pdfData is empty.")
                return
            }
            document = FPVPDFDocument(data: pdfData.data)
            if document == nil {
                reportError(
                    "cannot create document: File not in PDF format or corrupted."
                )
                return
            }
        }

        guard let document else {
            reportError(
                "cannot create document: No filePath, assetPath or pdfData provided."
            )
            return
        }

        // Pages are instantiated lazily on first access, so the delegate that
        // supplies `FPVThemedPage` has to be in place before anything — including
        // `pdfView.document` below — touches a page.
        document.delegate = documentThemeBridge
        document.allowCopyingOverride = enableCopy && enableTextSelection

        pdfView.autoresizesSubviews = true
        pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // #204: Prefer explicit backgroundColor from Flutter; otherwise white
        // (grey 0.95 made continuous pages look non-continuous vs Android).
        let background = args?.color("backgroundColor") ?? .white
        pdfView.backgroundColor = background
        backgroundColor = background

        swipeHorizontal = args?.bool("swipeHorizontal") ?? false
        pdfView.displayDirection = swipeHorizontal ? .horizontal : .vertical

        showScrollIndicators = args?.bool("showScrollIndicators") ?? false

        // Manage scale ourselves so fitPolicy and autoSpacing stay independent
        // (#150). PDFKit's autoScales always does "fit both" and used to be
        // incorrectly tied to autoSpacing.
        pdfView.autoScales = false

        let paging = derivedPagingConfiguration()
        useHorizontalPaging = paging.usePageViewController
        pdfView.usePageViewController(useHorizontalPaging, withViewOptions: nil)
        pdfView.displayMode = paging.displayMode
        // autoSpacing only controls gaps between pages — never zoom/fit (#150).
        // Optional Dart `spacing` (#335) overrides historical defaults; with
        // PageAlignment.top the break sits only after each page (#272).
        if let spacingNumber = args?.number("spacing") {
            let value = CGFloat(spacingNumber.doubleValue)
            spacing = value >= 0 ? value : 0
        } else {
            spacing = nil
        }
        applyPageBreakMargins()
        pdfView.document = document

        var maxZoomArg = args?.double("maxZoom") ?? 0
        var minZoomArg = args?.double("minZoom") ?? 0
        if maxZoomArg <= 0 {
            maxZoomArg = 4.0
        }
        if minZoomArg <= 0 {
            minZoomArg = 1.0
        }
        maxScaleFactor = maxZoomArg
        minScaleFactor = minZoomArg

        // An encrypted document loads, but its pages stay unreadable until the
        // right password arrives, so the setup below waits for one.
        let suppliedPassword = args?["password"] as? String ?? ""
        if document.isEncrypted, !suppliedPassword.isEmpty {
            document.unlock(withPassword: suppliedPassword)
        }

        let doubleTapGestureRecognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(onDoubleTap(_:))
        )
        doubleTapGestureRecognizer.numberOfTapsRequired = 2
        doubleTapGestureRecognizer.numberOfTouchesRequired = 1
        doubleTapGestureRecognizer.delegate = self
        doubleTapGestureRecognizer.delaysTouchesBegan = false
        doubleTapGestureRecognizer.delaysTouchesEnded = false
        pdfView.addGestureRecognizer(doubleTapGestureRecognizer)

        // First-class single-tap callback for Dart onTap (#133). Platform-view
        // gestureRecognizers are unreliable for TapGestureRecognizer; report
        // taps from the native PDF view instead.
        let singleTapGestureRecognizer = UITapGestureRecognizer(
            target: self,
            action: #selector(onSingleTap(_:))
        )
        singleTapGestureRecognizer.numberOfTapsRequired = 1
        singleTapGestureRecognizer.numberOfTouchesRequired = 1
        singleTapGestureRecognizer.delegate = self
        singleTapGestureRecognizer.delaysTouchesBegan = false
        singleTapGestureRecognizer.delaysTouchesEnded = false
        singleTapGestureRecognizer.cancelsTouchesInView = false
        // Like Android (single-tap-confirmed), a double-tap zoom is not also
        // reported as two taps.
        singleTapGestureRecognizer.require(toFail: doubleTapGestureRecognizer)
        pdfView.addGestureRecognizer(singleTapGestureRecognizer)
        addSubview(pdfView)

        if document.isLocked {
            reportPasswordRequired(passwordSupplied: !suppliedPassword.isEmpty)
            // Android reports a PdfPasswordException through onError; without
            // this the iOS view just stays blank.
            reportError("Password required or incorrect password.")
            return
        }

        if document.pageCount == 0 {
            // Defer like the nil-document path: the Dart handler is only
            // attached after the platform view is created.
            reportError("PDF has no pages.")
            return
        }

        finishDocumentSetup()
    }

    /// The part of the setup that needs a readable document: runs from
    /// `loadDocument`, or from `applyPassword` once an unlock succeeds.
    private func finishDocumentSetup() {
        guard !hasFinishedSetup, let document else { return }
        hasFinishedSetup = true

        let pageCount = document.pageCount
        guard pageCount > 0 else {
            reportError("PDF has no pages.")
            return
        }
        // Objective-C compared an NSUInteger page count against an NSInteger
        // index, so a negative index wrapped around and also clamped to the
        // last page.
        if defaultPageIndex < 0 || defaultPageIndex >= pageCount {
            defaultPageIndex = pageCount - 1
        }

        defaultPage = document.page(at: defaultPageIndex)

        // PDFKit installs its long-press recognizers as the document attaches, so
        // re-apply the selection / copy policy afterwards (#108, #285). A second
        // pass after the run loop catches nested page views.
        applyTextInteractionSettings()
        DispatchQueue.main.async { [weak self] in
            self?.applyTextInteractionSettings()
        }

        // Configure scroll view with defensive handling for iPad.
        // PDFKit may not expose its scroll view immediately; retry a few
        // times instead of a single fixed delay. Capture weakly so a
        // disposed view is not reconfigured (#261).
        let maxAttempts = 5
        let retryDelay: TimeInterval = 0.05
        var configureScrollView: ((Int) -> Void)!
        configureScrollView = { [weak self] attempt in
            guard let strongSelf = self else {
                configureScrollView = nil
                return
            }
            var retryScheduled = false
            catchingNSException {
                let scrollView = strongSelf.findScrollView(strongSelf.pdfView)
                if scrollView == nil, attempt + 1 < maxAttempts {
                    DispatchQueue.main.asyncAfter(deadline: .now() + retryDelay) {
                        configureScrollView(attempt + 1)
                    }
                    retryScheduled = true
                    return
                }

                if let scrollView {
                    strongSelf.adopt(scrollView: scrollView)
                }
            } onException: { error in
                NSLog(
                    "Warning: Failed to configure PDF scroll view: %@",
                    error.pdfExceptionReason
                )
            }
            if retryScheduled {
                return
            }
            // Always report render completion after the configure path
            // finishes (even if the scroll view was never found or the
            // configuration raised).
            DispatchQueue.main.async { [weak strongSelf] in
                guard let innerSelf = strongSelf, let document = innerSelf.document else {
                    return
                }
                innerSelf.handleRenderCompleted(NSNumber(value: document.pageCount))
            }
            configureScrollView = nil
        }
        // Defer the first attempt one run-loop turn so PDFKit can finish
        // installing its internal hierarchy after addSubview.
        DispatchQueue.main.async {
            configureScrollView(0)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )

        // Force a layout pass now that the document is attached so PDFKit
        // installs its scroll hierarchy before we report onRender. Opening
        // against a deferred non-zero size (#190) still needs an immediate
        // fit so the first paint is correct (#127).
        setNeedsLayout()
        layoutIfNeeded()
        if hasUsableSize(bounds.size) {
            _ = applyLayoutUpdates()
        }
    }

    /// Reopens the document with `password`; returns whether it can now be read.
    /// An unencrypted one simply reloads, matching Android.
    @discardableResult
    private func applyPassword(_ password: String) -> Bool {
        guard let document else { return false }
        if document.isLocked {
            document.unlock(withPassword: password)
        }
        if document.isLocked {
            reportPasswordRequired(passwordSupplied: !password.isEmpty)
            reportError("Password required or incorrect password.")
            return false
        }
        if document.pageCount == 0 {
            pageCount = nil
            reportError("PDF has no pages.")
            return false
        }

        // PDFKit can short-circuit `pdfView.document = document` when the
        // pointer is unchanged, so clear it first to force a fresh attach.
        pageCount = nil
        pdfView.document = nil
        pdfView.document = document
        resetFitState()
        defaultPageSet = false
        if hasFinishedSetup {
            // Already open, so this was a plain reload — report it like Android,
            // which re-runs the configurator and fires the render callbacks.
            handleRenderCompleted(NSNumber(value: document.pageCount))
        } else {
            finishDocumentSetup()
        }
        setNeedsLayout()
        return true
    }

    private func reportPasswordRequired(passwordSupplied: Bool) {
        // Deferred like the other load-time callbacks: Dart attaches its handler
        // only after the platform view has been created.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            controller?.invokeChannelMethod(
                "onPasswordRequired",
                arguments: ["incorrect": NSNumber(value: passwordSupplied)]
            )
        }
    }

    deinit {
        // #261: Tear down observers/document so PdfKit resources are released when
        // the Flutter platform view is disposed (e.g. user presses back).
        stopObserving()
        NotificationCenter.default.removeObserver(self)
        if let scrollView, scrollView.delegate === self {
            scrollView.delegate = nil
        }
        pdfView.delegate = nil
        pdfView.document = nil
        pdfView.removeFromSuperview()
        document?.delegate = nil
        document = nil
        scrollView = nil
        defaultPage = nil
    }

    private func findScrollView(_ view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let scrollView = findScrollView(subview) {
                return scrollView
            }
        }
        return nil
    }

    /// Applies the scroll-view configuration the plugin depends on and caches
    /// the reference. Runs for the scroll view PDFKit installs on load, and
    /// again whenever a display-mode change swaps that view out.
    private func adopt(scrollView: UIScrollView) {
        if isIPad {
            scrollView.contentInsetAdjustmentBehavior = .automatic
            if scrollView.delegate == nil {
                scrollView.delegate = self
            }
        } else {
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        }

        scrollView.delaysContentTouches = true
        scrollView.canCancelContentTouches = true
        // Indicators cannot be shown while the page-view controller manages
        // paging (swaps scroll views).
        let shouldShow = showScrollIndicators && !useHorizontalPaging
        scrollView.showsHorizontalScrollIndicator = shouldShow
        scrollView.showsVerticalScrollIndicator = shouldShow
        self.scrollView = scrollView
    }

    /// Re-discovers the scroll view after PDFKit rebuilds its hierarchy
    /// (`usePageViewController` swaps it out), moving the delegate and the
    /// content-offset observation onto the replacement.
    private func rebindScrollView() {
        guard let found = findScrollView(pdfView), found !== scrollView else { return }
        let wasObserving = contentOffsetObservation != nil
        stopObserving()
        if let previous = scrollView, previous.delegate === self {
            previous.delegate = nil
        }
        // The replacement carries PDFKit's own insets, so nothing of our
        // top-alignment contribution survives on it.
        topAlignmentBottomInset = 0
        adopt(scrollView: found)
        if wasObserving {
            startObserving()
        }
    }

    /// Block-based replacement for the old manual `addObserver(forKeyPath:)`.
    /// Keeping at most one live observation mirrors the old `_isObserving` flag.
    private func startObserving() {
        guard let scrollView, contentOffsetObservation == nil else { return }
        contentOffsetObservation = scrollView.observe(
            \.contentOffset,
            options: [.new, .old]
        ) { [weak self] _, change in
            let newOffset = change.newValue ?? .zero
            let oldOffset = change.oldValue ?? .zero
            guard newOffset != oldOffset else { return }
            DispatchQueue.main.async { [weak self] in
                self?.handleOnDraw()
            }
        }
    }

    private func stopObserving() {
        contentOffsetObservation?.invalidate()
        contentOffsetObservation = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyDisplayScale()
    }

    /// Matches the PDFView layer to the screen's native scale (Retina / ProMotion).
    private func applyDisplayScale() {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        guard scale > 0 else { return }
        if abs(pdfView.contentScaleFactor - scale) > 0.01 {
            pdfView.contentScaleFactor = scale
        }
        if abs(pdfView.layer.contentsScale - scale) > 0.01 {
            pdfView.layer.contentsScale = scale
        }
        if abs(contentScaleFactor - scale) > 0.01 {
            contentScaleFactor = scale
        }
        if abs(layer.contentsScale - scale) > 0.01 {
            layer.contentsScale = scale
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyDisplayScale()

        // Skip layout updates during scrolling to prevent conflicts
        if isScrolling {
            return
        }

        // Guard against zero bounds — PDFKit NaN paths (#268).
        if !hasUsableSize(bounds.size) {
            return
        }

        // #190 / #127: open only once we have a real size so PDFKit does not
        // lock to a 0×0 / placeholder layout that stays blank until the next
        // app lifecycle event.
        beginDocumentLoadIfNeeded()

        // Wrap layout updates in try-catch for safety
        var shouldUpdateCachedState = false
        catchingNSException {
            shouldUpdateCachedState = applyLayoutUpdates()
        } onException: { error in
            NSLog("Warning: Layout update failed: %@", error.pdfExceptionReason)
        }
        // Only cache pageCount after a successful layout on an unlocked
        // document so a locked document or caught exception cannot pin 0.
        guard shouldUpdateCachedState else { return }
        if let doc = pdfView.document, !doc.isLocked {
            pageCount = NSNumber(value: doc.pageCount)
        }
    }

    /// Parses Dart's `FitPolicy.WIDTH|HEIGHT|BOTH` creation argument.
    private static func fitPolicy(fromArguments args: [String: Any]?) -> FitPolicy {
        guard let policy = args?["fitPolicy"] as? String else { return .width }
        switch policy {
        case "FitPolicy.HEIGHT":
            return .height
        case "FitPolicy.BOTH":
            return .both
        default:
            // WIDTH and any unknown value → width (matches Dart default).
            return .width
        }
    }

    /// Scale that fits the current (or default) page per `fitPolicy`.
    private func fitScaleForCurrentPolicy() -> CGFloat {
        guard pdfView.document != nil else { return 0 }

        var viewSize = pdfView.bounds.size
        if viewSize.width <= 0 || viewSize.height <= 0 {
            viewSize = bounds.size
        }
        guard viewSize.width > 0, viewSize.height > 0 else { return 0 }

        var candidatePage = pdfView.currentPage ?? defaultPage
        if candidatePage == nil, let document = pdfView.document, document.pageCount > 0 {
            candidatePage = document.page(at: 0)
        }
        guard let page = candidatePage else { return 0 }

        let pageRect = page.bounds(for: pdfView.displayBox)
        guard pageRect.size.width > 0, pageRect.size.height > 0 else { return 0 }

        // Account for page rotation so landscape pages fit correctly (#247).
        var pageWidth = pageRect.size.width
        var pageHeight = pageRect.size.height
        if page.rotation == 90 || page.rotation == 270 {
            swap(&pageWidth, &pageHeight)
        }

        let scaleWidth = viewSize.width / pageWidth
        let scaleHeight = viewSize.height / pageHeight
        let scale: CGFloat
        switch fitPolicy {
        case .height:
            scale = scaleHeight
        case .both:
            // `pdfView.scaleFactorForSizeToFit` is "fit width" in continuous
            // display modes (per PDFView.h), so compute best-fit directly to
            // fit the full page in both axes (matching Android FitPolicy.BOTH).
            scale = min(scaleWidth, scaleHeight)
        case .width:
            scale = scaleWidth
        }

        guard scale.isFinite, scale > 0 else { return 0 }
        return scale
    }

    /// Body of the old `@try` block in `layoutSubviews`.
    ///
    /// - Returns: `false` where the Objective-C code returned from
    ///   `layoutSubviews` early, `true` when it fell through.
    private func applyLayoutUpdates() -> Bool {
        pdfView.frame = bounds

        // Need a page to compute WIDTH/HEIGHT fit; BOTH can use PDFKit helper.
        guard pdfView.document != nil else { return false }
        if !defaultPageSet, let defaultPage {
            pdfView.go(to: defaultPage)
            defaultPageSet = true
        }

        let fitScale = fitScaleForCurrentPolicy()
        // Fit scale can be 0/NaN before the document lays out.
        guard fitScale.isFinite, fitScale > 0 else { return false }
        let minScale = fitScale * minScaleFactor
        let maxScale = fitScale * maxScaleFactor
        guard minScale.isFinite, maxScale.isFinite else { return false }
        pdfView.minScaleFactor = minScale
        pdfView.maxScaleFactor = max(maxScale, minScale)

        // #150: Fit is independent of autoSpacing. Re-apply when:
        //  - we have not yet applied a fit at a real size, or
        //  - the view size changed (placeholder 100x100 → real bounds, or
        //    rotation) and the user is still at the previous fit scale, or
        //  - the view size changed and the user was zoomed — preserve relative
        //    zoom against the new fit baseline.
        let boundsSize = bounds.size
        let sizeChanged = abs(boundsSize.width - lastLayoutSize.width) > 0.5 ||
            abs(boundsSize.height - lastLayoutSize.height) > 0.5
        let nearPreviousFit = lastFitScale > 0 &&
            abs(pdfView.scaleFactor - lastFitScale) <= max(0.02, lastFitScale * 0.02)

        var targetScale = fitScale
        var shouldSetScale = false
        if !hasAppliedInitialFit {
            shouldSetScale = true
        } else if sizeChanged {
            shouldSetScale = true
            if !nearPreviousFit, lastFitScale > 0 {
                let relative = pdfView.scaleFactor / lastFitScale
                if relative.isFinite, relative > 0 {
                    targetScale = fitScale * relative
                }
            }
        }

        if shouldSetScale {
            let clampedScale = min(max(targetScale, pdfView.minScaleFactor), pdfView.maxScaleFactor)
            if clampedScale.isFinite, clampedScale > 0 {
                pdfView.scaleFactor = clampedScale
            }
            lastFitScale = fitScale
            lastLayoutSize = boundsSize
            hasAppliedInitialFit = true
            // First correct fit at a real size — safe to show content (#40).
            // Both callers only get here with a usable size.
            revealContentIfNeeded()
        } else {
            // Still track size so a later change is detected; keep fit baseline.
            lastLayoutSize = boundsSize
            lastFitScale = fitScale
            // Reached only once an earlier pass has fit (hasAppliedInitialFit),
            // so keep content visible after resizes.
            revealContentIfNeeded()
        }

        if !hasSentInitialPage, defaultPageSet,
           let document = pdfView.document, let currentPage = pdfView.currentPage
        {
            hasSentInitialPage = true
            let currentPageIndex = document.index(for: currentPage)
            let pageCount = document.pageCount
            controller?.invokeChannelMethod(
                "onPageChanged",
                arguments: [
                    "page": NSNumber(value: currentPageIndex),
                    "total": NSNumber(value: pageCount),
                ]
            )
        }

        // After scale/layout, pin short documents to the top when requested
        // (#250, #272). PDFKit centers by default.
        if pageAlignment == .top {
            pinContentToTop(animated: false)
        }
        return true
    }

    /// Parses Dart's `PageAlignment.center|top` creation argument.
    private static func pageAlignment(fromArguments args: [String: Any]?) -> PageAlignment {
        guard let raw = args?["pageAlignment"] as? String else { return .center }
        switch raw {
        case "PageAlignment.top":
            return .top
        default:
            return .center
        }
    }

    /// Pins the visible page to the top of the viewport and removes the
    /// vertical centering inset PDFKit applies when content is shorter than
    /// the view (#250, #272).
    private func pinContentToTop(animated: Bool) {
        guard let page = pdfView.currentPage ?? defaultPage else { return }

        // Navigate to the top edge of the page (PDF coords: origin bottom-left).
        let pageBounds = page.bounds(for: pdfView.displayBox)
        let topRect = CGRect(
            x: 0,
            y: max(pageBounds.maxY - 1, pageBounds.minY),
            width: 1,
            height: 1
        )
        pdfView.go(to: topRect, on: page)

        guard let scrollView else { return }

        // Everything in the bottom inset except the free space added on the last
        // pass. Recomputing from this base instead of growing the inset lets it
        // shrink again after a rotation or a zoom past the viewport height, and
        // leaves the iPad's automatic adjustment (safe area) untouched — that
        // lands in `adjustedContentInset`, not here.
        let baseBottom = max(0, scrollView.contentInset.bottom - topAlignmentBottomInset)

        // If the document is shorter than the viewport, PDFKit centers it via
        // content offset / insets. Force free space below the page.
        let contentHeight = scrollView.contentSize.height
        let viewHeight = scrollView.bounds.height
        var inset = scrollView.contentInset
        if contentHeight > 0, contentHeight < viewHeight - 0.5 {
            let extra = viewHeight - contentHeight
            // Keep horizontal insets untouched; put leftover height at the bottom.
            inset.top = 0
            inset.bottom = baseBottom + extra
            topAlignmentBottomInset = extra
            if inset != scrollView.contentInset {
                scrollView.contentInset = inset
            }
            let topY = -scrollView.adjustedContentInset.top
            let offset = CGPoint(x: scrollView.contentOffset.x, y: topY)
            scrollView.setContentOffset(offset, animated: animated)
        } else {
            // Tall document: drop the free space a previous short-content pass
            // added, otherwise a blank scroll region stays below the content.
            if topAlignmentBottomInset != 0 {
                inset.bottom = baseBottom
                topAlignmentBottomInset = 0
                if inset != scrollView.contentInset {
                    scrollView.contentInset = inset
                }
            }
            // Still ensure we are at the top of the current page destination
            // (go(to:) above), without rewriting the remaining insets.
            let topY = -scrollView.adjustedContentInset.top
            if scrollView.contentOffset.y < topY - 0.5 {
                scrollView.setContentOffset(
                    CGPoint(x: scrollView.contentOffset.x, y: topY),
                    animated: animated
                )
            }
        }
    }

    func view() -> UIView {
        pdfView
    }

    // MARK: - Method channel handlers

    func getPageCount(_: FlutterMethodCall, result: FlutterResult) {
        if let pageCount {
            result(pageCount)
            return
        }
        // `pageCount` is only cached once a layout pass has run, which can land
        // after the render callback — most visibly right after an unlock. A
        // still-locked document has no readable pages, so it reports nothing.
        guard let document = pdfView.document, !document.isLocked else {
            result(nil)
            return
        }
        result(NSNumber(value: document.pageCount))
    }

    func getCurrentPageSize(_: FlutterMethodCall, result: FlutterResult) {
        guard let currentPage = pdfView.currentPage else {
            result(FlutterError(code: "INVALID_STATE", message: "No page loaded", details: nil))
            return
        }
        let bounds = currentPage.bounds(for: .mediaBox)
        result([
            NSNumber(value: Float(bounds.size.width)),
            NSNumber(value: Float(bounds.size.height)),
        ])
    }

    private func calculatePosition() -> [NSNumber] {
        var x: Float = 0.0
        var y: Float = 0.0

        if let scrollView {
            x = Float(-(scrollView.contentOffset.x + scrollView.adjustedContentInset.left))
            y = Float(-(scrollView.contentOffset.y + scrollView.adjustedContentInset.top))
        }

        return [NSNumber(value: x), NSNumber(value: y)]
    }

    func getPosition(_: FlutterMethodCall, result: FlutterResult) {
        guard scrollView != nil else {
            result(FlutterError(code: "INVALID_STATE", message: "PDFView not ready", details: nil))
            return
        }
        result(calculatePosition())
    }

    func getScale(_: FlutterMethodCall, result: FlutterResult) {
        result(NSNumber(value: Float(pdfView.scaleFactor)))
    }

    func setPosition(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let scrollView else {
            result(FlutterError(code: "INVALID_STATE", message: "PDFView not ready", details: nil))
            return
        }

        let arguments = call.arguments as? [String: Any]

        let targetX = -(arguments?.float("xPos") ?? 0)
        let targetY = -(arguments?.float("yPos") ?? 0)

        var targetOffset = CGPoint(x: CGFloat(targetX), y: CGFloat(targetY))

        targetOffset.x -= scrollView.adjustedContentInset.left
        targetOffset.y -= scrollView.adjustedContentInset.top
        let minOffsetY = -scrollView.adjustedContentInset.top
        let maxOffsetY = max(
            minOffsetY,
            scrollView.contentSize.height - scrollView.bounds.size.height
                + scrollView.adjustedContentInset.bottom
        )

        if targetOffset.y < minOffsetY {
            targetOffset.y = minOffsetY
        } else if targetOffset.y > maxOffsetY {
            targetOffset.y = maxOffsetY
        }

        scrollView.setContentOffset(targetOffset, animated: false)

        result(NSNumber(value: true))
    }

    func setScale(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let scale = (call.arguments as? [String: Any])?.number("scale"),
              scale.doubleValue > 0.0
        else {
            result(FlutterError(code: "INVALID_ARGS", message: "scale must be > 0", details: nil))
            return
        }
        pdfView.scaleFactor = CGFloat(scale.doubleValue)
        result(NSNumber(value: true))
    }

    func getCurrentPage(_: FlutterMethodCall, result: FlutterResult) {
        guard let document = pdfView.document, let currentPage = pdfView.currentPage else {
            result(nil)
            return
        }
        let pageIndex = document.index(for: currentPage)
        if pageIndex == NSNotFound {
            result(nil)
            return
        }
        result(NSNumber(value: pageIndex))
    }

    func unlock(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let password = (call.arguments as? [String: Any])?["password"] as? String else {
            result(
                FlutterError(code: "INVALID_ARGS", message: "password is required", details: nil)
            )
            return
        }
        // The initial open is deferred until the view has a usable size (#190),
        // so an unlock that lands first has to trigger it.
        if document == nil {
            beginDocumentLoadIfNeeded()
        }
        result(NSNumber(value: applyPassword(password)))
    }

    func reload(_: FlutterMethodCall, result: FlutterResult) {
        // If the initial open was deferred and never completed (still no size),
        // try again now rather than reassigning a nil document.
        if document == nil {
            beginDocumentLoadIfNeeded()
            result(NSNumber(value: document != nil))
            return
        }

        pageCount = nil
        pdfView.document = nil
        pdfView.document = document
        resetFitState()
        isContentRevealed = false
        pdfView.isHidden = true
        if let document, document.pageCount > 0, let firstPage = document.page(at: 0) {
            pdfView.go(to: firstPage)

            let pageBounds = firstPage.bounds(for: .mediaBox)
            pdfView.go(
                to: CGRect(x: 0, y: pageBounds.size.height, width: 1, height: 1),
                on: firstPage
            )

            let fitScale = fitScaleForCurrentPolicy()
            if fitScale.isFinite, fitScale > 0 {
                pdfView.scaleFactor = fitScale
                lastFitScale = fitScale
                lastLayoutSize = bounds.size
                hasAppliedInitialFit = true
                revealContentIfNeeded()
            }
        }

        // iOS reload has never fired render/load callbacks (1.4.5 behaviour, kept
        // for existing apps). When the fit scale was not computable yet the view
        // is still hidden: let the next layout pass apply the fit, and reveal
        // after it regardless so the document cannot stay blank.
        setNeedsLayout()
        if !isContentRevealed {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.hasUsableSize(self.bounds.size) else { return }
                self.layoutIfNeeded()
                self.revealContentIfNeeded()
            }
        }
        result(NSNumber(value: true))
    }

    func setPage(_ call: FlutterMethodCall, result: FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        // Objective-C read this as an NSUInteger, so a negative index wrapped
        // around and failed the bounds check below.
        let requestedPage = arguments?.number("page")?.int64Value ?? 0
        // #251: Android animates via jumpTo(page, withAnimation). PDFKit has no
        // equivalent scroll animation for go(to:), so the flag is accepted and
        // ignored — the jump is always instant.
        let pageCount = pdfView.document?.pageCount ?? 0
        guard requestedPage >= 0, requestedPage < Int64(pageCount),
              let page = pdfView.document?.page(at: Int(requestedPage))
        else {
            result(
                FlutterError(
                    code: "INVALID_PAGE",
                    message: "Page index out of bounds",
                    details: nil
                )
            )
            return
        }

        pdfView.go(to: page)
        if pageAlignment == .top {
            pinContentToTop(animated: false)
        }
        result(NSNumber(value: true))
    }

    /// Applies `displaysPageBreaks` + `pageBreakMargins` from [autoSpacing],
    /// [pageAlignment], and optional user [spacing] (#335 / #272 / #150).
    private func applyPageBreakMargins() {
        pdfView.displaysPageBreaks = autoSpacing
        guard autoSpacing else {
            pdfView.pageBreakMargins = .zero
            return
        }
        if pageAlignment == .top {
            let gap = spacing ?? 8
            pdfView.pageBreakMargins = UIEdgeInsets(top: 0, left: 0, bottom: gap, right: 0)
        } else {
            let gap = spacing ?? 4
            pdfView.pageBreakMargins = UIEdgeInsets(top: gap, left: 0, bottom: gap, right: 0)
        }
    }

    /// Applies the settings Dart pushes when a `PDFView` is rebuilt with
    /// different values.
    ///
    /// Until 2.0.0 this was a no-op stub and every key was silently dropped, so
    /// apps that relied on updates not taking effect will now see them applied.
    /// Keys iOS cannot honour (`pageFling`, `pageSnap`) and keys it does not know
    /// are accepted and ignored — never rejected — because a `FlutterError` here
    /// surfaces as an unhandled exception in the app's build phase.
    func onUpdateSettings(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let settings = call.arguments as? [String: Any] else {
            result(nil)
            return
        }

        // The initial open waits for a usable size (#190). Until it starts there
        // is no document to unlock or re-render, and the open reads
        // `pendingLoadArguments`, so fold the update in there instead; the
        // creation args and updates share one key set. A null password clears
        // the pending one; any other null keeps the pending value, as the
        // runtime paths below do.
        if !documentLoadStarted {
            var pending = pendingLoadArguments ?? [:]
            for (key, value) in settings {
                if value is NSNull {
                    if key == "password" {
                        pending.removeValue(forKey: key)
                    }
                    continue
                }
                pending[key] = value
            }
            pendingLoadArguments = pending
            result(nil)
            return
        }

        // A rebuild with a new password reopens the document; a null one
        // arrives as NSNull and is ignored here. PDFKit cannot re-lock an
        // unlocked PDFDocument, so unlike Android a cleared password keeps the
        // document open — documented on `PDFView.password`.
        if let password = settings["password"] as? String {
            applyPassword(password)
        }

        // `colorMode` and `backgroundColor` arrive in the same map and both want
        // the view repainted, so state is recorded first and the (expensive)
        // re-render runs once at the end.
        var needsRerender = false

        if settings.keys.contains("colorMode"),
           let mode = Self.colorMode(fromSettings: settings)
        {
            needsRerender = setColorMode(mode)
        }

        if settings.keys.contains("backgroundColor"), let color = settings.color("backgroundColor") {
            // Only pages go through the color matrix on iOS, so the gutter is set
            // to exactly what Dart asked for. A present-but-null value keeps the
            // current color (documented: clearing back to null is not supported).
            pdfView.backgroundColor = color
            backgroundColor = color
        }

        if settings.keys.contains("preventLinkNavigation") {
            preventLinkNavigation = settings.bool("preventLinkNavigation")
        }

        if settings.keys.contains("enableSwipe") {
            swipeEnabledOverride = settings.bool("enableSwipe")
            applySwipeEnabled()
            // Scrolling alone is not swiping: a view created with
            // `enableSwipe: false` sits in `.singlePage`, so the layout has to
            // be re-derived too or the update cannot move between pages.
            applyPagingConfiguration()
        }

        if settings.keys.contains("minZoom") || settings.keys.contains("maxZoom") {
            // Either key can arrive on its own; keep the other multiplier.
            var minZoom = minScaleFactor
            var maxZoom = maxScaleFactor
            if let requested = settings.number("minZoom")?.doubleValue, requested > 0 {
                minZoom = CGFloat(requested)
            }
            if let requested = settings.number("maxZoom")?.doubleValue, requested > 0 {
                maxZoom = CGFloat(requested)
            }
            // Unlike setZoomLimits this cannot report INVALID_ARGS, so an
            // inverted pair is dropped rather than applied.
            if minZoom > 0, maxZoom >= minZoom {
                applyZoomLimits(minZoom: minZoom, maxZoom: maxZoom)
            }
        }


        if settings.keys.contains("pageAlignment") {
            pageAlignment = Self.pageAlignment(fromArguments: settings)
            // Update page-break margins to match top vs center (#272 / #335).
            applyPageBreakMargins()
            if pageAlignment == .top {
                pinContentToTop(animated: false)
            } else if let scrollView {
                // Give back only what top alignment added; an inset the system
                // owns is not ours to clear.
                var inset = scrollView.contentInset
                inset.bottom = max(0, inset.bottom - topAlignmentBottomInset)
                topAlignmentBottomInset = 0
                scrollView.contentInset = inset
            }
            setNeedsLayout()
        }

        var textInteractionChanged = false
        if settings.keys.contains("enableTextSelection") {
            enableTextSelection = settings.bool("enableTextSelection")
            textInteractionChanged = true
        }
        if settings.keys.contains("enableCopy") {
            enableCopy = settings.bool("enableCopy")
            textInteractionChanged = true
        }
        if textInteractionChanged {
            applyTextInteractionSettings()
        }

        if needsRerender {
            rerenderPreservingPosition()
        }
        result(nil)
    }

    // MARK: - Text layer (#285 selection, #137 search, #108 copy)

    /// Pushes the selection / copy policy onto the PDFKit view.
    private func applyTextInteractionSettings() {
        // Copy needs something selected, so disabling selection disables copy too.
        let allowCopy = enableCopy && enableTextSelection
        pdfView.enableCopy = allowCopy
        document?.allowCopyingOverride = allowCopy
        setDragInteractionsEnabled(allowCopy)
        setLongPressGesturesEnabled(enableTextSelection)
        if !enableTextSelection {
            clearActiveSelection(notify: true)
        }
    }

    /// Enables or disables drag interactions across PDFKit's view hierarchy so
    /// selected text cannot be dragged out when copying is disabled (#108).
    private func setDragInteractionsEnabled(_ enabled: Bool) {
        func apply(to view: UIView) {
            for interaction in view.interactions {
                if let drag = interaction as? UIDragInteraction {
                    drag.isEnabled = enabled
                }
            }
            for subview in view.subviews {
                apply(to: subview)
            }
        }
        apply(to: pdfView)
    }

    /// Enables or disables the long-press recognizers that start text selection.
    ///
    /// PDFKit spreads them across nested page views, so the whole subtree is
    /// walked rather than just `pdfView` itself.
    private func setLongPressGesturesEnabled(_ enabled: Bool) {
        func apply(to view: UIView) {
            for recognizer in view.gestureRecognizers ?? []
                where recognizer is UILongPressGestureRecognizer
            {
                recognizer.isEnabled = enabled
            }
            for subview in view.subviews {
                apply(to: subview)
            }
        }
        apply(to: pdfView)
    }

    @objc private func handleSelectionChanged(_: Notification) {
        guard enableTextSelection else {
            // Clear anything that slipped through after selection was disabled.
            if pdfView.currentSelection != nil {
                pdfView.clearSelection()
            }
            return
        }
        let text = pdfView.currentSelection?.string
        guard text != lastReportedSelectionText else { return }
        lastReportedSelectionText = text
        reportSelectionChanged(text)
    }

    /// Sends `onTextSelectionChanged`, encoding "no selection" as `NSNull`.
    private func reportSelectionChanged(_ text: String?) {
        var arguments: [String: Any] = [:]
        arguments["text"] = text ?? NSNull()
        controller?.invokeChannelMethod("onTextSelectionChanged", arguments: arguments)
    }

    private func clearActiveSelection(notify: Bool) {
        pdfView.clearSelection()
        let hadSelection = lastReportedSelectionText != nil
        lastReportedSelectionText = nil
        if notify, hadSelection {
            reportSelectionChanged(nil)
        }
    }

    /// Describes the match at [index] for Dart, or nil when out of range.
    private func matchMap(at index: Int) -> [String: Any]? {
        guard index >= 0, index < searchSelections.count else { return nil }
        let selection = searchSelections[index]
        var pageIndex = 0
        if let page = selection.pages.first, let document {
            // `index(for:)` is non-optional and reports NSNotFound on a miss.
            let found = document.index(for: page)
            if found != NSNotFound {
                pageIndex = found
            }
        }
        var map: [String: Any] = ["pageIndex": pageIndex, "matchIndex": index]
        map["text"] = selection.string ?? NSNull()
        return map
    }

    @discardableResult
    private func activateSearchMatch(at index: Int, animate: Bool) -> [String: Any]? {
        guard index >= 0, index < searchSelections.count else { return nil }
        currentSearchIndex = index
        let selection = searchSelections[index]
        // Highlight every match; currentSelection marks the active one.
        pdfView.highlightedSelections = searchSelections
        searchOwnedSelection = selection
        pdfView.setCurrentSelection(selection, animate: animate)
        pdfView.go(to: selection)
        let map = matchMap(at: index)
        reportSearchResultChanged(currentIndex: index, total: searchSelections.count)
        return map
    }

    private func reportSearchResultChanged(currentIndex: Int, total: Int) {
        controller?.invokeChannelMethod(
            "onSearchResultChanged",
            arguments: ["currentIndex": currentIndex, "total": total]
        )
    }

    private func clearSearchState(notify: Bool) {
        searchSelections = []
        currentSearchIndex = -1
        pdfView.highlightedSelections = nil
        clearSearchOwnedSelection()
        if notify {
            reportSearchResultChanged(currentIndex: -1, total: 0)
        }
    }

    /// Clears the current selection if the search installed it, so a finished
    /// search does not leave its last match selected (and copyable or returned
    /// by `getSelectedText`). A selection the user made is left alone.
    private func clearSearchOwnedSelection() {
        guard let owned = searchOwnedSelection else { return }
        searchOwnedSelection = nil
        guard let current = pdfView.currentSelection, isSameSelection(current, owned) else {
            return
        }
        clearActiveSelection(notify: true)
    }

    /// PDFKit may hand back a copy rather than the instance it was given, so
    /// selections are compared by text, page and bounds as well as identity.
    private func isSameSelection(_ lhs: PDFSelection, _ rhs: PDFSelection) -> Bool {
        if lhs === rhs { return true }
        guard lhs.string == rhs.string,
              let page = lhs.pages.first,
              rhs.pages.first == page
        else { return false }
        return lhs.bounds(for: page) == rhs.bounds(for: page)
    }

    func searchText(_ call: FlutterMethodCall, result: FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        let query = arguments?["query"] as? String ?? ""
        let caseSensitive = arguments?.number("caseSensitive")?.boolValue ?? false

        guard !query.isEmpty, let document, !document.isLocked else {
            clearSearchState(notify: true)
            result([])
            return
        }

        var options: NSString.CompareOptions = []
        if !caseSensitive {
            options.insert(.caseInsensitive)
        }
        searchSelections = document.findString(query, withOptions: options)

        guard !searchSelections.isEmpty else {
            // Also drops the previous search's active match.
            clearSearchState(notify: true)
            result([])
            return
        }

        // Activate the first hit so the user sees a result immediately.
        activateSearchMatch(at: 0, animate: true)
        result((0 ..< searchSelections.count).compactMap { matchMap(at: $0) })
    }

    func nextMatch(_: FlutterMethodCall, result: FlutterResult) {
        guard !searchSelections.isEmpty else {
            result(nil)
            return
        }
        let next = (currentSearchIndex + 1) % searchSelections.count
        result(activateSearchMatch(at: next, animate: true))
    }

    func previousMatch(_: FlutterMethodCall, result: FlutterResult) {
        guard !searchSelections.isEmpty else {
            result(nil)
            return
        }
        let previous = currentSearchIndex <= 0
            ? searchSelections.count - 1
            : currentSearchIndex - 1
        result(activateSearchMatch(at: previous, animate: true))
    }

    func setCurrentMatch(_ call: FlutterMethodCall, result: FlutterResult) {
        let index = (call.arguments as? [String: Any])?.integer("index") ?? -1
        result(activateSearchMatch(at: index, animate: true))
    }

    func clearSearch(_: FlutterMethodCall, result: FlutterResult) {
        clearSearchState(notify: true)
        result(nil)
    }

    func getSelectedText(_: FlutterMethodCall, result: FlutterResult) {
        guard enableTextSelection else {
            result(nil)
            return
        }
        result(pdfView.currentSelection?.string)
    }

    func clearSelection(_: FlutterMethodCall, result: FlutterResult) {
        clearActiveSelection(notify: true)
        result(nil)
    }

    func setZoomLimits(_ call: FlutterMethodCall, result: FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        let minZoom = CGFloat(arguments?.double("minZoom") ?? 0)
        let maxZoom = CGFloat(arguments?.double("maxZoom") ?? 0)
        // Match Android's validation (INVALID_ARGS) instead of silently
        // accepting zero/inverted limits.
        guard minZoom > 0, maxZoom > 0, maxZoom >= minZoom else {
            result(
                FlutterError(
                    code: "INVALID_ARGS",
                    message: "Expected 0 < minZoom \u{2264} maxZoom",
                    details: nil
                )
            )
            return
        }
        applyZoomLimits(minZoom: minZoom, maxZoom: maxZoom)
        result(NSNumber(value: true))
    }

    /// Stores the zoom multipliers and derives PDFKit's absolute limits from the
    /// current fit scale. Callers are responsible for validating the pair.
    /// The fit scale for the current policy, or PDFKit's size-to-fit when that
    /// is not usable yet. Can still be 0/NaN before the document lays out.
    private func resolvedFitScale() -> CGFloat {
        let fitScale = fitScaleForCurrentPolicy()
        return fitScale.isFinite && fitScale > 0 ? fitScale : pdfView.scaleFactorForSizeToFit
    }

    /// Forgets the #150 fit baseline so the next layout pass fits again.
    private func resetFitState() {
        hasAppliedInitialFit = false
        lastFitScale = 0
        lastLayoutSize = .zero
    }

    /// Restores the reader's place after PDFKit reset its scale factors: the
    /// zoom limits first (or the restore is clamped away), then the scale and
    /// the destination, falling back to the page.
    private func restoreViewport(scale: CGFloat, destination: PDFDestination?, page: PDFPage?) {
        applyZoomLimits(minZoom: minScaleFactor, maxZoom: maxScaleFactor)
        if scale.isFinite, scale > 0 {
            pdfView.scaleFactor = scale
        }
        if let destination {
            pdfView.go(to: destination)
        } else if let page {
            pdfView.go(to: page)
        }
    }

    private func applyZoomLimits(minZoom: CGFloat, maxZoom: CGFloat) {
        // Persist the multipliers — applyLayoutUpdates re-derives PDFKit's
        // min/max from these on every layout pass, so writing only the PDFKit
        // values would be reverted by the next rotation/resize.
        minScaleFactor = minZoom
        maxScaleFactor = maxZoom
        let fitScale = resolvedFitScale()
        // Before the document lays out, fitScale can still be 0/NaN — skip the
        // immediate application and let the next layout pass apply the stored
        // multipliers instead of feeding NaN into PDFKit (#268).
        if fitScale.isFinite, fitScale > 0 {
            let minScale = fitScale * minZoom
            let maxScale = fitScale * maxZoom
            pdfView.minScaleFactor = minScale
            pdfView.maxScaleFactor = max(maxScale, minScale)
        }
    }

    private func applySwipeEnabled() {
        guard let enabled = swipeEnabledOverride else { return }
        // The scroll view is discovered asynchronously after load, so fall back to
        // a fresh lookup if the update lands first.
        let target = scrollView ?? findScrollView(pdfView)
        target?.isScrollEnabled = enabled
    }

    /// The page layout the current swipe state implies.
    ///
    /// UIPageViewController flips one page at a time — only match the API for
    /// horizontal book-style paging. Vertical layouts scroll continuously so iOS
    /// behaves like Android (#204). With swiping off, a single page is shown and
    /// the neighbouring pages stay out of reach.
    private func derivedPagingConfiguration() -> (usePageViewController: Bool, displayMode: PDFDisplayMode) {
        let enableSwipe = isSwipeEnabled
        let paging = pageFling && swipeHorizontal && enableSwipe
        return (paging, (enableSwipe && !paging) ? .singlePageContinuous : .singlePage)
    }

    /// Re-applies [derivedPagingConfiguration] after `enableSwipe` changed at
    /// runtime, keeping the reader's page and zoom.
    ///
    /// PDFKit rebuilds its view hierarchy for either change — and
    /// `usePageViewController` replaces the scroll view outright — so the
    /// position is captured first and the scroll view re-adopted afterwards.
    private func applyPagingConfiguration() {
        // Before the document opens, `loadDocument` derives this from the same
        // state, so there is nothing to re-apply yet.
        guard pdfView.document != nil else { return }

        let paging = derivedPagingConfiguration()
        guard paging.usePageViewController != useHorizontalPaging
            || paging.displayMode != pdfView.displayMode
        else {
            return
        }

        let savedScale = pdfView.scaleFactor
        let savedDestination = pdfView.currentDestination
        let savedPage = pdfView.currentPage

        // The page churn a rebuild causes is not a page change for Dart.
        isRerendering = true
        catchingNSException {
            if paging.usePageViewController != useHorizontalPaging {
                useHorizontalPaging = paging.usePageViewController
                pdfView.usePageViewController(useHorizontalPaging, withViewOptions: nil)
            }
            pdfView.displayMode = paging.displayMode
            rebindScrollView()

            // A rebuild resets PDFKit's own scale factors, so re-derive them
            // before restoring the scale or the restore is clamped away.
            restoreViewport(scale: savedScale, destination: savedDestination, page: savedPage)
        } onException: { error in
            NSLog(
                "Warning: Failed to apply swipe display mode: %@",
                error.pdfExceptionReason
            )
        }
        isRerendering = false

        applySwipeEnabled()
        if pageAlignment == .top {
            pinContentToTop(animated: false)
        }
        setNeedsLayout()
    }

    // MARK: - Color mode

    /// Parses `colorMode` (`"PdfColorMode.dark"`, `"dark"`, …). `nil` when the
    /// key is missing or unrecognised. Dart always sends `colorMode`, so the
    /// deprecated `nightMode` key is never consulted.
    private static func colorMode(fromSettings settings: [String: Any]?) -> FPVColorMode? {
        if let raw = settings?["colorMode"] as? String {
            // Accepts both `enum.toString()` and `enum.name` spellings.
            let token = (raw.split(separator: ".").last.map(String.init) ?? raw).lowercased()
            switch token {
            case "light":
                return .light
            case "dark":
                return .dark
            case "system":
                return .system
            default:
                break
            }
        }
        return nil
    }

    /// - Returns: `true` when the resolved mode actually changed, i.e. when the
    ///   caller has to force a re-render.
    @discardableResult
    private func setColorMode(_ mode: FPVColorMode) -> Bool {
        let resolved: Bool
        switch mode {
        case .light:
            resolved = false
        case .dark:
            resolved = true
        case .system:
            // Dart normally resolves `system` from the app's Theme; this is only
            // the fallback for a caller that passes it through verbatim.
            resolved = traitCollection.userInterfaceStyle == .dark
        }
        guard resolved != isDarkMode else { return false }
        isDarkMode = resolved
        return true
    }

    /// Forces every visible page through `FPVThemedPage.draw` again without
    /// losing the reader's place.
    ///
    /// PDFKit caches rendered pages and exposes no cache-flush API, so the
    /// document has to be handed back to the view — the same primitive `reload`
    /// uses. Unlike `reload` this restores the page, scale and scroll offset, and
    /// leaves the #150 fit state (`hasAppliedInitialFit` / `lastFitScale` /
    /// `lastLayoutSize`) untouched so the next layout pass does not re-fit.
    private func rerenderPreservingPosition() {
        guard let document = pdfView.document else { return }

        let savedScale = pdfView.scaleFactor
        let savedDestination = pdfView.currentDestination
        let savedOffset = scrollView?.contentOffset
        let savedPage = pdfView.currentPage

        isRerendering = true
        catchingNSException {
            pdfView.document = nil
            pdfView.document = document

            // Reassigning the document resets PDFKit's own min/max scale factors,
            // so re-derive them before restoring the scale — otherwise the restore
            // is clamped to PDFKit's defaults.
            restoreViewport(scale: savedScale, destination: savedDestination, page: savedPage)
            // The destination restores the page and the point within it; the raw
            // offset pins the remaining sub-page scroll. PDFKit keeps the same
            // scroll view across a document swap, so the cached reference (and the
            // contentOffset observation on it) stays valid.
            if let savedOffset, let scrollView {
                scrollView.setContentOffset(savedOffset, animated: false)
            }
            applySwipeEnabled()
        } onException: { error in
            NSLog("Warning: Failed to re-render after settings update: %@", error.pdfExceptionReason)
        }
        isRerendering = false
    }

    /// Captures the currently visible PDF contents and writes a PNG to `fileName`.
    ///
    /// Flutter platform views / hybrid composition leave `drawHierarchy` and
    /// snapshot helpers blank (white). We rasterize the real PDFKit layer, and
    /// if that is still empty fall back to drawing the current [PDFPage]
    /// into the viewport (#175).
    func getScreenshot(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let fileName = (call.arguments as? [String: Any])?["fileName"] as? String,
              !fileName.isEmpty
        else {
            result(
                FlutterError(code: "FAIL", message: "fileName is required", details: nil)
            )
            return
        }

        let outputURL = URL(fileURLWithPath: fileName)
        // Require a directory component so we don't silently write next to CWD.
        guard outputURL.pathComponents.count > 1,
              !outputURL.deletingLastPathComponent().path.isEmpty
        else {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "fileName must include a directory path",
                    details: nil
                )
            )
            return
        }

        let size = pdfView.bounds.size
        guard size.width > 0, size.height > 0 else {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "PDFView is not laid out yet",
                    details: nil
                )
            )
            return
        }

        var captureError: NSError?
        var captured: UIImage?
        catchingNSException {
            captured = self.capturePDFImage(size: size)
        } onException: { error in
            captureError = error
            NSLog("getScreenshot capture failed: %@", error.pdfExceptionDescription)
        }

        if let captureError {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "Failed to generate image",
                    details: captureError.pdfExceptionReason
                )
            )
            return
        }
        guard let captured else {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "Failed to generate image",
                    details: nil
                )
            )
            return
        }
        guard let data = captured.pngData() else {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "Failed to generate image",
                    details: "PNG encoding failed"
                )
            )
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: outputURL, options: .atomic)
            result(outputURL.path)
        } catch {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "Failed to generate image",
                    details: error.localizedDescription
                )
            )
        }
    }

    /// Renders the visible PDF into a bitmap without relying on drawing-cache /
    /// hierarchy snapshots (blank under Flutter platform views).
    private func capturePDFImage(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = UIScreen.main.scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        // 1) Preferred: rasterize the PDFKit layer (includes zoom/scroll).
        let layerImage = renderer.image { ctx in
            let cg = ctx.cgContext
            captureBackgroundColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            pdfView.layer.render(in: cg)
        }
        if !isMostlyBlank(layerImage) {
            return layerImage
        }

        // 2) Fallback: draw the current page into the viewport via PDFKit.
        //    This always has real page content even when the platform-view layer
        //    is not snapshot-friendly.
        return renderer.image { ctx in
            let cg = ctx.cgContext
            captureBackgroundColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // Draw each visible page where PDFKit currently shows it, so zoom
            // and scroll offset match what the user sees.
            let box = pdfView.displayBox
            var drewVisiblePage = false
            for page in pdfView.visiblePages {
                let viewRect = pdfView.convert(page.bounds(for: box), from: page)
                guard viewRect.width > 0, viewRect.height > 0,
                      viewRect.intersects(CGRect(origin: .zero, size: size))
                else { continue }
                if Self.draw(page, box: box, into: viewRect, of: cg) {
                    drewVisiblePage = true
                }
            }
            if drewVisiblePage { return }

            // Last resort (no layout yet): fit the current page into the viewport,
            // preserving aspect and centering it.
            guard let page = pdfView.currentPage else { return }
            let pageSize = Self.rotatedSize(of: page, box: box)
            guard pageSize.width > 0, pageSize.height > 0 else { return }
            let scale = min(size.width / pageSize.width, size.height / pageSize.height)
            let drawWidth = pageSize.width * scale
            let drawHeight = pageSize.height * scale
            let target = CGRect(
                x: (size.width - drawWidth) / 2,
                y: (size.height - drawHeight) / 2,
                width: drawWidth,
                height: drawHeight
            )
            _ = Self.draw(page, box: box, into: target, of: cg)
        }
    }

    /// Size of `box` as displayed, i.e. with width and height swapped for a
    /// page rotated by 90° or 270°.
    private static func rotatedSize(of page: PDFPage, box: PDFDisplayBox) -> CGSize {
        let bounds = page.bounds(for: box)
        let quarterTurns = ((page.rotation % 360) + 360) % 360 / 90
        return quarterTurns % 2 == 1
            ? CGSize(width: bounds.height, height: bounds.width)
            : bounds.size
    }

    /// Draws `page` so its displayed (rotated) `box` exactly fills `rect`, given
    /// in UIKit (top-left origin) coordinates of `context`.
    ///
    /// `PDFPage.transform(_:for:)` maps the box — rotation included — onto
    /// `(0, 0, rotatedWidth, rotatedHeight)` in bottom-up PDF space; the flip and
    /// scale before it place that square onto `rect`.
    private static func draw(
        _ page: PDFPage,
        box: PDFDisplayBox,
        into rect: CGRect,
        of context: CGContext
    ) -> Bool {
        let pageSize = rotatedSize(of: page, box: box)
        guard pageSize.width > 0, pageSize.height > 0 else { return false }
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / pageSize.width, y: -rect.height / pageSize.height)
        page.transform(context, for: box)
        page.draw(with: box, to: context)
        context.restoreGState()
        return true
    }

    /// The color both capture passes fill behind the page — and the reference
    /// the blank check measures against.
    private var captureBackgroundColor: UIColor {
        pdfView.backgroundColor ?? .white
    }

    /// The 8-bit components a full-coverage fill with `color` leaves in the
    /// opaque capture bitmap. Falls back to white, the color
    /// `capturePDFImage` fills with when the view has no background.
    private static func sampleComponents(
        of color: UIColor,
        for traits: UITraitCollection
    ) -> (r: Int, g: Int, b: Int) {
        var red: CGFloat = 1
        var green: CGFloat = 1
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        guard color.resolvedColor(with: traits)
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        else {
            return (255, 255, 255)
        }
        // The capture context is opaque and starts black, so a translucent
        // background composites down toward black.
        let component = { (value: CGFloat) -> Int in
            Int((min(max(value * alpha, 0), 1) * 255).rounded())
        }
        return (component(red), component(green), component(blue))
    }

    /// True when the image is effectively the configured background color, i.e.
    /// a failed snapshot with no page content in it.
    private func isMostlyBlank(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return true }
        // Downscale into a tiny buffer so we only inspect a handful of pixels.
        let sampleW = 16
        let sampleH = 16
        let bytesPerPixel = 4
        let bytesPerRow = bytesPerPixel * sampleW
        var data = [UInt8](repeating: 0, count: bytesPerRow * sampleH)
        guard let context = CGContext(
            data: &data,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        // Ink is anything that differs from the background the capture filled
        // with — comparing against white instead made every sample of a dark
        // or tinted background look like content, so a solid-color snapshot
        // was returned rather than the page fallback (#175).
        let background = Self.sampleComponents(of: captureBackgroundColor, for: traitCollection)
        // Same slack the old fixed 250/255 white threshold allowed.
        let tolerance = 5
        var inkPixels = 0
        let total = sampleW * sampleH
        for i in 0..<total {
            let offset = i * bytesPerPixel
            let r = Int(data[offset])
            let g = Int(data[offset + 1])
            let b = Int(data[offset + 2])
            if abs(r - background.r) > tolerance
                || abs(g - background.g) > tolerance
                || abs(b - background.b) > tolerance
            {
                inkPixels += 1
            }
        }
        // If fewer than ~2% of samples have ink, treat as a blank capture.
        return (Double(inkPixels) / Double(total)) < 0.02
    }

    // MARK: - Callbacks

    @objc private func handlePageChanged(_: Notification) {
        // Swapping the document out and back fires this for the intermediate
        // state; the page the user is on has not actually changed.
        if isRerendering {
            return
        }
        guard let document = pdfView.document, let currentPage = pdfView.currentPage else {
            return
        }
        let pageIndex = document.index(for: currentPage)
        if pageIndex == NSNotFound {
            return
        }
        hasSentInitialPage = true
        controller?.invokeChannelMethod(
            "onPageChanged",
            arguments: [
                "page": NSNumber(value: pageIndex),
                "total": NSNumber(value: document.pageCount),
            ]
        )
    }

    private func handleRenderCompleted(_ pages: NSNumber) {
        // If fit applied earlier we already revealed; if not (edge case where
        // scale was not yet computable), still show so #190 does not leave a
        // permanently hidden view after onRender.
        if hasAppliedInitialFit || hasUsableSize(bounds.size) {
            revealContentIfNeeded()
        }
        controller?.invokeChannelMethod("onRender", arguments: ["pages": pages])
        if !didLoadComplete {
            didLoadComplete = true
            controller?.invokeChannelMethod("onLoadComplete", arguments: ["pages": pages])
        }
        startObserving()
        // Post one more layout pass after PDFKit finishes installing pages so
        // the first visible frame uses the real bounds (#127).
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hasUsableSize(self.bounds.size) else { return }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    private func handleOnDraw() {
        let position = calculatePosition()
        controller?.invokeChannelMethod(
            "onDraw",
            arguments: [
                "pdfXOffset": position[0],
                "pdfYOffset": position[1],
                "pdfScale": NSNumber(value: Float(pdfView.scaleFactor)),
            ]
        )
    }

    // MARK: - PDFViewDelegate

    func pdfViewWillClick(onLink _: PDFView, with url: URL) {
        if !preventLinkNavigation {
            UIApplication.shared.open(url, options: [:]) { success in
                if success {
                    NSLog("URL opened successfully")
                } else {
                    NSLog("Failed to open URL")
                }
            }
        }
        controller?.invokeChannelMethod("onLinkHandler", arguments: url.absoluteString)
    }

    // MARK: - Gestures

    @objc private func onSingleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        // Skip while scrolling so page-fling / drag does not look like a tap.
        // `isScrolling` is only maintained on iPad, where the plugin is the
        // scroll view's delegate, so the scroll view's own state covers iPhone
        // (a tap that stops a fling is caught while still decelerating).
        if isScrolling || scrollView?.isDragging == true || scrollView?.isDecelerating == true {
            return
        }
        controller?.invokeChannelMethod("onTap", arguments: nil)
    }

    @objc private func onDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }

        // Prevent zooming during scrolling
        if isScrolling {
            return
        }

        catchingNSException {
            let fitScale = resolvedFitScale()
            guard fitScale.isFinite, fitScale > 0 else {
                return
            }
            let atFit = abs(pdfView.scaleFactor - fitScale) <= max(0.02, fitScale * 0.02)
            if atFit {
                let point = recognizer.location(in: pdfView)
                if let page = pdfView.page(for: point, nearest: true) {
                    let pdfPoint = pdfView.convert(point, to: page)
                    let rect = page.bounds(for: .mediaBox)
                    let destination = PDFDestination(
                        page: page,
                        at: CGPoint(
                            x: pdfPoint.x - (rect.size.width / 4),
                            y: pdfPoint.y + (rect.size.height / 4)
                        )
                    )
                    UIView.animate(withDuration: 0.2) {
                        self.pdfView.scaleFactor = fitScale * 2
                        self.pdfView.go(to: destination)
                    }
                }
            } else {
                UIView.animate(withDuration: 0.2) {
                    self.pdfView.scaleFactor = fitScale
                    self.lastFitScale = fitScale
                }
            }
        } onException: { error in
            NSLog("Warning: Double-tap zoom failed: %@", error.pdfExceptionReason)
        }
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Allow double-tap to work with scroll gestures. Also allow PDF scroll
        // gestures to compete with a parent Flutter ScrollView (#265) — the
        // Flutter-side EagerGestureRecognizer (if set) still owns claim priority.
        if gestureRecognizer is UITapGestureRecognizer {
            return true
        }
        if gestureRecognizer is UIPanGestureRecognizer
            || otherGestureRecognizer is UIPanGestureRecognizer
        {
            return true
        }
        return false
    }

    // `UIView` already implements this, so this is an override rather than a
    // plain `UIGestureRecognizerDelegate` conformance — same as Objective-C.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // Prevent gesture conflicts during scrolling on iPad
        if isIPad, isScrolling, gestureRecognizer is UITapGestureRecognizer {
            return false
        }
        return true
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_: UIScrollView) {
        isScrolling = true
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            isScrolling = false
        }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) {
        isScrolling = false
    }

    func scrollViewDidEndScrollingAnimation(_: UIScrollView) {
        isScrolling = false
    }
}
