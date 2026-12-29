import IOSurface
import PdfReaderAPI
import UIKit

@MainActor
private final class PageLayer {
    let layer = CALayer()
    let marks = CALayer()
    private var tiles = [Tile: CALayer]()

    init() {
        layer.masksToBounds = true
        layer.addSublayer(marks)
    }

    func show(_ shown: [Tile], from renderer: PageRenderer) {
        for (tile, old) in tiles where !shown.contains(tile) {
            old.removeFromSuperlayer()
            tiles[tile] = nil
        }
        for (index, tile) in shown.enumerated() {
            guard let surface = renderer.bitmap(for: tile)?.surface else { continue }
            let child = tiles[tile] ?? CALayer()
            if tiles[tile] == nil {
                child.isOpaque = true
                tiles[tile] = child
            }
            if child.contents as? IOSurface !== surface { child.contents = surface }
            if layer.sublayers?.firstIndex(of: child) != index { layer.insertSublayer(child, at: UInt32(index)) }
        }
    }

    func place(_ frame: CGRect, scale: CGFloat) {
        layer.frame = frame
        for (tile, child) in tiles {
            child.frame = tile.region.applying(CGAffineTransform(scaleX: scale, y: scale))
        }
    }
}

private final class TouchObserver: UIGestureRecognizer {
    var onDown: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onDown?()
        state = .failed
    }
}

@objc(FPVReader)
public final class PdfReader: UIView, UIScrollViewDelegate, FPVReading {
    @objc public var onProgress: ((Double, Double, String) -> Void)?
    private var sourceID = UUID()
    @objc public var onLoad: ((Int) -> Void)?
    @objc public var onPageChanged: ((Int) -> Void)?
    @objc public var onError: ((String, String) -> Void)?
    @objc public var onTap: ((Int, Double, Double) -> Void)?

