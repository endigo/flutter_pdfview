import Flutter
import PDFKit
import UIKit

/// A region of a page to draw, read from the arguments of `render`.
struct FPVRenderRequest {
    /// The widest region, like the Rust engine.
    static let maxSide = 8192
    /// 64 MB of pixels, which an iPhone with little memory can still hold
    /// several times over while the region is themed and sent to Dart.
    static let maxPixels = 16 * 1024 * 1024

    let pageIndex: Int
    let scale: CGFloat
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let colorMode: FPVColorMode

    static func from(
        _ args: [String: Any],
        pageCount: Int
    ) -> Result<FPVRenderRequest, FPVDocumentFailure> {
        func integer(_ key: String) -> Int? { (args[key] as? NSNumber)?.intValue }
        func invalid(_ message: String) -> Result<FPVRenderRequest, FPVDocumentFailure> {
            .failure(FPVDocumentFailure(error: .invalidArgument, message: message))
        }
        guard let pageIndex = integer("pageIndex"), let x = integer("x"), let y = integer("y"),
              let width = integer("width"), let height = integer("height"),
              let scale = (args["scale"] as? NSNumber)?.doubleValue
        else {
            return invalid("A render needs pageIndex, scale, x, y, width and height.")
        }
        guard (0..<pageCount).contains(pageIndex) else {
            return invalid("Page \(pageIndex) is not in 0..<\(pageCount).")
        }
        guard scale.isFinite, scale > 0 else {
            return invalid("The scale must be positive: \(scale).")
        }
        guard (1...maxSide).contains(width), (1...maxSide).contains(height), width * height <= maxPixels else {
            return invalid("A region of \(width)×\(height) pixels is empty or larger than this device can draw.")
        }
        let colorMode: FPVColorMode
        switch args["colorMode"] as? String {
        case "light": colorMode = .light
        case "dark": colorMode = .dark
        case "sepia": colorMode = .sepia
        case let other: return invalid("Unknown color mode: \(other ?? "none").")
        }
        return .success(FPVRenderRequest(
            pageIndex: pageIndex, scale: CGFloat(scale), x: x, y: y,
            width: width, height: height, colorMode: colorMode
        ))
    }
}

/// A document of the `pdf_documents` channel.
///
/// PDFKit documents only that a page may be drawn off the main thread, not that
/// a document may be used from several threads at once, so each document is
/// only touched on a serial queue of its own. Its methods are called on the
/// main thread and complete there.
final class FPVOpenDocument {
    let pageSizes: [CGSize]
    private let queue: DispatchQueue
    /// Only touched on `queue`.
    private var document: PDFDocument?
    private var renders: [Int: FPVTicket] = [:]
    /// Cancelled by `close`, which then need not wait for a long text.
    private let closing = FPVTicket()

    private init(document: PDFDocument, pageSizes: [CGSize], queue: DispatchQueue) {
        self.document = document
        self.pageSizes = pageSizes
        self.queue = queue
    }

    static func open(
        _ source: FPVDocumentSource,
        password: String?,
        completion: @escaping (Result<FPVOpenDocument, FPVDocumentFailure>) -> Void
    ) {
        let queue = DispatchQueue(
            label: "io.endigo.plugins.pdfviewflutter.document",
            qos: .userInitiated,
            autoreleaseFrequency: .workItem
        )
        queue.async {
            let opened = catchingPDFKitExceptions {
                source.open().flatMap { document in
                    unlock(document, with: password).flatMap { shownPageSizes(of: document) }.map { sizes in
                        FPVOpenDocument(document: document, pageSizes: sizes, queue: queue)
                    }
                }
            }
            DispatchQueue.main.async { completion(opened) }
        }
    }

