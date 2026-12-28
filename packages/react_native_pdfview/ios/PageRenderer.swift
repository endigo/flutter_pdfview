import CoreGraphics
import Foundation
import ImageIO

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
        let image = try image(tile, order: 0, dark: dark)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw PdfFailure("memory", "Could not allocate image")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PdfFailure("internal", "Could not encode PNG") }
        return #"{"width":\#(width),"height":\#(Int(height)),"uri":"data:image/png;base64,\#(data.base64EncodedString())"}"#
    }

    func image(_ tile: Tile, order: UInt32, dark: Bool = false) throws -> CGImage {
        let allocationError = PdfFailure("memory", "Could not allocate a PDF tile")
        guard let bytes = malloc(tile.bytes) else { throw allocationError }
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: tile.bytes,
                                           releaseData: { _, ptr, _ in free(UnsafeMutableRawPointer(mutating: ptr)) }) else {
            free(bytes)
            throw allocationError
        }
        try draw(tile, order: order, dark: dark, into: bytes.assumingMemoryBound(to: UInt8.self))
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: tile.width, height: tile.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: tile.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: alpha, provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { throw allocationError }
        return image
    }
}

@MainActor
final class PageRenderer {
    private struct Entry {
        let image: CGImage
        var used: UInt64
    }

    var onImage: (() -> Void)?
    var onFailure: ((PdfFailure) -> Void)?
    private(set) var document: Document?
    private(set) var layers = [Tile]()
    private var wanted = [Tile]()
    private var zooming = false
    private var pinned = Set<Tile>()
    private var jobs = [Tile: Task<Void, Never>]()
    private var failed = Set<Tile>()
    private var reported = Set<Int>()
    private var cache = [Tile: Entry]()
    private(set) var bytes = 0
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
        reported.removeAll()
        bytes = 0
        order = 0
    }

    func discardHistory() {
        budget = 0
        trim()
    }

    func suspend() {
        for work in jobs.values { work.cancel() }
        wanted.removeAll()
        pinned.removeAll()
        failed.removeAll()
        discardHistory()
    }

    func update(_ tiles: [Tile], zooming: Bool = false, historyBytes: Int = Tile.budget) {
        budget = min(Tile.budget, historyBytes + tiles.reduce(0) { $0 + $1.bytes })
        self.zooming = zooming
        wanted = tiles
        pinned = Set(tiles)
        failed.formIntersection(pinned)
        for (tile, work) in jobs where !pinned.contains(tile) { work.cancel() }
        clock &+= 1
        selectLayers()
        for tile in layers { cache[tile]?.used = clock }
        trim()
        pump()
    }

    private func selectLayers() {
        let pending = wanted.filter { cache[$0] == nil || zooming }
        let selected = cache.keys.filter { tile in
            pinned.contains(tile) || pending.contains { $0.page == tile.page && tile.region.intersects($0.region) }
        }
        let hasFallback = !zooming && selected.count > wanted.count - pending.count
        layers = selected.sorted { a, b in
            if a.preview != b.preview { return a.preview }
            if hasFallback && pinned.contains(a) != pinned.contains(b) { return pinned.contains(b) }
            return a.scale < b.scale
        }
    }

    func image(for tile: Tile) -> CGImage? { cache[tile]?.image }

    private func pump() {
        guard let document else { return }
        for tile in wanted {
            if jobs.count == 2 { return }
            if cache[tile] != nil || jobs[tile] != nil || failed.contains(tile) { continue }
            order &+= 1
            let sequence = order
            let night = dark
            jobs[tile] = Task.detached(priority: .userInitiated) { [weak self] in
                let result = Result {
                    try Task.checkCancellation()
                    return try document.image(tile, order: sequence, dark: night)
                }
                await self?.finish(tile, result)
            }
        }
    }

    private func finish(_ tile: Tile, _ result: Result<CGImage, Error>) {
        jobs[tile] = nil
        defer { pump() }
        guard !Task.isCancelled, pinned.contains(tile) else { return }
        switch result {
        case .failure(let error):
            failed.insert(tile)
            if reported.insert(tile.page).inserted { onFailure?(.from(error)) }
        case .success(let image):
            cache[tile] = Entry(image: image, used: clock)
            bytes += tile.bytes
            selectLayers()
            trim()
            onImage?()
        }
    }

    private func trim() {
        // Keep visible fallback layers until their replacements arrive, up to the hard limit.
        while bytes > budget {
            let unused = cache.lazy.filter { !self.layers.contains($0.key) }.min { a, b in
                if a.key.preview != b.key.preview { return !a.key.preview }
                return a.value.used < b.value.used
            }
            let victim: Tile
            if let unused {
                victim = unused.key
            } else if bytes > Tile.budget, let fallback = layers.first(where: { !pinned.contains($0) }) {
                victim = fallback
                layers.removeAll { $0 == fallback }
            } else {
                break
            }
            cache[victim] = nil
            bytes -= victim.bytes
        }
    }
}
