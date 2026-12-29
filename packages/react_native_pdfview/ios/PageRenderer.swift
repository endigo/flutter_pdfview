import Accelerate
import Compression
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import IOSurface

extension Document {
    func thumbnail(page: Int, width: Int, dark: Bool) throws -> String {
        guard pages.indices.contains(page), (1...2048).contains(width) else {
            throw PdfFailure("argument", "Invalid page or image width")
        }
        let scale = CGFloat(width) / pages[page].width
        let height = ceil(pages[page].height * scale)
        guard (1...4096).contains(height), height * CGFloat(width) <= 4 * 1024 * 1024 else {
            throw PdfFailure("argument", "Invalid image dimensions")
        }
        let tile = Tile(page: page, scale: scale, x: 0, y: 0, width: width, height: Int(height), preview: true)
        let image = try image(tile, dark: dark)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw PdfFailure("memory", "Could not allocate image")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PdfFailure("internal", "Could not encode PNG") }
        return #"{"width":\#(width),"height":\#(Int(height)),"uri":"data:image/png;base64,\#(data.base64EncodedString())"}"#
    }

    private func image(_ tile: Tile, dark: Bool) throws -> CGImage {
        let failure = PdfFailure("memory", "Could not allocate image")
        guard let bytes = malloc(tile.bytes) else { throw failure }
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: tile.bytes,
                                           releaseData: { _, ptr, _ in free(UnsafeMutableRawPointer(mutating: ptr)) }) else {
            free(bytes)
            throw failure
        }
        try draw(tile, order: 0, dark: dark, into: bytes.assumingMemoryBound(to: UInt8.self))
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: tile.width, height: tile.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: tile.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: alpha, provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { throw failure }
        return image
    }
}

/// Pixels that Core Animation shows without a copy.
struct Bitmap {
    let surface: IOSurface

    private init(_ tile: Tile, fill: (UnsafeMutableRawPointer, Int) throws -> Void) throws {
        guard let surface = IOSurface(properties: [
            .width: tile.width, .height: tile.height, .bytesPerElement: 4, .bytesPerRow: tile.rowBytes,
            .pixelFormat: kCVPixelFormatType_32BGRA,
        ]) else { throw PdfFailure("memory", "Could not allocate a PDF tile") }
        if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, space)
        }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        try fill(surface.baseAddress, surface.bytesPerRow)
        self.surface = surface
    }

    init(_ document: Document, _ tile: Tile, order: UInt32, dark: Bool) throws {
        try self.init(tile) { pixels, stride in
            try document.draw(tile, order: order, dark: dark, into: pixels.assumingMemoryBound(to: UInt8.self))
            let row = tile.width * 4
            // The engine writes rows without padding. Spread them from the last one, in place.
            if stride != row {
                for y in (1..<tile.height).reversed() { memmove(pixels + y * stride, pixels + y * row, row) }
            }
            var buffer = vImage_Buffer(data: pixels, height: vImagePixelCount(tile.height),
                                       width: vImagePixelCount(tile.width), rowBytes: stride)
            vImagePermuteChannels_ARGB8888(&buffer, &buffer, [2, 1, 0, 3], vImage_Flags(kvImageNoFlags))
        }
    }

    init(_ tile: Tile, compressed: Data) throws {
        try self.init(tile) { pixels, stride in
            let count = stride * tile.height
            let size = compressed.withUnsafeBytes { bytes in
                compression_decode_buffer(pixels.assumingMemoryBound(to: UInt8.self), count,
                                          bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count,
                                          nil, COMPRESSION_LZ4_RAW)
            }
            guard size == count else { throw PdfFailure("internal", "Could not restore a PDF tile") }
        }
    }

    func compressed() -> Data? {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        let count = surface.bytesPerRow * surface.height
        guard let output = malloc(count / 2) else { return nil }
        defer { free(output) }
        let size = compression_encode_buffer(output.assumingMemoryBound(to: UInt8.self), count / 2,
                                             surface.baseAddress.assumingMemoryBound(to: UInt8.self), count,
                                             nil, COMPRESSION_LZ4_RAW)
        return size > 0 ? Data(bytes: output, count: size) : nil
    }
}

@MainActor
final class PageRenderer {
    private enum Content {
        case bitmap(Bitmap)
        case compressed(Data)
    }

    private struct Entry {
        var content: Content
        var used: UInt64

        var bitmap: Bitmap? {
            if case .bitmap(let bitmap) = content { return bitmap }
            return nil
        }
    }

    private var idle: Task<Void, Never>?
    var onImage: (() -> Void)?
    var onFailure: ((PdfFailure) -> Void)?
    private(set) var document: Document?
    private(set) var layers = [Tile]()
    private var wanted = [Tile]()
    private var near = [Tile]()
    private var moving = false
    private var zooming = false
    private var visible = true
    private var pinned = Set<Tile>()
    private var jobs = [Tile: Task<Void, Never>]()
    private var failed = Set<Tile>()
    private var reported = Set<Int>()
    private var cache = [Tile: Entry]()
    private var expandedBytes = 0
    var bytes: Int {
        cache.reduce(0) { total, entry in
            switch entry.value.content {
            case .bitmap: return total + entry.key.bytes
            case .compressed(let data): return total + data.count
            }
        }
    }
    private var budget = Tile.budget
    private var clock: UInt64 = 0
    private var order: UInt32 = 0
    var dark = false {
        didSet { if dark != oldValue { reset(document) } }
    }

    func reset(_ document: Document?) {
        update([])
        self.document = document
        cache.removeAll()
        layers.removeAll()
        reported.removeAll()
        expandedBytes = 0
        order = 0
    }