    /// The width and height of every page in turn.
    var pageSizesData: FlutterStandardTypedData {
        let numbers = pageSizes.flatMap { [Double($0.width), Double($0.height)] }
        return FlutterStandardTypedData(float64: numbers.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// Completes with nil once `renderId` is cancelled, or the document closed.
    func render(
        _ request: FPVRenderRequest,
        renderId: Int,
        completion: @escaping (Result<Data?, FPVDocumentFailure>) -> Void
    ) {
        let ticket = FPVTicket()
        renders[renderId] = ticket
        queue.async { [self] in
            let drawn: Result<Data?, FPVDocumentFailure> = ticket.isCancelled ? .success(nil) : draw(request)
            DispatchQueue.main.async { [self] in
                if renders[renderId] === ticket { renders[renderId] = nil }
                completion(ticket.isCancelled ? .success(nil) : drawn)
            }
        }
    }

    func cancel(renderId: Int) {
        renders[renderId]?.cancel()
    }

    func readText(
        ofPage pageIndex: Int,
        completion: @escaping (Result<FPVPageText, FPVDocumentFailure>) -> Void
    ) {
        queue.async { [self] in
            let read = pageText(pageIndex)
            DispatchQueue.main.async { completion(read) }
        }
    }

    /// Cancels the renders, waits for the one being drawn, and releases the document.
    func close(completion: @escaping () -> Void) {
        renders.values.forEach { $0.cancel() }
        closing.cancel()
        queue.async { [self] in
            document = nil
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func draw(_ request: FPVRenderRequest) -> Result<Data?, FPVDocumentFailure> {
        withPage(request.pageIndex) { page in
            FPVPageRenderer.pixels(of: page, request).map(Optional.some)
        }
    }

    private func pageText(_ pageIndex: Int) -> Result<FPVPageText, FPVDocumentFailure> {
        withPage(pageIndex) { page in
            let text = FPVPageText.read(page) { closing.isCancelled }
            return text.map(Result.success) ?? .failure(.closed)
        }
    }

    private func withPage<Success>(
        _ pageIndex: Int,
        _ body: (PDFPage) -> Result<Success, FPVDocumentFailure>
    ) -> Result<Success, FPVDocumentFailure> {
        guard let document, !closing.isCancelled else { return .failure(.closed) }
        return catchingPDFKitExceptions {
            guard let page = document.page(at: pageIndex) else {
                return .failure(FPVDocumentFailure(
                    error: .internal, message: "PDFKit has no page \(pageIndex)."
                ))
            }
            return body(page)
        }
    }

    private static func unlock(_ document: PDFDocument, with password: String?) -> Result<Void, FPVDocumentFailure> {
        guard document.isLocked else { return .success(()) }
        guard let password, !password.isEmpty else {
            return .failure(FPVDocumentFailure(error: .passwordMissing, message: "The document needs a password."))
        }
        guard document.unlock(withPassword: password) else {
            return .failure(FPVDocumentFailure(
                error: .passwordIncorrect, message: "The password does not open the document."
            ))
        }
        return .success(())
    }

    private static func shownPageSizes(of document: PDFDocument) -> Result<[CGSize], FPVDocumentFailure> {
        let count = document.pageCount
        guard count > 0 else {
            return .failure(FPVDocumentFailure(error: .invalid, message: "PDF has no pages."))
        }
        var sizes: [CGSize] = []
        for index in 0..<count {
            let size = autoreleasepool { document.page(at: index)?.shownSize(for: .cropBox) }
            guard let size, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
                return .failure(FPVDocumentFailure(error: .invalid, message: "Invalid PDF page \(index)."))
            }
            sizes.append(size)
        }
        return .success(sizes)
    }
}

private final class FPVTicket {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

/// Draws regions of pages to pixels, in the colors of the viewer.
enum FPVPageRenderer {
    /// Premultiplied RGBA, the top row first.
    static func pixels(of page: PDFPage, _ request: FPVRenderRequest) -> Result<Data, FPVDocumentFailure> {
        let bytesPerRow = request.width * 4
        var pixels = Data(count: bytesPerRow * request.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: request.width,
                height: request.height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            return draw(page, request, in: context)
        }
        guard drawn else {
            return .failure(FPVDocumentFailure(
                error: .internal, message: "Could not draw \(request.width)×\(request.height) pixels."
            ))
        }
        return .success(pixels)
    }

    private static func draw(_ page: PDFPage, _ request: FPVRenderRequest, in context: CGContext) -> Bool {
        let region = CGRect(x: 0, y: 0, width: request.width, height: request.height)
        // Like the viewer: the page is drawn on white paper, and then the whole of
        // it is themed, so that the paper around the page is themed too.
        context.setFillColor(UIColor.white.cgColor)
        context.fill(region)

        // `draw(with:to:)` puts the page as shown, cropped and rotated, upright
        // at the origin, where y grows upwards like in this context.
        let shownHeight = page.shownSize(for: .cropBox).height * request.scale
        context.saveGState()
        context.translateBy(
            x: -CGFloat(request.x),
            y: CGFloat(request.height) + CGFloat(request.y) - shownHeight
        )
        context.scaleBy(x: request.scale, y: request.scale)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()

        switch request.colorMode {
        case .light, .system:
            return true
        case .sepia:
            FPVColorMatrix.tintSepia(context, in: region)
            return true
        case .dark:
            guard let image = context.makeImage(),
                  let inverted = FPVColorMatrix.invertingLuminance(of: image)
            else { return false }
            context.setBlendMode(.copy)
            context.draw(inverted, in: region)
            return true
        }
    }
}

/// Runs `body`, turning an `NSException` that PDFKit raises into an internal error.
private func catchingPDFKitExceptions<Success>(
    _ body: () -> Result<Success, FPVDocumentFailure>
) -> Result<Success, FPVDocumentFailure> {
    var outcome: Result<Success, FPVDocumentFailure>?
    catchingNSException {
        outcome = body()
    } onException: { error in
        outcome = .failure(FPVDocumentFailure(error: .internal, message: error.pdfExceptionReason))
    }
    return outcome ?? .failure(FPVDocumentFailure(error: .internal, message: "PDFKit failed."))
}