    @objc public var onResult: ((Int, String, String, String) -> Void)?
    private var options = LayoutOptions()
    private var dragPage = 0
    private let double = UITapGestureRecognizer()
    @objc public var onSelect: ((String, Int, Double, Double) -> Void)?
    private let marks = TextMarks()
    private let longPress = UILongPressGestureRecognizer()
    private let scroll = UIScrollView()
    private let surface = UIView()
    private var pages = [Int: PageLayer]()
    private var shown = [Tile]()
    private var shownZoom: CGFloat = 0
    private var marksZoom: CGFloat = 0
    private let renderer = PageRenderer()
    private var input: PdfSource?
    private var opening: Task<Void, Never>?
    @objc public private(set) var sourceVersion = 0
    private var layout: PageLayout?
    private var visible = [Int]()
    private var spacing: CGFloat = 8
    private var minimum: CGFloat = 1
    private var maximum: CGFloat = 4
    private var targetZoom: CGFloat = 1
    private var pendingPage = 0
    private var pendingPoint: CGPoint?
    private var lastPage: Int?
    private var pinnedPage: Int?
    private var backgrounded = false
    private var changing = false
    private var pinching = false
    private var animation: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private var startZoom: CGFloat = 1
    private var anchor = CGPoint.zero
    private var focus = CGPoint.zero
    private var renderZoom: CGFloat = 1
    private var previousZoom: CGFloat = 1
    private var settle: DispatchWorkItem?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.bouncesZoom = true
        let observer = TouchObserver(target: nil, action: nil)
        observer.onDown = { [weak self] in
            guard let self, self.animation != nil else { return }
            self.stopZoom()
            self.refresh()
        }
        scroll.addGestureRecognizer(observer)
        scroll.addSubview(surface)
        addSubview(scroll)
        renderer.onImage = { [weak self] in self?.show() }
        renderer.onFailure = { [weak self] in self?.onError?($0.code, $0.message) }
        marks.attach(to: self)
        marks.action = { [weak self] action, position in self?.select(action, at: position) }
        longPress.addTarget(self, action: #selector(pressed(_:)))
        scroll.addGestureRecognizer(longPress)
        let single = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        double.addTarget(self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        single.require(toFail: longPress)
        scroll.addGestureRecognizer(single)
        scroll.addGestureRecognizer(double)
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(memoryWarning),
                                  name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        notifications.addObserver(self, selector: #selector(enterBackground),
                                  name: UIApplication.didEnterBackgroundNotification, object: nil)
        notifications.addObserver(self, selector: #selector(enterForeground),
                                  name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc(configure:version:password:page:spacing:minimum:maximum:horizontal:paging:rtl:fit:doubleTap:)
    public func configure(_ source: String, version: Int, password: String?, page: Int, spacing: CGFloat,
                          minimum: CGFloat, maximum: CGFloat, horizontal: Bool, paging: Bool,
                          rtl: Bool, fit: String, doubleTap: Bool) {
        options = LayoutOptions(horizontal: horizontal, paging: paging, rtl: rtl, fit: fit)
        double.isEnabled = doubleTap
        scroll.decelerationRate = paging ? .fast : .normal
        let gap = spacing.isFinite ? max(0, spacing) : 8
        let gapChanged = self.spacing != gap
        self.spacing = gap
        self.minimum = max(0.1, minimum.isFinite ? minimum : 1)
        self.maximum = max(self.minimum, maximum.isFinite ? maximum : 4)
        let different = input?.name != source
        if different || sourceVersion != version {
            sourceVersion = version
            if different {
                input?.cancel()
                let id = UUID()
                sourceID = id
                input = PdfSource(source) { [weak self] bytes, total, status in
                    DispatchQueue.main.async { [weak self] in
                        guard self?.sourceID == id else { return }
                        self?.onProgress?(Double(bytes), Double(total), status)
                    }
                }
                targetZoom = 1
                pendingPage = page
                pendingPoint = nil
            }
            clear(resetMarks: different)
            guard let input else { return }
            opening = Task.detached(priority: .userInitiated) { [weak self] in
                do {
                    let document = try await input.open(password: password)
                    await self?.loaded(.success(document))
                } catch {
                    await self?.loaded(.failure(.from(error)))
                }
            }
        } else {
            if gapChanged || layout?.options != options || scroll.minimumZoomScale != self.minimum || scroll.maximumZoomScale != self.maximum {
                rebuild()
            }
        }
    }

    private func loaded(_ result: Result<Document, PdfFailure>) {
        guard !Task.isCancelled else { return }
        switch result {
        case .failure(let failure):
            onError?(failure.code, failure.message)
        case .success(let document):
            renderer.reset(document)
            onLoad?(document.pages.count)
            rebuild()
        }
    }

    @objc public func setDark(_ dark: Bool) {
        guard renderer.dark != dark else { return }
        renderer.dark = dark
        refresh()
    }

    @objc public func setHighlights(_ highlights: String?, active: Int, handles: String?, enabled: Bool) {
        longPress.isEnabled = enabled
        marks.update(highlights: highlights, active: active, handles: handles)
        positionHandles()
        for index in pages.keys { showMarks(on: index) }
    }

    private func positionHandles() {
        guard let layout, let document = renderer.document else { return marks.hideHandles() }
        marks.position(visible: visible, bounds: bounds) { page, point in
            let frame = layout.frames[page]
            let scale = frame.width / document.pages[page].width
            return surface.convert(CGPoint(x: frame.minX + point.x * scale, y: frame.minY + point.y * scale), to: self)
        }
    }

    @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { select("word", at: gesture.location(in: self)) }
    }

    private func select(_ action: String, at position: CGPoint) {
        if action == "copy" { return onSelect?(action, 0, 0, 0) ?? () }
        guard let document = renderer.document,
              let (page, point) = layout?.point(surface.convert(position, from: self), pages: document.pages) else { return }
        onSelect?(action, page, Double(point.x), Double(point.y))
    }

    @objc public func reset() {
        input?.cancel()
        sourceID = UUID()
        input = nil
        sourceVersion = 0
        clear(resetMarks: true)
    }

    private func clear(resetMarks: Bool) {
        stopZoom()
        opening?.cancel()
        opening = nil
        renderer.reset(nil)
        if resetMarks { marks.update(highlights: "", active: -1, handles: "") }
        else { marks.hideHandles() }
        layout = nil
        visible = []
        lastPage = nil
        pinnedPage = nil
        pinching = false
        scroll.setContentOffset(.zero, animated: false)
        show()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if scroll.frame != bounds { rebuild() }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            suspendRendering(visible: false)
        } else {
            refresh()
            renderer.restore()
        }
    }

    @objc private func memoryWarning() { renderer.discardHistory() }

    @objc private func enterBackground() {
        backgrounded = true
        suspendRendering()
    }

    @objc private func enterForeground() {
        backgrounded = false
        refresh()
        renderer.restore()
    }

    private func suspendRendering(visible: Bool = true) {
        stopZoom()
        pinching = false
        renderer.suspend(visible: visible)
    }

    private var viewport: CGRect { surface.convert(scroll.bounds, from: scroll) }

    private func rebuild() {
        guard let document = renderer.document, !bounds.isEmpty else { return }
        stopZoom()
        changing = true
        let old = layout
        let previous = viewport
        let zoom = old == nil ? targetZoom : scroll.zoomScale
        let next = PageLayout(pages: document.pages, width: bounds.width, spacing: spacing,
                              height: bounds.height, options: options)
        layout = next
        shownZoom = 0
        scroll.frame = bounds
        scroll.minimumZoomScale = min(1, minimum)
        scroll.maximumZoomScale = max(1, maximum)
        scroll.zoomScale = 1
        surface.frame = CGRect(origin: .zero, size: next.size)
        scroll.contentSize = next.size
        scroll.maximumZoomScale = maximum
        scroll.minimumZoomScale = minimum
        scroll.zoomScale = min(maximum, max(minimum, zoom))
        centerContent()
        if let old {
            let index = pinnedPage ?? lastPage ?? old.page(at: old.options.horizontal ? previous.midX : previous.midY)
            if old.options != options || options.paging {
                position(page: index)
            } else {
                let before = old.frames[index]
                let after = next.frames[index]
                let ratio = after.width / before.width
                let centerX = after.minX + (previous.midX - before.minX) * ratio
                let centerY = after.minY + (previous.midY - before.minY) * ratio
                let atTop = previous.minY <= 0
                place(CGPoint(x: centerX, y: atTop ? 0 : centerY),
                      at: CGPoint(x: bounds.midX, y: atTop ? 0 : bounds.midY))
            }
        } else if let point = pendingPoint, next.frames.indices.contains(pendingPage) {
            pendingPoint = nil
            goToPoint(pendingPage, x: point.x, y: point.y)
        } else {
            pendingPoint = nil
            position(page: pendingPage)
        }
        changing = false
        refresh()
    }

    private func centerContent() {
        let x = max(0, (bounds.width - scroll.contentSize.width) / 2)
        let y = max(0, (bounds.height - scroll.contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if scroll.contentInset != inset { scroll.contentInset = inset }
    }

    private func place(_ point: CGPoint, at focus: CGPoint) {
        let inset = scroll.contentInset
        let endX = scroll.contentSize.width - bounds.width + inset.right
        let endY = scroll.contentSize.height - bounds.height + inset.bottom
        let x = max(-inset.left, min(endX, point.x * scroll.zoomScale - focus.x))
        let y = max(-inset.top, min(endY, point.y * scroll.zoomScale - focus.y))
        scroll.setContentOffset(CGPoint(x: x, y: y), animated: false)
    }

    private func position(page: Int) {
        guard let layout else { return }
        let index = max(0, min(layout.frames.count - 1, page))
        pinnedPage = index
        let frame = layout.frames[index]
        let zoom = scroll.zoomScale
        if options.horizontal {
            let x = layout.rest(index, frame.minX * zoom, zoom: zoom)
            place(CGPoint(x: x / zoom, y: frame.minY), at: .zero)
        } else {
            let y = options.paging ? layout.rest(index, frame.minY * zoom, zoom: zoom) / zoom : frame.minY
            place(CGPoint(x: frame.midX, y: y), at: CGPoint(x: bounds.midX, y: 0))
        }
    }

    @objc public func query(_ requestId: Int, operation: String, page: Int, width: Int) {
        guard let doc = renderer.document else {
            onResult?(requestId, "", "notReady", "No open PDF")
            return
        }
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try doc.query(operation, page: Int32(page), width: width) }
            }.value
            guard let self, renderer.document === doc else { return }
            switch result {
            case .success(let json): onResult?(requestId, json, "", "")
            case .failure(let error):
                let failure = PdfFailure.from(error)
                onResult?(requestId, "", failure.code, failure.message)
            }
        }
    }

