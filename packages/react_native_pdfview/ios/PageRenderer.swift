import Compression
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
        let image = try render(tile, order: 0, dark: dark).image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw PdfFailure("memory", "Could not allocate image")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw PdfFailure("internal", "Could not encode PNG") }
        return #"{"width":\#(width),"height":\#(Int(height)),"uri":"data:image/png;base64,\#(data.base64EncodedString())"}"#
    }

    func render(_ tile: Tile, order: UInt32, dark: Bool) throws -> TileImage {
        try TileImage(tile) { bytes in
            try draw(tile, order: order, dark: dark, into: bytes)
        }
    }
}

struct TileImage {
    let image: CGImage
    private let pixels: Data

    init(_ tile: Tile, fill: (UnsafeMutablePointer<UInt8>) throws -> Void) throws {
        let failure = PdfFailure("memory", "Could not allocate a PDF tile")
        guard let buffer = malloc(tile.bytes) else { throw failure }
        do {
            try fill(buffer.assumingMemoryBound(to: UInt8.self))
        } catch {
            free(buffer)
            throw error
        }
        pixels = Data(bytesNoCopy: buffer, count: tile.bytes, deallocator: .free)
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: tile.width, height: tile.height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: tile.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: alpha, provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { throw failure }
        self.image = image
    }

    func compressed() -> Data? {
        let capacity = pixels.count / 2
        guard let output = malloc(capacity) else { return nil }
        defer { free(output) }
        let size = pixels.withUnsafeBytes { bytes in
            compression_encode_buffer(output.assumingMemoryBound(to: UInt8.self), capacity,
                                      bytes.bindMemory(to: UInt8.self).baseAddress!, bytes.count, nil, COMPRESSION_LZ4_RAW)
        }
        return size > 0 ? Data(bytes: output, count: size) : nil
    }

    init(_ tile: Tile, compressed: Data) throws {
        try self.init(tile) { output in
            let size = compressed.withUnsafeBytes { bytes in
                compression_decode_buffer(output, tile.bytes, bytes.bindMemory(to: UInt8.self).baseAddress!,
                                          bytes.count, nil, COMPRESSION_LZ4_RAW)
            }
            guard size == tile.bytes else { throw PdfFailure("internal", "Could not restore a PDF tile") }
        }
    }
}

@MainActor
final class PageRenderer {
    private enum Content {
        case bitmap(TileImage)
        case compressed(Data)
    }

    private struct Entry {
        var content: Content
        var used: UInt64
    }

    private var idle: Task<Void, Never>?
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
        reported.removeAll()
        expandedBytes = 0
        order = 0
    }

    func discardHistory() {
        idle?.cancel()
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
        idle?.cancel()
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

    func image(for tile: Tile) -> CGImage? {
        switch cache[tile]?.content {
        case .bitmap(let bitmap): return bitmap.image
        case .compressed(let data):
            guard let bitmap = try? TileImage(tile, compressed: data) else {
                cache[tile] = nil
                expandedBytes -= tile.bytes
                pump()
                return nil
            }
            cache[tile]?.content = .bitmap(bitmap)
            return bitmap.image
        case nil: return nil
        }
    }

    func compactWhenIdle() {
        guard jobs.isEmpty else { return }
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let keys = self?.cache.keys.filter(\.preview) else { return }
            for tile in keys {
                guard !Task.isCancelled else { return }
                guard case .bitmap(let bitmap) = self?.cache[tile]?.content else { continue }
                let compressed = await Task.detached(priority: .utility) { bitmap.compressed() }.value
                guard !Task.isCancelled else { return }
                if let compressed { self?.cache[tile]?.content = .compressed(compressed) }
            }
        }
    }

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
                    return try document.render(tile, order: sequence, dark: night)
                }
                await self?.finish(tile, result)
            }
        }
    }

    private func finish(_ tile: Tile, _ result: Result<TileImage, Error>) {
        jobs[tile] = nil
        defer { pump() }
        guard !Task.isCancelled, pinned.contains(tile) else { return }
        switch result {
        case .failure(let error):
            failed.insert(tile)
            if reported.insert(tile.page).inserted { onFailure?(.from(error)) }
        case .success(let image):
            cache[tile] = Entry(content: .bitmap(image), used: clock)
            expandedBytes += tile.bytes
            selectLayers()
            trim()
            onImage?()
        }
    }

    private func trim() {
        // Keep visible fallback layers until their replacements arrive, up to the hard limit.
        while expandedBytes > budget {
            let unused = cache.lazy.filter { !self.layers.contains($0.key) }.min { a, b in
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