    func discardHistory() {
        idle?.cancel()
        budget = 0
        near.removeAll()
        pinned = Set(wanted)
        selectLayers()
        trim()
        onImage?()
    }

    /// Stops drawing. Keeps only what is on screen, compressed unless it stays `visible`.
    func suspend(visible: Bool = true) {
        for work in jobs.values { work.cancel() }
        self.visible = visible
        layers.removeAll { near.contains($0) }
        wanted = visible ? layers : []
        pinned = Set(wanted)
        near.removeAll()
        failed.removeAll()
        moving = false
        zooming = false
        idle?.cancel()
        budget = 0
        trim()
        if !visible { compactWhenIdle() }
        onImage?()
    }

    /// Draws `tiles`, and then those `near` that the reader can reach next.
    func update(_ tiles: [Tile], near: [Tile] = [], moving: Bool = false, zooming: Bool = false,
                historyBytes: Int = Tile.budget) {
        idle?.cancel()
        self.moving = moving
        self.zooming = zooming
        visible = true
        self.near = near
        wanted = tiles
        pinned = Set(tiles).union(near)
        budget = min(Tile.budget, historyBytes + pinned.reduce(0) { $0 + $1.bytes })
        failed.formIntersection(pinned)
        for (tile, work) in jobs where !pinned.contains(tile) { work.cancel() }
        clock &+= 1
        selectLayers()
        for tile in layers { cache[tile]?.used = clock }
        trim()
        pump()
        compactWhenIdle()
    }

    /// Restores compressed tiles at once, for a view that comes back on screen.
    func restore() {
        for (tile, entry) in cache where wanted.contains(tile) {
            if case .compressed(let data) = entry.content, let bitmap = try? Bitmap(tile, compressed: data) {
                jobs[tile]?.cancel()
                cache[tile]?.content = .bitmap(bitmap)
            }
        }
        selectLayers()
        onImage?()
    }

    func bitmap(for tile: Tile) -> Bitmap? { cache[tile]?.bitmap }

    private func selectLayers() {
        let pending = wanted.filter { bitmap(for: $0) == nil || zooming }
        let selected = cache.filter { tile, entry in
            entry.bitmap != nil && (pinned.contains(tile)
                || pending.contains { $0.page == tile.page && tile.region.intersects($0.region) })
        }.keys
        let hasFallback = !zooming && selected.contains { !pinned.contains($0) }
        layers = selected.sorted { a, b in
            if a.preview != b.preview { return a.preview }
            if hasFallback && pinned.contains(a) != pinned.contains(b) { return pinned.contains(b) }
            return a.scale < b.scale
        }
    }

    /// Compresses the pages that are not on screen once nothing has moved for a while.
    private func compactWhenIdle() {
        guard jobs.isEmpty, !moving, !zooming else { return }
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            await self?.compact()
        }
    }

    private func compact() async {
        let shown = visible ? Set(wanted).union(layers).subtracting(near) : []
        for tile in cache.keys where !shown.contains(tile) {
            guard !Task.isCancelled else { return }
            guard let bitmap = bitmap(for: tile) else { continue }
            let data = await Task.detached(priority: .utility) { bitmap.compressed() }.value
            guard !Task.isCancelled, cache[tile] != nil else { continue }
            // Without a copy, a page that does not compress would come back blank.
            if let data { cache[tile]?.content = .compressed(data) }
        }
        selectLayers()
        onImage?()
    }

    private func pump() {
        guard let document else { return }
        let missing = wanted.filter { bitmap(for: $0) == nil }
            + near.filter { cache[$0] == nil || (moving && bitmap(for: $0) == nil) }
        for tile in missing {
            if jobs.count == 2 { return }
            if jobs[tile] != nil || failed.contains(tile) { continue }
            order &+= 1
            let sequence = order
            let night = dark
            var saved: Data?
            if case .compressed(let data) = cache[tile]?.content { saved = data }
            jobs[tile] = Task.detached(priority: .userInitiated) { [weak self, saved] in
                let result = Result {
                    try Task.checkCancellation()
                    if let saved, let bitmap = try? Bitmap(tile, compressed: saved) { return bitmap }
                    return try Bitmap(document, tile, order: sequence, dark: night)
                }
                await self?.finish(tile, result)
            }
        }
    }

    private func finish(_ tile: Tile, _ result: Result<Bitmap, Error>) {
        jobs[tile] = nil
        defer {
            pump()
            compactWhenIdle()
        }
        guard !Task.isCancelled, pinned.contains(tile) else { return }
        switch result {
        case .failure(let error):
            failed.insert(tile)
            if reported.insert(tile.page).inserted { onFailure?(.from(error)) }
        case .success(let bitmap):
            if cache[tile] == nil { expandedBytes += tile.bytes }
            cache[tile] = Entry(content: .bitmap(bitmap), used: clock)
            selectLayers()
            trim()
            onImage?()
        }
    }

    private func trim() {
        // Keep visible fallback layers until their replacements arrive, up to the hard limit.
        while expandedBytes > budget {
            let unused = cache.lazy.filter { !self.layers.contains($0.key) && !self.pinned.contains($0.key) }.min { a, b in
                if a.key.preview != b.key.preview { return !a.key.preview }
                return a.value.used < b.value.used
            }
            let victim: Tile
            if let unused {
                victim = unused.key
            } else if expandedBytes > Tile.budget, let fallback = layers.first(where: { !pinned.contains($0) }) {
                victim = fallback
                layers.removeAll { $0 == fallback }
            } else {
                break
            }
            cache[victim] = nil
            expandedBytes -= victim.bytes
        }
    }
}