    @objc public func goToPoint(_ page: Int, x: CGFloat, y: CGFloat) {
        guard x.isFinite, y.isFinite else { return }
        guard let layout, let document = renderer.document else {
            pendingPage = page
            pendingPoint = CGPoint(x: x, y: y)
            return
        }
        guard layout.frames.indices.contains(page) else { return }
        stopZoom()
        pinnedPage = page
        let frame = layout.frames[page]
        let fit = frame.width / document.pages[page].width
        let zoom = scroll.zoomScale
        let offset = min(max(0, y * fit - bounds.height / zoom / 4), max(0, frame.height - bounds.height / zoom))
        var point = CGPoint(x: frame.minX + x * fit - bounds.midX / zoom, y: frame.minY + offset)
        if options.horizontal {
            point.x = layout.rest(page, point.x * zoom, zoom: zoom) / zoom
        } else if options.paging {
            point.y = layout.rest(page, point.y * zoom, zoom: zoom) / zoom
        }
        place(point, at: .zero)
        refresh()
    }

    @objc(goToPage:)
    public func go(to page: Int) {
        stopZoom()
        pendingPage = page
        pendingPoint = nil
        position(page: page)
        refresh()
    }

    @objc(zoomTo:)
    public func zoom(to value: CGFloat) {
        zoom(to: value, at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func stopZoom() {
        animation?.invalidate()
        animation = nil
        settle?.cancel()
        settle = nil
    }

    private func zoom(to value: CGFloat, at focus: CGPoint) {
        guard value.isFinite else { return }
        stopZoom()
        targetZoom = max(minimum, min(maximum, value))
        guard layout != nil, window != nil else { return }
        scroll.setContentOffset(scroll.contentOffset, animated: false)
        pinnedPage = options.paging ? lastPage : nil
        if scroll.zoomScale == targetZoom {
            settleZoom()
            return refresh()
        }
        self.focus = focus
        anchor = surface.convert(focus, from: self)
        startZoom = scroll.zoomScale
        startTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(advanceZoom(_:)))
        animation = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func advanceZoom(_ link: CADisplayLink) {
        let t = CGFloat(min(1, max(0, (link.targetTimestamp - startTime) / 0.2)))
        let eased = t * t * (3 - 2 * t)
        changing = true
        scroll.zoomScale = t == 1 ? targetZoom : startZoom * pow(targetZoom / startZoom, eased)
        centerContent()
        place(anchor, at: focus)
        settleZoom()
        changing = false
        if t == 1 { stopZoom() }
        refresh()
    }

    private func settleZoom(animated: Bool = false) {
        guard options.paging, let layout, let page = pinnedPage else { return }
        var target = scroll.contentOffset
        if options.horizontal {
            target.x = layout.rest(page, target.x, zoom: scroll.zoomScale)
        } else {
            target.y = layout.rest(page, target.y, zoom: scroll.zoomScale)
        }
        if target != scroll.contentOffset { scroll.setContentOffset(target, animated: animated) }
    }

    @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
        zoom(to: scroll.zoomScale > minimum + 0.01 ? minimum : minimum * 2.5, at: gesture.location(in: self))
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        guard let document = renderer.document,
              let (page, point) = layout?.point(gesture.location(in: surface), pages: document.pages) else { return }
        onTap?(page, Double(point.x), Double(point.y))
    }

    public func viewForZooming(in scrollView: UIScrollView) -> UIView? { surface }
    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dragPage = lastPage ?? 0
        if !pinching { pinnedPage = nil }
    }

