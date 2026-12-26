import UIKit

private final class PageCanvas: UIView {
    var paint: (() -> Void)?
    override func draw(_ rect: CGRect) { paint?() }
}

private final class TouchObserver: UIGestureRecognizer {
    var onDown: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onDown?()
        state = .failed
    }
}

@objc(FPVReader)
public final class PdfReader: UIView, UIScrollViewDelegate {
    @objc public var onLoad: ((Int) -> Void)?
    @objc public var onPageChanged: ((Int) -> Void)?
    @objc public var onError: ((String, String) -> Void)?
    @objc public var onTap: ((Int, Double, Double) -> Void)?

    private let scroll = UIScrollView()
    private let surface = UIView()
    private let canvas = PageCanvas()
    private let renderer = PageRenderer()
    private var input: PdfSource?
    private var opening: Task<Void, Never>?
    private var password: String?
    private var layout: PageLayout?
    private var visible = [Int]()
    private var spacing: CGFloat = 8
    private var minimum: CGFloat = 1
    private var maximum: CGFloat = 4
    private var targetZoom: CGFloat = 1
    private var propPage = 0
    private var pendingPage = 0
    private var lastPage: Int?
    private var pinnedPage: Int?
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
        canvas.isUserInteractionEnabled = false
        canvas.isOpaque = false
        addSubview(canvas)
        canvas.paint = { [weak self] in self?.paint() }
        renderer.onImage = { [weak self] in self?.canvas.setNeedsDisplay() }
        renderer.onFailure = { [weak self] in self?.onError?($0.code, $0.message) }
        let single = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        single.require(toFail: double)
        scroll.addGestureRecognizer(single)
        scroll.addGestureRecognizer(double)
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc(configure:password:page:spacing:minimum:maximum:)
    public func configure(_ source: String, password: String?, page: Int, spacing: CGFloat,
                          minimum: CGFloat, maximum: CGFloat) {
        let gapChanged = self.spacing != max(0, spacing)
        self.spacing = max(0, spacing)
        self.minimum = max(0.1, minimum)
        self.maximum = max(self.minimum, maximum)
        let different = input?.name != source
        let jump = propPage != page
        propPage = page
        if different || self.password != password {
            if different {
                input?.cancel()
                input = PdfSource(source)
                targetZoom = 1
            }
            self.password = password
            pendingPage = page
            clear()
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
            if gapChanged || scroll.minimumZoomScale != self.minimum || scroll.maximumZoomScale != self.maximum {
                rebuild()
            }
            if jump { go(to: page) }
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

    @objc public func reset() {
        input?.cancel()
        input = nil
        password = nil
        clear()
    }

    private func clear() {
        stopZoom()
        opening?.cancel()
        opening = nil
        renderer.reset(nil)
        layout = nil
        visible = []
        lastPage = nil
        pinnedPage = nil
        pinching = false
        scroll.setContentOffset(.zero, animated: false)
        canvas.setNeedsDisplay()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if scroll.frame != bounds { rebuild() }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopZoom()
            renderer.update([])
        } else {
            refresh()
        }
    }

    private var viewport: CGRect { surface.convert(scroll.bounds, from: scroll) }

    private func rebuild() {
        guard let document = renderer.document, !bounds.isEmpty else { return }
        stopZoom()
        changing = true
        let old = layout
        let previous = viewport
        let zoom = old == nil ? targetZoom : scroll.zoomScale
        let next = PageLayout(pages: document.pages, width: bounds.width, spacing: spacing)
        layout = next
        canvas.frame = bounds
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
            let index = old.page(at: previous.midY)
            let ratio = next.size.width / old.size.width
            let centerY = next.frames[index].minY + (previous.midY - old.frames[index].minY) * ratio
            let atTop = previous.minY <= 0
            place(CGPoint(x: previous.midX * ratio, y: atTop ? 0 : centerY),
                  at: CGPoint(x: bounds.midX, y: atTop ? 0 : bounds.midY))
        } else {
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
        place(CGPoint(x: layout.size.width / 2, y: layout.frames[index].minY),
              at: CGPoint(x: bounds.midX, y: 0))
    }

    @objc(goToPage:)
    public func go(to page: Int) {
        stopZoom()
        pendingPage = page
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
        guard layout != nil, window != nil, scroll.zoomScale != targetZoom else { return refresh() }
        scroll.setContentOffset(scroll.contentOffset, animated: false)
        pinnedPage = nil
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
        changing = false
        if t == 1 { stopZoom() }
        refresh()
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
    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { pinnedPage = nil }
    public func scrollViewDidScroll(_ scrollView: UIScrollView) { refresh() }
    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { canvas.setNeedsDisplay() }
    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { canvas.setNeedsDisplay() }
    }

    public func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        if !changing {
            pinching = true
            pinnedPage = nil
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
        refresh()
    }

    private func refresh() {
        guard !changing, let layout, let document = renderer.document, window != nil else { return }
        let area = viewport
        visible = layout.visible(in: area)
        let current = pinnedPage ?? visible.max {
            layout.frames[$0].intersection(area).height < layout.frames[$1].intersection(area).height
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
        let tiles = Tile.plan(layout: layout, pages: document.pages, visible: priority, viewport: area,
                              density: canvas.contentScaleFactor, zoom: renderZoom)
        renderer.update(tiles, zooming: renderZoom != zoom)
        canvas.setNeedsDisplay()
    }

    private func paint() {
        guard let layout, let document = renderer.document, let context = UIGraphicsGetCurrentContext() else { return }
        let density = canvas.contentScaleFactor
        let moving = pinching || animation != nil || scroll.isDragging || scroll.isDecelerating
        context.setShouldAntialias(false)
        for page in visible {
            var rect = surface.convert(layout.frames[page], to: canvas)
            if !moving {
                rect.origin.x = (rect.minX * density).rounded() / density
                rect.origin.y = (rect.minY * density).rounded() / density
            }
            context.saveGState()
            context.clip(to: rect)
            context.setFillColor(UIColor.white.cgColor)
            context.fill(rect)
            let scale = rect.width / document.pages[page].width
            for tile in renderer.layers where tile.page == page {
                guard let image = renderer.image(for: tile) else { continue }
                let ratio = scale / tile.scale
                let dest = tile.preview ? rect : CGRect(
                    x: rect.minX + CGFloat(tile.x) * ratio, y: rect.minY + CGFloat(tile.y) * ratio,
                    width: CGFloat(tile.width) * ratio, height: CGFloat(tile.height) * ratio)
                UIImage(cgImage: image).draw(in: dest)
            }
            context.restoreGState()
        }
    }
}
