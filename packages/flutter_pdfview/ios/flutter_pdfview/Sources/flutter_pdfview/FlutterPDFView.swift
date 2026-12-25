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
        case "getFitScale":
            pdfView.getFitScale(call, result: result)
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
        case "isTextLayerSupported", "isOutlineSupported":
            result(true)
        case "getOutline":
            pdfView.getOutline(result: result)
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
        case "getSelectedTextAreas":
            pdfView.getSelectedTextAreas(result: result)
        case "clearSelection":
            pdfView.clearSelection(call, result: result)
        case "viewToPage":
            pdfView.viewToPage(call, result: result)
        case "pageToView":
            pdfView.pageToView(call, result: result)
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
    private static let blockedActionKeywords = ["share", "define", "lookup", "translate", "searchweb"]
    private static let blockedMenuKeywords = ["copy", "cut"] + blockedActionKeywords

    var enableCopy = true

    /// The titles of the app's own actions for selected text.
    var selectionActions: [String] = [] {
        didSet {
            if selectionActions != oldValue { resetMenuController() }
        }
    }

    var onSelectionAction: ((_ index: Int, _ title: String) -> Void)?

    /// Whether the user selected text. A search match is a selection of PDFKit, too.
    var hasUserSelection: () -> Bool = { false }

    /// Set with the page view controller. PDFKit's own property for it cannot be
    /// read yet when UIKit asks for the safe area in `init`.
    var fillsWidth = false

    /// The page view controller starts the pages at the safe area, beside the
    /// notch of a phone in landscape. They are fitted to the whole width, as in
    /// the other layouts, so their end was cut off.
    override var safeAreaInsets: UIEdgeInsets {
        let insets = super.safeAreaInsets
        guard fillsWidth else { return insets }
        return UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
    }

    override func copy(_ sender: Any?) {
        guard enableCopy else { return }
        super.copy(sender)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if let index = Self.selectionActionIndex(of: action) {
            return hasUserSelection() && selectionActions.indices.contains(index)
        }
        guard !enableCopy else {
            return super.canPerformAction(action, withSender: sender)
        }
        return !Self.isBlockedAction(action) && super.canPerformAction(action, withSender: sender)
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        if !enableCopy {
            builder.remove(menu: .lookup)
            builder.remove(menu: .share)
            builder.remove(menu: .services)
            builder.replaceChildren(ofMenu: .standardEdit) { children in
                children.filter { !Self.isBlockedMenuElement($0) }
            }
        }
        if #available(iOS 16.0, *), builder.system == .context, hasUserSelection(), !selectionActions.isEmpty {
            builder.insertSibling(selectionActionsMenu(), afterMenu: .standardEdit)
        }
    }

    private func selectionActionsMenu() -> UIMenu {
        UIMenu(title: "", options: .displayInline, children: selectionActions.enumerated().map { index, title in
            UIAction(title: title) { [weak self] _ in self?.onSelectionAction?(index, title) }
        })
    }

    private static func isBlockedAction(_ action: Selector) -> Bool {
        if action == #selector(copy(_:)) || action == #selector(cut(_:)) {
            return true
        }
        let name = action.description.lowercased()
        return blockedActionKeywords.contains { name.contains($0) }
    }

    private static func isBlockedMenuElement(_ element: UIMenuElement) -> Bool {
        if let command = element as? UICommand {
            return isBlockedAction(command.action)
        }
        if let action = element as? UIAction {
            let id = action.identifier.rawValue.lowercased()
            return blockedMenuKeywords.contains { id.contains($0) }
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

    /// How many pages are shown side by side (mirrors Dart [PdfPageMode]).
    private enum PageMode: String {
        case single
        case double
        case auto
    }

    /// The width from which `PageMode.auto` shows two pages.
    private static let doublePageMinWidth: CGFloat = 600

    /// How short documents sit in free space (mirrors Dart [PageAlignment]).
    private enum PageAlignment {
        case center
        case top
    }

    private weak var controller: PDFViewController?

    private let pdfView: FPVPDFView
    private var document: FPVPDFDocument?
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
    private var useHorizontalPaging = false {
        didSet { pdfView.fillsWidth = useHorizontalPaging }
    }
    /// Creation-time paging inputs, kept so a runtime `enableSwipe` update can
    /// re-derive the display mode exactly like `loadDocument` does.
    private var pageFling = false
    private var swipeHorizontal = false
    private var pageMode: PageMode = .single
    private var rtl = false
    private var enableDoubleTap = true
    private var animatePageChanges = true
    /// Turns pages without sliding them; see `jumpsToPages`.
    private let pageSwipeRecognizer = UIPanGestureRecognizer()
    /// Whether the page could not be panned further when a swipe began.
    private var swipeStartedAtEdge = (left: false, right: false)
    /// The page a jump was aimed at. While its pair is shown it is the current
    /// page, which otherwise is the first of the pair.
    private var pinnedPage: Int?
    /// Last page reported through `onPageChanged`, to suppress repeats.
    private var lastReportedPage: Int?
    /// The `backgroundColor` the app asked for, if any.
    private var requestedBackground: UIColor?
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
    /// Set while `rerenderPreservingPosition()` swaps the document out and back,
    /// so the page churn that causes is not reported to Dart as a page change.
    private var isRerendering = false
    /// Last `enableSwipe` pushed through `updateSettings`, re-applied after a
    /// re-render. `nil` until Dart updates it.
    private var swipeEnabledOverride: Bool?
    /// The swipe state currently in force: the update wins over creation.
    private var isSwipeEnabled: Bool { swipeEnabledOverride ?? swipeEnabledAtCreation }

    private var enableTextSelection = true
    private var enableCopy = true
    private let disabledDragInteractions = NSHashTable<UIDragInteraction>.weakObjects()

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
        pdfView.onSelectionAction = { [weak self] index, title in
            self?.reportSelectionAction(at: index, title: title)
        }
        pdfView.hasUserSelection = { [weak self] in self?.userSelection?.string?.isEmpty == false }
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

    private func loadDocument(arguments args: [String: Any]?) {
        autoSpacing = args?.bool("autoSpacing") ?? false
        fitPolicy = Self.fitPolicy(fromArguments: args)
        pageAlignment = Self.pageAlignment(fromArguments: args)
        pageFling = args?.bool("pageFling") ?? false
        pageMode = (args?["pageMode"] as? String).flatMap(PageMode.init) ?? .single
        rtl = args?.bool("rtl") ?? false
        enableDoubleTap = args?.number("enableDoubleTap")?.boolValue ?? true
        animatePageChanges = args?.number("animatePageChanges")?.boolValue ?? true
        swipeEnabledAtCreation = args?.bool("enableSwipe") ?? false
        preventLinkNavigation = args?.bool("preventLinkNavigation") ?? false
        // Default to true when the key is absent, matching Dart.
        enableTextSelection = args?.number("enableTextSelection")?.boolValue ?? true
        enableCopy = args?.number("enableCopy")?.boolValue ?? true
        applyTextInteractionSettings()
        pdfView.selectionActions = args?["selectionActions"] as? [String] ?? []
        setColorMode(Self.colorMode(fromSettings: args) ?? .light)
        showAnnotations(args?["annotations"])

        defaultPageIndex = args?.integer("defaultPage") ?? 0

        let opened = FPVDocumentSource.from(arguments: args) { [weak controller] asset in
            controller?.bundlePath(forAsset: asset)
        }.flatMap { $0.open() }
        let document: FPVPDFDocument
        switch opened {
        case let .success(openedDocument):
            document = openedDocument
        case let .failure(failure):
            reportError("cannot create document: \(failure.message)")
            return
        }
        self.document = document

        // Pages are instantiated lazily on first access, so the delegate that
        // supplies `FPVThemedPage` has to be in place before anything — including
        // `pdfView.document` below — touches a page.
        document.delegate = documentThemeBridge
        document.allowCopyingOverride = enableCopy && enableTextSelection

        pdfView.autoresizesSubviews = true
        pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // #204: Prefer explicit backgroundColor from Flutter; otherwise white
        // (grey 0.95 made continuous pages look non-continuous vs Android).
        requestedBackground = args?.color("backgroundColor")
        applyBackground()

        swipeHorizontal = args?.bool("swipeHorizontal") ?? false
        pdfView.displayDirection = swipeHorizontal ? .horizontal : .vertical

        showScrollIndicators = args?.bool("showScrollIndicators") ?? false

        // Manage scale ourselves so fitPolicy and autoSpacing stay independent
        // (#150). PDFKit's autoScales always does "fit both" and used to be
        // incorrectly tied to autoSpacing.
        pdfView.autoScales = false

        if let spacingNumber = args?.number("spacing") {
            let value = CGFloat(spacingNumber.doubleValue)
            spacing = value.isFinite && value >= 0 ? value : 0
        } else {
            spacing = nil
        }

        let paging = derivedPagingConfiguration()
        useHorizontalPaging = paging.usePageViewController
        pdfView.displaysRTL = rtl
        pdfView.usePageViewController(useHorizontalPaging, withViewOptions: pageViewControllerOptions())
        pdfView.displayMode = paging.displayMode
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

        pageSwipeRecognizer.addTarget(self, action: #selector(onPageSwipe(_:)))
        pageSwipeRecognizer.maximumNumberOfTouches = 1
        pageSwipeRecognizer.cancelsTouchesInView = false
        pageSwipeRecognizer.delegate = self
        pageSwipeRecognizer.isEnabled = jumpsToPages
        pdfView.addGestureRecognizer(pageSwipeRecognizer)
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
        // The number of pages, which decides whether there are pairs, is only
        // known once the document is unlocked.
        applyPagingConfiguration()

        scheduleTextInteractionSettings()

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

        // Clear first: PDFKit can short-circuit assigning the same document instance.
        pageCount = nil
        pdfView.document = nil
        pdfView.document = document
        resetFitState()
        defaultPageSet = false
        if hasFinishedSetup {
            scheduleTextInteractionSettings()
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
                guard let self else { return }
                if pdfView.displayMode == .twoUpContinuous, !isRerendering {
                    handleReaderMoved()
                }
                handleOnDraw()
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

        var shouldUpdateCachedState = false
        catchingNSException {
            shouldUpdateCachedState = applyLayoutUpdates()
        } onException: { error in
            NSLog("Warning: Layout update failed: %@", error.pdfExceptionReason)
        }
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

    /// Whether pages are shown in pairs, as far as the view is wide enough.
    private var wantsTwoPages: Bool {
        guard let document, document.pageCount > 1 else { return false }
        switch pageMode {
        case .single: return false
        case .double: return true
        case .auto: return bounds.width >= Self.doublePageMinWidth
        }
    }

    private var showsTwoPages: Bool {
        pdfView.displayMode == .twoUp || pdfView.displayMode == .twoUpContinuous
    }

    /// The size, at scale 1, of the row of pages `page` is in, with the margins
    /// PDFKit adds.
    private func pairSize(of page: PDFPage) -> CGSize? {
        guard let document = pdfView.document, pdfView.scaleFactor > 0 else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound, let left = document.page(at: index - index % 2) else { return nil }
        // A last page on its own is measured as if it had a partner of its own
        // size, so it does not become larger than the pages of a pair.
        let right = document.page(at: index - index % 2 + 1) ?? left
        let sizes = [left, right].map { $0.shownSize(for: pdfView.displayBox) }
        let height = max(sizes[0].height, sizes[1].height)
        if pdfView.displayMode == .twoUpContinuous {
            // All rows are as wide as the widest pages of the document need.
            return CGSize(width: pdfView.rowSize(for: left).width / pdfView.scaleFactor, height: height)
        }
        let margins = pdfView.pageBreakMargins
        // Without the page view controller, the outer margins are twice as wide.
        let sides: CGFloat = useHorizontalPaging ? 2 : 3
        return CGSize(
            width: sizes[0].width + sizes[1].width + sides * (margins.left + margins.right),
            height: height + 2 * (margins.top + margins.bottom)
        )
    }

    /// Scale that fits the current (or default) page, or its pair, per
    /// `fitPolicy`.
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

        let pair = showsTwoPages ? pairSize(of: page) : nil
        if let pair {
            pageWidth = pair.width
            pageHeight = pair.height
        }

        let scaleWidth = viewSize.width / pageWidth
        let scaleHeight = viewSize.height / pageHeight
        let scale: CGFloat
        switch fitPolicy {
        case .height:
            scale = scaleHeight
        case .both where pair != nil:
            scale = min(scaleWidth, scaleHeight)
        case .both:
            // scaleFactorForSizeToFit is fit-width in continuous modes (PDFView.h),
            // but best-fit (including margins/insets) in non-continuous modes.
            let isContinuous = pdfView.displayMode == .singlePageContinuous
                || pdfView.displayMode == .twoUpContinuous
            let pdfKitFit = pdfView.scaleFactorForSizeToFit
            scale = (!isContinuous && pdfKitFit.isFinite && pdfKitFit > 0)
                ? pdfKitFit
                : min(scaleWidth, scaleHeight)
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
            pinnedPage = defaultPageIndex
            pdfView.go(to: defaultPage)
            defaultPageSet = true
        }
        // `PageMode.auto` depends on the width.
        applyPagingConfiguration()

        let fitScale = fitScaleForCurrentPolicy()
        // Fit scale can be 0/NaN before the document lays out.
        guard fitScale.isFinite, fitScale > 0 else { return false }
        let minScale = fitScale * minScaleFactor
        let maxScale = fitScale * maxScaleFactor
        guard minScale.isFinite, maxScale.isFinite else { return false }
        // Read before the limits change: PDFKit moves scaleFactor into them, so a
        // fitted page in a grown view would look like one the user zoomed.
        let currentScale = pdfView.scaleFactor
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
            abs(currentScale - lastFitScale) <= max(0.02, lastFitScale * 0.02)

        var targetScale = fitScale
        var shouldSetScale = false
        if !hasAppliedInitialFit {
            shouldSetScale = true
        } else if sizeChanged {
            shouldSetScale = true
            if !nearPreviousFit, lastFitScale > 0 {
                let relative = currentScale / lastFitScale
                if relative.isFinite, relative > 0 {
                    targetScale = fitScale * relative
                }
            }
        }

        let isInitialFit = !hasAppliedInitialFit
        if shouldSetScale {
            let clampedScale = min(max(targetScale, pdfView.minScaleFactor), pdfView.maxScaleFactor)
            if clampedScale.isFinite, clampedScale > 0 {
                pdfView.scaleFactor = clampedScale
            }
            lastFitScale = fitScale
            lastLayoutSize = boundsSize
            hasAppliedInitialFit = true
            revealContentIfNeeded()
        } else {
            lastLayoutSize = boundsSize
            lastFitScale = fitScale
            revealContentIfNeeded()
        }

        if !hasSentInitialPage, defaultPageSet, currentPageIndex != nil {
            hasSentInitialPage = true
            DispatchQueue.main.async { [weak self] in
                self?.reportCurrentPage()
            }
        }

        if pageAlignment == .top {
            pinContentToTop(animated: false, forceScrollToTop: isInitialFit)
        }
        return true
    }

    private static func pageAlignment(fromArguments args: [String: Any]?) -> PageAlignment {
        guard let raw = args?["pageAlignment"] as? String else { return .center }
        return raw == "PageAlignment.top" ? .top : .center
    }

    private static func topEdgeRect(for page: PDFPage, box: PDFDisplayBox) -> CGRect {
        let bounds = page.bounds(for: box)
        let rotation = ((page.rotation % 360) + 360) % 360
        let maxX = max(bounds.minX, bounds.maxX - 1)
        let maxY = max(bounds.minY, bounds.maxY - 1)
        switch rotation {
        case 90:
            return CGRect(x: bounds.minX, y: bounds.minY, width: 1, height: 1)
        case 180:
            return CGRect(x: maxX, y: bounds.minY, width: 1, height: 1)
        case 270:
            return CGRect(x: maxX, y: maxY, width: 1, height: 1)
        default:
            return CGRect(x: bounds.minX, y: maxY, width: 1, height: 1)
        }
    }

    private func pinContentToTop(animated: Bool, forceScrollToTop: Bool) {
        guard let page = pdfView.currentPage ?? defaultPage else { return }

        if forceScrollToTop {
            pdfView.go(to: Self.topEdgeRect(for: page, box: pdfView.displayBox), on: page)
        }

        guard let scrollView else { return }

        let baseBottom = max(0, scrollView.contentInset.bottom - topAlignmentBottomInset)
        let contentHeight = scrollView.contentSize.height
        let viewHeight = scrollView.bounds.height
        var inset = scrollView.contentInset
        if contentHeight > 0, contentHeight < viewHeight - 0.5 {
            let extra = viewHeight - contentHeight
            inset.top = 0
            inset.bottom = baseBottom + extra
            topAlignmentBottomInset = extra
            if inset != scrollView.contentInset {
                scrollView.contentInset = inset
            }
            let topY = -scrollView.adjustedContentInset.top
            scrollView.setContentOffset(
                CGPoint(x: scrollView.contentOffset.x, y: topY),
                animated: animated
            )
        } else {
            if topAlignmentBottomInset != 0 {
                inset.bottom = baseBottom
                topAlignmentBottomInset = 0
                if inset != scrollView.contentInset {
                    scrollView.contentInset = inset
                }
            }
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

    func getOutline(result: FlutterResult) {
        guard let document = pdfView.document, !document.isLocked else {
            result(FlutterError(code: "INVALID_STATE", message: "No document is open", details: nil))
            return
        }
        var remaining = 100_000
        result(document.outlineRoot.map { outlineEntries(below: $0, in: document, depth: 0, remaining: &remaining) } ?? [])
    }

    /// What `PdfOutlineEntry.fromMap` reads. `remaining` and the depth keep a
    /// broken outline from growing without end.
    private func outlineEntries(
        below parent: PDFOutline, in document: PDFDocument, depth: Int, remaining: inout Int
    ) -> [[String: Any]] {
        var entries: [[String: Any]] = []
        guard depth < 32 else { return entries }
        for index in 0..<parent.numberOfChildren {
            guard remaining > 0, let item = parent.child(at: index) else { break }
            remaining -= 1
            var entry: [String: Any] = ["title": item.label ?? ""]
            if let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination,
               let page = destination.page, document.index(for: page) != NSNotFound {
                entry["pageIndex"] = document.index(for: page)
                entry["target"] = displayedTarget(of: destination, on: page)
            } else if let url = (item.action as? PDFActionURL)?.url {
                entry["uri"] = url.absoluteString
            }
            entry["children"] = outlineEntries(
                below: item, in: document, depth: depth + 1, remaining: &remaining
            )
            entries.append(entry)
        }
        return entries
    }

    /// The place `destination` names on its page as shown, or nil for the whole page.
    private func displayedTarget(of destination: PDFDestination, on page: PDFPage) -> [Double]? {
        let box = pdfView.displayBox
        let bounds = page.bounds(for: box)
        let hasX = destination.point.x != kPDFDestinationUnspecifiedValue
        let hasY = destination.point.y != kPDFDestinationUnspecifiedValue
        guard hasX || hasY else { return nil }
        let point = Self.displayedPoint(
            CGPoint(
                x: hasX ? destination.point.x : bounds.minX,
                y: hasY ? destination.point.y : bounds.maxY
            ),
            of: page, box: box
        )
        return [point.x, point.y]
    }

    func getCurrentPageSize(_: FlutterMethodCall, result: FlutterResult) {
        guard let currentPage = currentPageIndex.flatMap({ pdfView.document?.page(at: $0) }) else {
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

    /// The scale of a page fitted per fitPolicy at the current size. A resize
    /// or rotation changes it and keeps the reader's zoom relative to it.
    func getFitScale(_: FlutterMethodCall, result: FlutterResult) {
        let fitScale = resolvedFitScale()
        result(NSNumber(value: Float(fitScale.isFinite && fitScale > 0 ? fitScale : pdfView.scaleFactor)))
    }

    func setPosition(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let scrollView else {
            result(FlutterError(code: "INVALID_STATE", message: "PDFView not ready", details: nil))
            return
        }

        let arguments = call.arguments as? [String: Any]
        let targetX = -(arguments?.double("xPos") ?? 0)
        let targetY = -(arguments?.double("yPos") ?? 0)
        guard targetX.isFinite, targetY.isFinite else {
            result(FlutterError(code: "INVALID_ARGS", message: "position must be finite", details: nil))
            return
        }

        var targetOffset = CGPoint(x: CGFloat(targetX), y: CGFloat(targetY))
        targetOffset.x -= scrollView.adjustedContentInset.left
        targetOffset.y -= scrollView.adjustedContentInset.top

        let minOffsetX = -scrollView.adjustedContentInset.left
        let maxOffsetX = max(
            minOffsetX,
            scrollView.contentSize.width - scrollView.bounds.size.width
                + scrollView.adjustedContentInset.right
        )
        let minOffsetY = -scrollView.adjustedContentInset.top
        let maxOffsetY = max(
            minOffsetY,
            scrollView.contentSize.height - scrollView.bounds.size.height
                + scrollView.adjustedContentInset.bottom
        )

        targetOffset.x = min(max(targetOffset.x, minOffsetX), maxOffsetX)
        targetOffset.y = min(max(targetOffset.y, minOffsetY), maxOffsetY)

        scrollView.setContentOffset(targetOffset, animated: false)
        result(NSNumber(value: true))
    }

    func setScale(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let scale = (call.arguments as? [String: Any])?.number("scale")?.doubleValue,
              scale.isFinite, scale > 0.0
        else {
            result(FlutterError(code: "INVALID_ARGS", message: "scale must be > 0", details: nil))
            return
        }
        pdfView.scaleFactor = CGFloat(scale)
        result(NSNumber(value: true))
    }

    func getCurrentPage(_: FlutterMethodCall, result: FlutterResult) {
        result(currentPageIndex.map(NSNumber.init(value:)))
    }

    /// The page the reader is on. Of two pages, PDFKit reports whichever it
    /// considers current; here it is the one a jump was aimed at, or the first.
    private var currentPageIndex: Int? {
        guard let document = pdfView.document, let currentPage = pdfView.currentPage else { return nil }
        let index = document.index(for: currentPage)
        guard index != NSNotFound else { return nil }
        guard showsTwoPages else { return index }
        let first = pdfView.displayMode == .twoUpContinuous
            ? mostVisiblePair(of: document) ?? index - index % 2
            : index - index % 2
        if let pinnedPage, pinnedPage - pinnedPage % 2 == first { return pinnedPage }
        return first
    }

    /// The first page of the pair that takes up most of the view, or of the one
    /// a jump was aimed at while all of it is visible. PDFKit goes by the middle
    /// of the view, which in a short document is not the pair it was opened at.
    private func mostVisiblePair(of document: PDFDocument) -> Int? {
        var best: (first: Int, height: CGFloat)?
        for page in pdfView.visiblePages {
            let index = document.index(for: page)
            guard index != NSNotFound else { continue }
            let first = index - index % 2
            let frame = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
            let visible = frame.intersection(pdfView.bounds).height
            if let pinnedPage, pinnedPage - pinnedPage % 2 == first, visible > frame.height - 1 {
                return first
            }
            // The earlier pair wins unless the later one is clearly taller.
            if visible > (best?.height ?? 0) + 1 || (best.map { first < $0.first && visible > $0.height - 1 } ?? false) {
                best = (first, visible)
            }
        }
        return best?.first
    }

    /// Reports the current page to Dart if it changed.
    private func reportCurrentPage() {
        guard let document = pdfView.document, let page = currentPageIndex, page != lastReportedPage else {
            return
        }
        lastReportedPage = page
        controller?.invokeChannelMethod(
            "onPageChanged",
            arguments: [
                "page": NSNumber(value: page),
                "total": NSNumber(value: document.pageCount),
            ]
        )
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
        scheduleTextInteractionSettings()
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

        pinnedPage = Int(requestedPage)
        pdfView.go(to: page)
        pdfView.layoutIfNeeded()
        if pageAlignment == .top {
            pinContentToTop(animated: false, forceScrollToTop: true)
        }
        // PDFKit is silent when the page was on screen already, as the second
        // page of a pair.
        if showsTwoPages {
            reportCurrentPage()
        }
        result(NSNumber(value: true))
    }

    private func pageViewControllerOptions() -> [AnyHashable: Any]? {
        guard useHorizontalPaging, autoSpacing else { return nil }
        return [UIPageViewController.OptionsKey.interPageSpacing: spacing ?? 8]
    }

    private func applyPageBreakMargins() {
        pdfView.displaysPageBreaks = autoSpacing
        guard autoSpacing else {
            pdfView.pageBreakMargins = .zero
            return
        }
        // The gap between the two pages of a pair.
        let side = showsTwoPages ? (spacing ?? 8) / 2 : 0
        if jumpsToPages {
            // Nothing is ever shown beside the page, or the pair.
            pdfView.pageBreakMargins = UIEdgeInsets(top: 0, left: side, bottom: 0, right: side)
        } else if swipeHorizontal {
            let half = (spacing ?? 8) / 2
            pdfView.pageBreakMargins = UIEdgeInsets(top: 0, left: half, bottom: 0, right: half)
        } else if pageAlignment == .top {
            let gap = spacing ?? 8
            pdfView.pageBreakMargins = UIEdgeInsets(top: 0, left: side, bottom: gap, right: side)
        } else {
            let half = (spacing ?? 8) / 2
            pdfView.pageBreakMargins = UIEdgeInsets(top: half, left: side, bottom: half, right: side)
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
            applyBackground()
        }

        if settings.keys.contains("backgroundColor"), let color = settings.color("backgroundColor") {
            // Only pages go through the color matrix on iOS, so the gutter is set
            // to exactly what Dart asked for. A present-but-null value keeps the
            // current color (documented: clearing back to null is not supported).
            requestedBackground = color
            applyBackground()
        }

        if let annotations = settings["annotations"] as? [Any] {
            showAnnotations(annotations)
        }

        if let value = settings.number("preventLinkNavigation")?.boolValue {
            preventLinkNavigation = value
        }

        var pagingChanged = false
        if let value = settings.number("enableSwipe")?.boolValue {
            swipeEnabledOverride = value
            applySwipeEnabled()
            pagingChanged = true
        }
        if let value = settings.number("pageFling")?.boolValue {
            pageFling = value
            pagingChanged = true
        }
        if let value = (settings["pageMode"] as? String).flatMap(PageMode.init) {
            pageMode = value
            pagingChanged = true
        }
        if let value = settings.number("rtl")?.boolValue {
            rtl = value
            pagingChanged = true
        }
        if let value = settings.number("animatePageChanges")?.boolValue {
            animatePageChanges = value
            pagingChanged = true
        }
        if pagingChanged {
            applyPagingConfiguration()
        }
        if let value = settings.number("enableDoubleTap")?.boolValue {
            enableDoubleTap = value
        }

        if settings.keys.contains("minZoom") || settings.keys.contains("maxZoom") {
            var minZoom = minScaleFactor
            var maxZoom = maxScaleFactor
            if let requested = settings.number("minZoom")?.doubleValue, requested.isFinite, requested > 0 {
                minZoom = CGFloat(requested)
            }
            if let requested = settings.number("maxZoom")?.doubleValue, requested.isFinite, requested > 0 {
                maxZoom = CGFloat(requested)
            }
            if minZoom.isFinite, maxZoom.isFinite, minZoom > 0, maxZoom >= minZoom {
                applyZoomLimits(minZoom: minZoom, maxZoom: maxZoom)
            }
        }

        if settings.keys.contains("pageAlignment") {
            pageAlignment = Self.pageAlignment(fromArguments: settings)
            applyPageBreakMargins()
            if pageAlignment == .top {
                pinContentToTop(animated: false, forceScrollToTop: true)
            } else if let scrollView {
                var inset = scrollView.contentInset
                inset.bottom = max(0, inset.bottom - topAlignmentBottomInset)
                topAlignmentBottomInset = 0
                scrollView.contentInset = inset
            }
            setNeedsLayout()
        }

        if let titles = settings["selectionActions"] as? [String] {
            pdfView.selectionActions = titles
        }

        var textInteractionChanged = false
        if let value = settings.number("enableTextSelection")?.boolValue {
            enableTextSelection = value
            textInteractionChanged = true
        }
        if let value = settings.number("enableCopy")?.boolValue {
            enableCopy = value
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

    private func scheduleTextInteractionSettings() {
        applyTextInteractionSettings()
        DispatchQueue.main.async { [weak self] in
            self?.applyTextInteractionSettings()
        }
    }

    private func applyTextInteractionSettings() {
        let allowCopy = enableCopy && enableTextSelection
        pdfView.enableCopy = allowCopy
        document?.allowCopyingOverride = allowCopy
        if allowCopy {
            // Restore only drag interactions we disabled; PDFKit leaves some off on iPhone.
            for drag in disabledDragInteractions.allObjects {
                drag.isEnabled = true
            }
            disabledDragInteractions.removeAllObjects()
        }
        walkViewHierarchy(pdfView) { view in
            if !allowCopy {
                for interaction in view.interactions {
                    if let drag = interaction as? UIDragInteraction, drag.isEnabled {
                        drag.isEnabled = false
                        disabledDragInteractions.add(drag)
                    }
                }
            }
            for recognizer in view.gestureRecognizers ?? []
                where recognizer is UILongPressGestureRecognizer
            {
                recognizer.isEnabled = enableTextSelection
            }
        }
        if !enableTextSelection {
            clearActiveSelection(notify: true)
        }
    }

    private func walkViewHierarchy(_ root: UIView, apply: (UIView) -> Void) {
        apply(root)
        for subview in root.subviews {
            walkViewHierarchy(subview, apply: apply)
        }
    }

    @objc private func handleSelectionChanged(_: Notification) {
        if isRerendering { return }
        if pdfView.currentSelection != nil {
            pdfView.addActionsToMenuController()
        }
        if let current = pdfView.currentSelection,
           let owned = searchOwnedSelection,
           isSameSelection(current, owned)
        {
            return
        }
        guard enableTextSelection else {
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
        if let page = selection.pages.first, let document = pdfView.document {
            pinnedPage = document.index(for: page)
        }
        pdfView.go(to: selection)
        if showsTwoPages {
            reportCurrentPage()
        }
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
        result(userSelection?.string)
    }

    /// What the user selected, as opposed to a search match.
    private var userSelection: PDFSelection? {
        guard enableTextSelection, let current = pdfView.currentSelection else { return nil }
        if let owned = searchOwnedSelection, isSameSelection(current, owned) { return nil }
        return current
    }

    func getSelectedTextAreas(result: FlutterResult) {
        result(userSelection.map(textAreas(of:)) ?? [])
    }

    private func reportSelectionAction(at index: Int, title: String) {
        guard let selection = userSelection, let text = selection.string else { return }
        controller?.invokeChannelMethod(
            "onSelectionAction",
            arguments: ["index": index, "title": title, "text": text, "areas": textAreas(of: selection)]
        )
        clearActiveSelection(notify: true)
    }

    private func textAreas(of selection: PDFSelection) -> [[String: Any]] {
        guard let document = pdfView.document else { return [] }
        let box = pdfView.displayBox
        let lines = selection.selectionsByLine()
        return selection.pages.map { page in
            let toDisplay = page.displayTransform(for: box).inverted()
            let rects = lines.filter { $0.pages.contains(page) }
                .map { $0.bounds(for: page).applying(toDisplay) }
                .filter { !$0.isEmpty }
            return [
                "page": document.index(for: page),
                "rects": rects.map { [$0.minX, $0.minY, $0.maxX, $0.maxY].map(Double.init) },
            ]
        }
    }

    func clearSelection(_: FlutterMethodCall, result: FlutterResult) {
        clearActiveSelection(notify: true)
        result(nil)
    }

    func setZoomLimits(_ call: FlutterMethodCall, result: FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        let minZoom = CGFloat(arguments?.double("minZoom") ?? 0)
        let maxZoom = CGFloat(arguments?.double("maxZoom") ?? 0)
        guard minZoom.isFinite, maxZoom.isFinite, minZoom > 0, maxZoom > 0, maxZoom >= minZoom else {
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
        minScaleFactor = minZoom
        maxScaleFactor = maxZoom
        let fitScale = resolvedFitScale()
        if fitScale.isFinite, fitScale > 0 {
            let minScale = fitScale * minZoom
            let maxScale = max(fitScale * maxZoom, minScale)
            if minScale.isFinite, maxScale.isFinite {
                pdfView.minScaleFactor = minScale
                pdfView.maxScaleFactor = maxScale
                let clamped = min(max(pdfView.scaleFactor, minScale), maxScale)
                if clamped.isFinite, clamped > 0, abs(clamped - pdfView.scaleFactor) > 0.001 {
                    pdfView.scaleFactor = clamped
                }
            }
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
    /// behaves like Android (#204). With swiping off, a single page (or pair) is
    /// shown and the neighbouring pages stay out of reach.
    ///
    /// Only the page view controller can page horizontally through pairs or from
    /// right to left: PDFKit scrolls `.twoUpContinuous` vertically whatever the
    /// direction, and ignores `displaysRTL` in `.singlePageContinuous`. So both
    /// use it without `pageFling`, too.
    private func derivedPagingConfiguration() -> (usePageViewController: Bool, displayMode: PDFDisplayMode) {
        let enableSwipe = isSwipeEnabled && !jumpsToPages
        let twoPages = wantsTwoPages
        let paging = swipeHorizontal && enableSwipe && (pageFling || twoPages || rtl)
        if enableSwipe, !paging {
            return (false, twoPages ? .twoUpContinuous : .singlePageContinuous)
        }
        return (paging, twoPages ? .twoUp : .singlePage)
    }

    /// Re-applies [derivedPagingConfiguration] after a setting it depends on, or
    /// the width of the view, changed, keeping the reader's page and zoom.
    ///
    /// PDFKit rebuilds its view hierarchy for either change — and
    /// `usePageViewController` replaces the scroll view outright — so the
    /// position is captured first and the scroll view re-adopted afterwards.
    private func applyPagingConfiguration() {
        // Before the document opens, `loadDocument` derives this from the same
        // state, so there is nothing to re-apply yet.
        guard pdfView.document != nil else { return }

        if pageSwipeRecognizer.isEnabled != jumpsToPages {
            pageSwipeRecognizer.isEnabled = jumpsToPages
            applyPageBreakMargins()
        }
        let paging = derivedPagingConfiguration()
        if !useHorizontalPaging, !showsTwoPages {
            // Nothing on screen depends on the direction.
            pdfView.displaysRTL = rtl
        }
        let mirrors = pdfView.displaysRTL != rtl
        guard paging.usePageViewController != useHorizontalPaging
            || paging.displayMode != pdfView.displayMode
            || mirrors
        else {
            return
        }

        let savedScale = pdfView.scaleFactor
        let savedFit = lastFitScale
        let savedDestination = pdfView.currentDestination
        let savedIndex = currentPageIndex
        let savedPage = savedIndex.flatMap { pdfView.document?.page(at: $0) }
        let wasShowingTwoPages = showsTwoPages

        // The page churn a rebuild causes is not a page change for Dart.
        isRerendering = true
        catchingNSException {
            if useHorizontalPaging {
                // The page view controller keeps the direction it started with,
                // and the number of pages until the next one is turned.
                pdfView.usePageViewController(false)
                useHorizontalPaging = false
            }
            if mirrors {
                pdfView.displaysRTL = rtl
            }
            pdfView.displayMode = paging.displayMode
            if paging.usePageViewController != useHorizontalPaging {
                useHorizontalPaging = paging.usePageViewController
                pdfView.usePageViewController(
                    useHorizontalPaging,
                    withViewOptions: pageViewControllerOptions()
                )
            }
            rebindScrollView()

            guard showsTwoPages || wasShowingTwoPages else {
                // Mirrored, the destination is not where it was.
                restoreViewport(
                    scale: savedScale,
                    destination: mirrors ? nil : savedDestination,
                    page: savedPage
                )
                return
            }
            // One page and a pair fit at different scales, and a pair has other
            // margins in each layout, so the zoom is kept relative to the fit.
            // The reader stays on their page, also when it becomes the second of
            // a pair.
            applyPageBreakMargins()
            pinnedPage = savedIndex
            if let savedPage {
                pdfView.go(to: savedPage)
            }
            // `rowSize(for:)` has the old value until then.
            pdfView.layoutDocumentView()
            let fit = resolvedFitScale()
            if savedFit > 0, fit.isFinite, fit > 0 {
                let keepsRows = showsTwoPages == wasShowingTwoPages && !mirrors
                restoreViewport(
                    scale: savedScale / savedFit * fit,
                    destination: keepsRows ? savedDestination : nil,
                    page: savedPage
                )
                lastFitScale = fit
            } else {
                applyZoomLimits(minZoom: minScaleFactor, maxZoom: maxScaleFactor)
            }
        } onException: { error in
            NSLog(
                "Warning: Failed to apply swipe display mode: %@",
                error.pdfExceptionReason
            )
        }
        isRerendering = false
        if hasSentInitialPage {
            reportCurrentPage()
        }

        applySwipeEnabled()
        scheduleTextInteractionSettings()
        if pageAlignment == .top {
            pinContentToTop(animated: false, forceScrollToTop: false)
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
            case "sepia":
                return .sepia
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
        // Dart normally resolves `system` from the app's Theme; this is only the
        // fallback for a caller that passes it through verbatim.
        let resolved = mode == .system
            ? (traitCollection.userInterfaceStyle == .dark ? FPVColorMode.dark : .light)
            : mode
        guard resolved != documentThemeBridge.colorMode else { return false }
        documentThemeBridge.colorMode = resolved
        return true
    }

    /// Shows the `annotations` setting sent by Dart instead of the marks before.
    private func showAnnotations(_ annotations: Any?) {
        let before = documentThemeBridge.marks
        let marks = FPVPageMark.marks(from: annotations)
        documentThemeBridge.marks = marks
        if before != marks { redrawPages() }
    }

    /// Draws the pages again where they are. PDFKit keeps their pictures in layers,
    /// and `annotationsChanged(on:)` does not refresh those.
    private func redrawPages() {
        // Only layers with drawing code of their own. The others would lose the
        // picture they were given.
        let drawing = [#selector(CALayer.display), #selector(CALayer.draw(in:))]
        func redraw(_ layer: CALayer) {
            if drawing.contains(where: { layer.method(for: $0) != CALayer.instanceMethod(for: $0) }) {
                layer.setNeedsDisplay()
            }
            layer.sublayers?.forEach(redraw)
        }
        redraw(pdfView.layer)
    }

    /// Colors the gutter: as the app asked, or else like the paper in sepia and
    /// white in the other modes.
    private func applyBackground() {
        let paper = documentThemeBridge.colorMode == .sepia ? FPVColorMatrix.sepiaPaper : .white
        let color = requestedBackground ?? paper
        pdfView.backgroundColor = color
        backgroundColor = color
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
        let selectionToRestore: PDFSelection?
        if let current = pdfView.currentSelection,
           let owned = searchOwnedSelection,
           isSameSelection(current, owned)
        {
            selectionToRestore = owned
        } else {
            selectionToRestore = nil
        }

        isRerendering = true
        catchingNSException {
            pdfView.document = nil
            pdfView.document = document
            rebindScrollView()

            restoreViewport(scale: savedScale, destination: savedDestination, page: savedPage)
            if let savedOffset, let scrollView {
                scrollView.setContentOffset(savedOffset, animated: false)
            }
            if !searchSelections.isEmpty {
                pdfView.highlightedSelections = searchSelections
            }
            if let selectionToRestore {
                pdfView.setCurrentSelection(selectionToRestore, animate: false)
            }
            applySwipeEnabled()
        } onException: { error in
            NSLog("Warning: Failed to re-render after settings update: %@", error.pdfExceptionReason)
        }
        isRerendering = false
        scheduleTextInteractionSettings()
        if pageAlignment == .top {
            pinContentToTop(animated: false, forceScrollToTop: false)
        }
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

        guard !(fileName as NSString).deletingLastPathComponent.isEmpty else {
            result(
                FlutterError(
                    code: "FAIL",
                    message: "fileName must include a directory path",
                    details: nil
                )
            )
            return
        }
        let outputURL = URL(fileURLWithPath: fileName)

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
        format.scale = window?.screen.scale ?? UIScreen.main.scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        // 1) Preferred: rasterize the PDFKit layer (includes zoom/scroll). It
        //    draws pages without `FPVThemedPage`, so only in light mode and
        //    without marks.
        if documentThemeBridge.colorMode == .light, documentThemeBridge.marks.isEmpty {
            let layerImage = renderer.image { ctx in
                let cg = ctx.cgContext
                captureBackgroundColor.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                pdfView.layer.render(in: cg)
            }
            if !isMostlyBlank(layerImage) {
                return layerImage
            }
        }

        // 2) Otherwise: draw the current page into the viewport via PDFKit.
        //    This always has real page content even when the platform-view layer
        //    is not snapshot-friendly.
        return renderer.image { ctx in
            let cg = ctx.cgContext
            captureBackgroundColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // Draw each visible page where PDFKit currently shows it, so zoom
            // and scroll offset match what the user sees.
            let box = pdfView.displayBox
            let highlights = pdfView.highlightedSelections ?? []
            let selection = pdfView.currentSelection
            let selectionColor = pdfView.tintColor.withAlphaComponent(0.35)
            var drewVisiblePage = false
            for page in pdfView.visiblePages {
                let viewRect = frameOnScreen(of: page)
                guard viewRect.width > 0, viewRect.height > 0,
                      viewRect.intersects(CGRect(origin: .zero, size: size))
                else { continue }
                if Self.draw(
                    page, box: box, into: viewRect, of: cg, highlights: highlights,
                    selection: selection, selectionColor: selectionColor
                ) {
                    drewVisiblePage = true
                }
            }
            if drewVisiblePage { return }

            // Last resort (no layout yet): fit the current page into the viewport,
            // preserving aspect and centering it.
            guard let page = pdfView.currentPage else { return }
            let pageSize = page.shownSize(for: box)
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
            _ = Self.draw(
                page, box: box, into: target, of: cg, highlights: highlights,
                selection: selection, selectionColor: selectionColor
            )
        }
    }

    /// Where `point`, given in the coordinates of the PDF, is on the page as it is
    /// shown: from its top left corner, with the crop box and `/Rotate` applied.
    private static func displayedPoint(
        _ point: CGPoint, of page: PDFPage, box: PDFDisplayBox
    ) -> CGPoint {
        point.applying(page.displayTransform(for: box).inverted())
    }

    /// Draws `page` so its displayed (rotated) `box` exactly fills `rect`, given
    /// in UIKit (top-left origin) coordinates of `context`.
    ///
    /// `PDFPage.draw(with:to:)` draws the box — rotation included — onto
    /// `(0, 0, rotatedWidth, rotatedHeight)` in bottom-up PDF space; the flip and
    /// scale before it place that square onto `rect`.
    ///
    /// `highlights` are the search matches PDFKit shows over the pages, and
    /// `selection` the text selected, or the active match; `draw(with:to:)`
    /// leaves both out.
    private static func draw(
        _ page: PDFPage,
        box: PDFDisplayBox,
        into rect: CGRect,
        of context: CGContext,
        highlights: [PDFSelection] = [],
        selection: PDFSelection? = nil,
        selectionColor: UIColor = .clear
    ) -> Bool {
        let pageSize = page.shownSize(for: box)
        guard pageSize.width > 0, pageSize.height > 0 else { return false }
        context.saveGState()
        // A themed page paints all of the clip.
        context.clip(to: rect)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(rect)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / pageSize.width, y: -rect.height / pageSize.height)
        // Applies the crop box and `/Rotate` itself.
        page.draw(with: box, to: context)
        // Selections are in the coordinates of the page, which this maps.
        page.transform(context, for: box)
        func fill(_ selection: PDFSelection, with color: UIColor) {
            context.setFillColor(color.cgColor)
            for line in selection.selectionsByLine() where line.pages.contains(page) {
                context.fill(line.bounds(for: page))
            }
        }
        // The active match is also among the highlights: drawn once, as the selection.
        for highlight in highlights where highlight !== selection && highlight.pages.contains(page) {
            fill(highlight, with: (highlight.color ?? .yellow).withAlphaComponent(0.5))
        }
        if let selection, selection.pages.contains(page) {
            fill(selection, with: selectionColor)
        }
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
        if !enableTextSelection || !enableCopy {
            applyTextInteractionSettings()
        }
        if useHorizontalPaging || fitsPageOnEveryJump {
            let fitScale = fitScaleForCurrentPolicy()
            if fitScale.isFinite, fitScale > 0 {
                let minScale = fitScale * minScaleFactor
                let maxScale = max(fitScale * maxScaleFactor, minScale)
                if minScale.isFinite, maxScale.isFinite {
                    let currentScale = pdfView.scaleFactor
                    pdfView.minScaleFactor = minScale
                    pdfView.maxScaleFactor = maxScale
                    // PDFKit may have fitted the page by itself, as it does since
                    // iOS 27 without the page view controller. Before, it keeps
                    // the scale of the page it comes from.
                    let nearFit = lastFitScale <= 0
                        || abs(currentScale - pdfView.scaleFactorForSizeToFit) < 0.001
                        || abs(currentScale - lastFitScale) <= max(0.02, lastFitScale * 0.02)
                    let target = nearFit
                        ? fitScale
                        : fitScale * (currentScale / lastFitScale)
                    if target.isFinite, target > 0 {
                        pdfView.scaleFactor = min(max(target, minScale), maxScale)
                    }
                    lastFitScale = fitScale
                }
            }
        }
        handleReaderMoved()
    }

    private func handleReaderMoved() {
        guard let page = currentPageIndex else {
            return
        }
        if page != pinnedPage {
            pinnedPage = nil
        }
        hasSentInitialPage = true
        reportCurrentPage()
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
        if !preventLinkNavigation,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https"
        {
            UIApplication.shared.open(url, options: [:]) { success in
                if !success {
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
        if let place = pagePlace(at: recognizer.location(in: pdfView)) {
            controller?.invokeChannelMethod("onPageTap", arguments: place)
        }
    }

    func viewToPage(_ call: FlutterMethodCall, result: FlutterResult) {
        result(Self.point(from: call).flatMap(pagePlace(at:)))
    }

    func pageToView(_ call: FlutterMethodCall, result: FlutterResult) {
        guard let document = pdfView.document, !document.isLocked, let place = Self.point(from: call),
              let index = (call.arguments as? [String: Any])?.number("page")?.intValue,
              (0..<document.pageCount).contains(index), let page = document.page(at: index)
        else {
            result(nil)
            return
        }
        let point = viewPoint(of: place, on: page)
        result(["x": point.x, "y": point.y])
    }

    private static func point(from call: FlutterMethodCall) -> CGPoint? {
        guard let arguments = call.arguments as? [String: Any],
              let x = arguments.number("x")?.doubleValue, let y = arguments.number("y")?.doubleValue,
              x.isFinite, y.isFinite
        else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// The page at `point` in `pdfView` and the place on it as shown, or nil beside
    /// the pages.
    private func pagePlace(at point: CGPoint) -> [String: Any]? {
        guard let document = pdfView.document, !document.isLocked,
              let (page, pagePoint) = pagePoint(at: point)
        else { return nil }
        let place = Self.displayedPoint(pagePoint, of: page, box: pdfView.displayBox)
        return ["page": document.index(for: page), "x": place.x, "y": place.y]
    }

    /// The page at `point` in `pdfView` and the place on it in the coordinates of
    /// the PDF, or nil beside the pages.
    private func pagePoint(at point: CGPoint) -> (page: PDFPage, point: CGPoint)? {
        guard useHorizontalPaging, showsTwoPages, let current = pdfView.currentPage else {
            return pdfView.page(for: point, nearest: false).map { ($0, pdfView.convert(point, to: $0)) }
        }
        return pair(with: current).first { frameOnScreen(of: $0).contains(point) }.map { page in
            let shifted = CGPoint(x: point.x, y: point.y + liftInPair(of: page))
            return (page, pdfView.convert(shifted, to: page))
        }
    }

    /// Where `place`, counted from the top left corner of `page` as it is shown, is
    /// in `pdfView`.
    private func viewPoint(of place: CGPoint, on page: PDFPage) -> CGPoint {
        let frame = frameBesideScreen(of: page) ?? frameOnScreen(of: page)
        return CGPoint(
            x: frame.minX + place.x * pdfView.scaleFactor,
            y: frame.minY + place.y * pdfView.scaleFactor
        )
    }

    private func frameOnScreen(of page: PDFPage) -> CGRect {
        pdfView.convert(page.bounds(for: pdfView.displayBox), from: page)
            .offsetBy(dx: 0, dy: -liftInPair(of: page))
    }

    /// How much higher `page` is drawn than PDFView believes: the page view
    /// controller puts the shorter page of a pair at the top, and PDFView looks for
    /// it at the bottom.
    private func liftInPair(of page: PDFPage) -> CGFloat {
        guard useHorizontalPaging, showsTwoPages else { return 0 }
        let height = page.shownSize(for: pdfView.displayBox).height
        let rowHeight = pair(with: page).map { $0.shownSize(for: pdfView.displayBox).height }.max() ?? height
        return (rowHeight - height) * pdfView.scaleFactor
    }

    /// Where `page` would be if the pages the reader turns to one by one were next to
    /// each other, or nil if it can be scrolled to. PDFKit has no place for a page it
    /// does not show.
    private func frameBesideScreen(of page: PDFPage) -> CGRect? {
        guard let document = pdfView.document, let current = pdfView.currentPage ?? defaultPage,
              pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp
        else { return nil }
        let index = document.index(for: page)
        let pagesPerTurn = showsTwoPages ? 2 : 1
        let turns = index / pagesPerTurn - document.index(for: current) / pagesPerTurn
        guard turns != 0 else { return nil }

        let view = pdfView.bounds
        let toScreen = CGAffineTransform(scaleX: pdfView.scaleFactor, y: pdfView.scaleFactor)
        let size = page.shownSize(for: pdfView.displayBox).applying(toScreen)
        let slot = CGSize(
            width: max(view.width, size.width * CGFloat(pagesPerTurn)),
            height: max(view.height, size.height)
        )
        let taken = (showsTwoPages ? pair(with: current) : [current])
            .map(frameOnScreen(of:)).reduce(view) { $0.union($1) }
        let between = CGFloat(abs(turns) - 1)
        var center = CGPoint(x: view.midX, y: view.midY)
        if swipeHorizontal {
            let distance = slot.width / 2 + between * view.width
            center.x = (turns > 0) != rtl ? taken.maxX + distance : taken.minX - distance
        } else {
            let distance = slot.height / 2 + between * view.height
            center.y = turns > 0 ? taken.maxY + distance : taken.minY - distance
        }
        if showsTwoPages {
            center.x += (index % 2 == 0) != rtl ? -size.width / 2 : size.width / 2
        }
        return CGRect(
            x: center.x - size.width / 2, y: center.y - size.height / 2,
            width: size.width, height: size.height
        )
    }

    /// `page` and the one shown beside it, in the order of the document.
    private func pair(with page: PDFPage) -> [PDFPage] {
        guard let document = pdfView.document else { return [] }
        let index = document.index(for: page)
        guard index != NSNotFound else { return [] }
        let first = index - index % 2
        return [first, first + 1].filter { $0 < document.pageCount }.compactMap(document.page(at:))
    }

    @objc private func onDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }

        // Prevent zooming during scrolling
        if !enableDoubleTap || isScrolling {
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
                        at: showsTwoPages
                            // Half of what is visible at twice the fitted scale.
                            ? CGPoint(
                                x: pdfPoint.x - bounds.width / fitScale / 4,
                                y: pdfPoint.y + bounds.height / fitScale / 4
                            )
                            : CGPoint(
                                x: pdfPoint.x - (rect.size.width / 4),
                                y: pdfPoint.y + (rect.size.height / 4)
                            )
                    )
                    UIView.animate(withDuration: 0.2) {
                        self.pdfView.scaleFactor = fitScale * 2
                        if self.fitsPageOnEveryJump {
                            self.center(pdfPoint, of: page)
                        } else {
                            self.pdfView.go(to: destination)
                        }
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

    /// Whether the reader turns pages with `onPageSwipe`, for
    /// `animatePageChanges: false`. PDFKit then shows one page (or pair) as when
    /// swiping is off; its page view controller always slides, and cannot show
    /// pairs before iOS 27, where it ignores `displayMode`.
    private var jumpsToPages: Bool {
        guard swipeHorizontal, isSwipeEnabled else { return false }
        if #available(iOS 27.0, *) { return !animatePageChanges }
        return !animatePageChanges || wantsTwoPages
    }

    /// Whether PDFKit goes back to its own fitted scale with every `go(to:)`, as
    /// it does since iOS 27 for a single page without the page view controller.
    private var fitsPageOnEveryJump: Bool {
        !useHorizontalPaging && (pdfView.displayMode == .singlePage || pdfView.displayMode == .twoUp)
    }

    /// Scrolls `point` of `page` to the middle of the view.
    private func center(_ point: CGPoint, of page: PDFPage) {
        guard let scrollView else { return }
        pdfView.layoutIfNeeded()
        let position = scrollView.convert(pdfView.convert(point, from: page), from: pdfView)
        scroll(
            to: CGPoint(
                x: position.x - scrollView.bounds.width / 2,
                y: position.y - scrollView.bounds.height / 2
            )
        )
    }

    /// Scrolls to `offset`, or as close to it as the content allows.
    private func scroll(to offset: CGPoint) {
        guard let scrollView else { return }
        let inset = scrollView.adjustedContentInset
        let end = CGPoint(
            x: scrollView.contentSize.width + inset.right - scrollView.bounds.width,
            y: scrollView.contentSize.height + inset.bottom - scrollView.bounds.height
        )
        scrollView.setContentOffset(
            CGPoint(
                x: max(-inset.left, min(offset.x, end.x)),
                y: max(-inset.top, min(offset.y, end.y))
            ),
            animated: false
        )
    }

    private var isAtFitScale: Bool {
        abs(pdfView.scaleFactor - lastFitScale) <= max(0.02, lastFitScale * 0.02)
    }

    @objc private func onPageSwipe(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            guard let scrollView, !isAtFitScale else {
                swipeStartedAtEdge = (true, true)
                return
            }
            let inset = scrollView.adjustedContentInset
            let offset = scrollView.contentOffset.x
            let end = scrollView.contentSize.width + inset.right - scrollView.bounds.width
            swipeStartedAtEdge = (left: offset <= 1 - inset.left, right: offset >= end - 1)
        case .changed:
            // What follows a pinch is not a swipe.
            if scrollView?.isZooming == true {
                swipeStartedAtEdge = (false, false)
            }
        case .ended:
            let travel = recognizer.translation(in: pdfView)
            let speed = recognizer.velocity(in: pdfView).x * (travel.x < 0 ? -1 : 1)
            guard abs(travel.x) > abs(travel.y), abs(travel.x) >= 50 || speed >= 300,
                  travel.x < 0 ? swipeStartedAtEdge.right : swipeStartedAtEdge.left
            else {
                return
            }
            let forward = (travel.x < 0) != rtl
            // After the scroll view has started to coast, so that this ends it.
            DispatchQueue.main.async { [weak self] in
                self?.turnPage(forward: forward)
            }
        default:
            break
        }
    }

    private func turnPage(forward: Bool) {
        guard let document = pdfView.document, let current = currentPageIndex else { return }
        let step = showsTwoPages ? 2 : 1
        let target = current - current % step + (forward ? step : -step)
        guard target >= 0, let page = document.page(at: target) else { return }
        let zoom = isAtFitScale ? 1 : pdfView.scaleFactor / lastFitScale
        let top = scrollView?.contentOffset.y ?? 0
        pinnedPage = nil
        pdfView.go(to: page)
        guard zoom != 1 else { return }
        // A zoomed page is entered at the side the reader comes from.
        pdfView.scaleFactor = lastFitScale * zoom
        pdfView.layoutIfNeeded()
        scroll(to: CGPoint(x: forward != rtl ? -.infinity : .infinity, y: top))
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Allow double-tap to work with scroll gestures. Also allow PDF scroll
        // gestures to compete with a parent Flutter ScrollView (#265) — the
        // Flutter-side EagerGestureRecognizer (if set) still owns claim priority.
        if gestureRecognizer === pageSwipeRecognizer || otherGestureRecognizer === pageSwipeRecognizer {
            // Not while text is being selected.
            return otherGestureRecognizer === scrollView?.panGestureRecognizer
                || gestureRecognizer === scrollView?.panGestureRecognizer
        }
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

    /// PDFKit has a double tap of its own, which zooms by another factor. Both
    /// would act on one double tap, and ours would undo what PDFKit just did.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        isDoubleTap(gestureRecognizer) && isDoubleTap(otherGestureRecognizer)
    }

    private func isDoubleTap(_ recognizer: UIGestureRecognizer) -> Bool {
        (recognizer as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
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
