import CoreGraphics
import Foundation

extension Document {
    func image(_ tile: Tile, order: UInt32) throws -> CGImage {
        let allocationError = PdfFailure("memory", "Could not allocate a PDF tile")
        guard let bytes = malloc(tile.bytes) else { throw allocationError }
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: tile.bytes,
                                           releaseData: { _, ptr, _ in free(UnsafeMutableRawPointer(mutating: ptr)) }) else {
            free(bytes)
            throw allocationError
        }
        try draw(tile, order: order, into: bytes.assumingMemoryBound(to: UInt8.self))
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
    private(set) var wanted = [Tile]()
    private var pinned = Set<Tile>()
    private var jobs = [Tile: Task<Void, Never>]()
    private var failed = Set<Tile>()
    private var reported = Set<Int>()
    private var cache = [Tile: Entry]()
    private var bytes = 0
    private var clock: UInt64 = 0
    private var order: UInt32 = 0

    func reset(_ document: Document?) {
        update([])
        self.document = document
        cache.removeAll()
        reported.removeAll()
        bytes = 0
        order = 0
    }

    func update(_ tiles: [Tile]) {
        wanted = tiles
        pinned = Set(tiles)
        failed.formIntersection(pinned)
        for (tile, work) in jobs where !pinned.contains(tile) { work.cancel() }
        clock &+= 1
        for tile in tiles { cache[tile]?.used = clock }
        pump()
    }

    func image(for tile: Tile) -> CGImage? { cache[tile]?.image }

    private func pump() {
        guard let document else { return }
        for tile in wanted {
            if jobs.count == 2 { return }
            if cache[tile] != nil || jobs[tile] != nil || failed.contains(tile) { continue }
            order &+= 1
            let sequence = order
            jobs[tile] = Task.detached(priority: .userInitiated) { [weak self] in
                let result = Result {
                    try Task.checkCancellation()
                    return try document.image(tile, order: sequence)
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
            while bytes + tile.bytes > Tile.budget {
                let victim = cache.keys.filter { !pinned.contains($0) }
                    .min { cache[$0]!.used < cache[$1]!.used }
                guard let victim else { return }
                cache[victim] = nil
                bytes -= victim.bytes
            }
            cache[tile] = Entry(image: image, used: clock)
            bytes += tile.bytes
            onImage?()
        }
    }
}