    public func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                          targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        guard options.paging, let layout, layout.frames.indices.contains(dragPage) else { return }
        if options.horizontal {
            target.pointee.x = layout.snapped(from: dragPage, proposed: target.pointee.x, zoom: scroll.zoomScale)
        } else {
            target.pointee.y = layout.snapped(from: dragPage, proposed: target.pointee.y, zoom: scroll.zoomScale)
        }
    }
    public func scrollViewDidScroll(_ scrollView: UIScrollView) { refresh() }
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { refresh() }
    public func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { refresh() }
    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { refresh() }
    }

    public func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        if !changing {
            pinching = true
            pinnedPage = options.paging ? lastPage : nil
            refresh()
        }
    }

    public func scrollViewDidZoom(_ scrollView: UIScrollView) {
        if !changing {
            centerContent()
            refresh()
        }
    }

    public func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard !changing else { return }
        pinching = false
        settleZoom(animated: true)
        refresh()
    }

    private func refresh() {
        guard !changing, !backgrounded, let layout, let document = renderer.document, window != nil else { return }
        let area = viewport
        visible = layout.visible(in: area)
        positionHandles()
        let current = pinnedPage ?? visible.max {
            let a = layout.frames[$0].intersection(area)
            let b = layout.frames[$1].intersection(area)
            return options.horizontal ? a.width < b.width : a.height < b.height
        }
        if let current, lastPage != current {
            lastPage = current
            onPageChanged?(current)
        }
        let priority = visible.sorted { $0 == current && $1 != current }
        let zoom = scroll.zoomScale
        if !pinching && animation == nil {
            settle?.cancel()
            settle = nil
            renderZoom = zoom
        } else if previousZoom != zoom {
            if zoom >= renderZoom * 1.5 || zoom * 1.5 <= renderZoom { renderZoom = zoom }
            if pinching {
                settle?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.renderZoom = zoom
                    self?.refresh()
                }
                settle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
            }
        }
        previousZoom = zoom
        let density = traitCollection.displayScale
        let tiles = Tile.plan(layout: layout, pages: document.pages, visible: priority, viewport: area,
                              density: density, zoom: renderZoom)
        let reach = options.horizontal ? area.insetBy(dx: -area.width / 2, dy: 0) : area.insetBy(dx: 0, dy: -area.height / 2)
        var room = Tile.budget - tiles.reduce(0) { $0 + $1.bytes }
        let near = Tile.plan(layout: layout, pages: document.pages, visible: layout.visible(in: reach),
                             viewport: reach, density: density, zoom: min(1, renderZoom)).filter { tile in
            guard tile.preview || renderZoom <= 1, !tiles.contains(tile), tile.bytes <= room else { return false }
            room -= tile.bytes
            return true
        }
        let moving = pinching || animation != nil || scroll.isDragging || scroll.isDecelerating
        renderer.update(tiles, near: near, moving: moving, zooming: renderZoom != zoom,
                        historyBytes: Tile.historyBytes(size: bounds.size, density: density))
        show()
    }

    /// Puts the drawn tiles on screen. Scrolling and zooming then move them without drawing again.
    private func show() {
        guard let layout, let document = renderer.document else {
            for page in pages.values { page.layer.removeFromSuperlayer() }
            pages.removeAll()
            shown.removeAll()
            return
        }
        let zoom = scroll.zoomScale
        let settled = !pinching && animation == nil
        let present = Set(visible).union(renderer.layers.map(\.page))
        let stretched = marksZoom != zoom
        marksZoom = zoom
        if shown == renderer.layers, shownZoom == zoom || !settled, present == Set(pages.keys) {
            if stretched, let page = marks.selectedPage { showMarks(on: page) }
            return
        }
        let resized = shownZoom != zoom
        shown = renderer.layers
        if settled { shownZoom = zoom }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (index, page) in pages where !present.contains(index) {
            page.layer.removeFromSuperlayer()
            pages[index] = nil
        }
        let grid = zoom * traitCollection.displayScale
        for index in present {
            let isNew = pages[index] == nil
            let page = pages[index] ?? PageLayer()
            if isNew {
                pages[index] = page
                surface.layer.addSublayer(page.layer)
            }
            page.layer.backgroundColor = (renderer.dark ? UIColor.black : UIColor.white).cgColor
            page.show(shown.filter { $0.page == index }, from: renderer)
            var frame = layout.frames[index]
            if settled {
                frame.origin.x = (frame.minX * grid).rounded() / grid
                frame.origin.y = (frame.minY * grid).rounded() / grid
            } else if !isNew {
                frame = page.layer.frame
            }
            page.place(frame, scale: frame.width / document.pages[index].width)
            if isNew || resized || stretched { showMarks(on: index) }
        }
    }

    private func showMarks(on index: Int) {
        guard let layout, let document = renderer.document, let page = pages[index] else { return }
        let scale = layout.frames[index].width / document.pages[index].width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        page.marks.sublayers = marks.boxes(on: index, line: 2 / (scale * scroll.zoomScale)).map { rect, color in
            let box = CALayer()
            box.frame = rect.applying(CGAffineTransform(scaleX: scale, y: scale))
            box.backgroundColor = color.cgColor
            return box
        }
    }
}
