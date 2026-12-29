import CoreGraphics
import Foundation
import ImageIO

private func rawSource(_ uri: String) -> PdfSource {
    let data = try! JSONEncoder().encode(["kind": "raw", "uri": uri])
    return PdfSource(String(decoding: data, as: UTF8.self))
}

private func testAssets() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let folder = root.appendingPathComponent("App.bundle")
    let book = folder.appendingPathComponent("books/a b.pdf")
    try fm.createDirectory(at: book.deletingLastPathComponent(), withIntermediateDirectories: true)
    let outside = root.appendingPathComponent("secret.pdf")
    try Data([1]).write(to: book)
    try Data([2]).write(to: outside)
    try fm.createSymbolicLink(at: folder.appendingPathComponent("alias.pdf"), withDestinationURL: outside)
    let bundle = Bundle(url: folder)!
    let asset = try bundledAsset(URL(string: "asset:///books/a%20b.pdf")!, in: bundle)
    precondition(asset.path == book.resolvingSymlinksInPath().path)
    for path in ["/..%2Fsecret.pdf", "/books/%2e%2e/secret.pdf", "/books%2Fa%20b.pdf",
                 "/books/..%5Csecret.pdf", "/./alias.pdf", "/alias.pdf", "foreign/books/a%20b.pdf"] {
        precondition((try? bundledAsset(URL(string: "asset://" + path)!, in: bundle)) == nil, path)
    }
}

@main
struct EngineTests {
    @MainActor
    static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "--network" {
            return try await testNetwork(CommandLine.arguments[2])
        }
        try testAssets()
        let folder = URL(fileURLWithPath: "../flutter_pdfview/example/assets", isDirectory: true)
        let url = folder.appendingPathComponent("demo-text.pdf")
        let brace = "{report-\(UUID().uuidString)}.pdf"
        try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: brace))
        defer { try? FileManager.default.removeItem(atPath: brace) }
        let braceDoc = try await rawSource(brace).open(password: nil)
        precondition(braceDoc.pages.count == 3)
        for value in [#"{"kind":"http","uri":"file:///tmp/doc.pdf"}"#, #"{"uri":"file:///tmp/doc.pdf"}"#] {
            do {
                _ = try await PdfSource(value).open(password: nil)
                fatalError("Unexpected HTTP source")
            } catch let failure as PdfFailure { precondition(failure.code == "argument") }
        }
        let data = try Data(contentsOf: url).base64EncodedString()
        let bytes = try await rawSource("data:application/pdf;base64," + data).open(password: nil)
        precondition(bytes.pages.count == 3)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("PDF \(UUID().uuidString).pdf")
        try FileManager.default.copyItem(at: url, to: copy)
        let source = rawSource(copy.absoluteString)
        let doc = try await source.open(password: nil)
        try FileManager.default.removeItem(at: copy)
        let text = try doc.text(0)
        precondition(text == "Alpha searchable Beta" && doc.pages.count == 3)
        let second = try await source.open(password: nil)
        precondition(second.pages == doc.pages)
        let secured = rawSource(folder.appendingPathComponent("demo-protected.pdf").path)
        do {
            _ = try await secured.open(password: nil)
            fatalError("Expected password error")
        } catch let failure as PdfFailure {
            precondition(failure.code == "passwordMissing")
        }
        let unlocked = try await secured.open(password: "hunter2")
        precondition(unlocked.pages.count == 2)

        let guide = try await rawSource(folder.appendingPathComponent("demo-outline.pdf").path).open(password: nil)
        let outline = try guide.query("outline", page: 0)
        let links = try guide.query("links", page: 0)
        precondition(outline.contains("Growth rings") && links.contains("https://example.com/"))
        let book = PageLayout(pages: doc.pages, width: 400, spacing: 20, height: 800,
                              options: LayoutOptions(horizontal: true, paging: true, rtl: true, fit: "page"))
        precondition(book.frames[0].minX == 840 && book.frames[2].minX == 0)
        precondition(book.snapped(from: 0, proposed: 580, zoom: 1) == 420)
        precondition(book.point(CGPoint(x: 1040, y: 100), pages: doc.pages)?.0 == 0)
        precondition(book.visible(in: CGRect(x: 420, y: 0, width: 400, height: 800)) == [1])
        for horizontal in [false, true] {
            let pages = Array(repeating: CGSize(width: 400, height: 400), count: 2)
            let spread = PageLayout(pages: pages, width: 400, spacing: 20, height: 400,
                                    options: LayoutOptions(horizontal: horizontal, paging: true))
            precondition(spread.snapped(from: 0, proposed: 1, zoom: 0.5) == 0)
            precondition(spread.snapped(from: 1, proposed: 9, zoom: 0.5) == 10)
            precondition(spread.rest(0, -5, zoom: 0.25) == -97.5)
            precondition(spread.rest(1, 400, zoom: 0.75) == 215)
        }
        let png = try doc.thumbnail(page: 0, width: 306, dark: false)
        let inverted = try doc.thumbnail(page: 0, width: 306, dark: true)
        precondition(png.contains("data:image/png;base64,iVBOR") && png != inverted)
        let thumbnail = try JSONSerialization.jsonObject(with: Data(png.utf8)) as! [String: Any]
        let uri = thumbnail["uri"] as! String
        let payload = Data(base64Encoded: String(uri.dropFirst("data:image/png;base64,".count)))!
        let encoded = CGImageSourceCreateWithData(payload as CFData, nil)!
        let decoded = CGImageSourceCreateImageAtIndex(encoded, 0, nil)!
        precondition(decoded.width == 306 && decoded.height == 396)
        precondition(thumbnail["width"] as? Int == decoded.width && thumbnail["height"] as? Int == decoded.height)
        do {
            _ = try doc.thumbnail(page: 0, width: 99999, dark: false)
            fatalError("Unbounded thumbnail")
        } catch let failure as PdfFailure {
            precondition(failure.code == "argument")
        }
        let layout = PageLayout(pages: doc.pages, width: 306, spacing: 8)
        precondition(layout.frames[1].minY == 404)
        precondition(layout.point(CGPoint(x: 50, y: 400), pages: doc.pages) == nil)
        let hit = layout.point(CGPoint(x: 72, y: 434), pages: doc.pages)!
        precondition(hit.0 == 1 && hit.1 == CGPoint(x: 144, y: 60))
        let rect = CGRect(x: 18, y: 4, width: 102, height: 175)
        let visible = layout.visible(in: rect)
        precondition(visible == [0])
        let tiles = Tile.plan(layout: layout, pages: doc.pages, visible: visible, viewport: rect,
                              density: 2, zoom: 3)
        precondition(tiles.count == 7 && tiles.first!.preview)
        precondition(tiles[1].width == 512 && tiles[3].y == 512)
        precondition(tiles.reduce(0) { $0 + $1.bytes } <= Tile.budget)
        try await testTileHistory(doc)
        try testPadding(doc)
        try await testFallback(doc)
        try await testReturn(doc)
        try await testIdlePreviews(doc)
        let renderer = PageRenderer()
        renderer.reset(doc)
        renderer.update(tiles)
        renderer.update([])
        renderer.update(tiles)
        for _ in 0..<500 {
            if tiles.allSatisfy({ renderer.bitmap(for: $0) != nil }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        for tile in tiles {
            let surface = renderer.bitmap(for: tile)!.surface
            precondition(surface.width == tile.width && surface.height == tile.height)
        }
        let next = Tile.plan(layout: layout, pages: doc.pages, visible: visible, viewport: rect,
                             density: 2, zoom: 3.2)
        renderer.update(next, zooming: true)
        precondition(tiles.allSatisfy { renderer.layers.contains($0) })
        renderer.update(next)
        precondition(tiles.allSatisfy { renderer.layers.contains($0) })
        for _ in 0..<500 {
            if next.allSatisfy({ renderer.bitmap(for: $0) != nil }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(Set(renderer.layers) == Set(next))
        precondition(renderer.bytes <= Tile.budget)
        renderer.reset(nil)
        precondition(renderer.bitmap(for: tiles[0]) == nil)
        if CommandLine.arguments.count > 1 {
            let remote = try await rawSource(CommandLine.arguments[1]).open(password: nil)
            precondition(remote.pages.count == 6)
        }
        print("Swift host checks passed")
    }
}

@MainActor
private func testTileHistory(_ doc: Document) async throws {
    let view = CGSize(width: 153, height: 198)
    let history = Tile.historyBytes(size: view, density: 2)
    let tiles = doc.pages.indices.map {
        Tile(page: $0, scale: 0.5, x: 0, y: 0, width: 306, height: 396, preview: true)
    }
    let one = tiles[0].bytes
    precondition(history == one)
    precondition(Tile.historyBytes(size: CGSize(width: 2048, height: 2048), density: 3) == Tile.budget)
    let renderer = PageRenderer()
    renderer.reset(doc)
    for tile in tiles {
        renderer.update([tile], moving: true, historyBytes: history)
        for _ in 0..<500 {
            if renderer.bitmap(for: tile) != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(renderer.bitmap(for: tile) != nil)
    }
    precondition(renderer.bytes == one * 2 && renderer.bitmap(for: tiles[0]) == nil)
    let previous = renderer.bitmap(for: tiles[1])?.surface
    precondition(previous != nil)
    let detail = Tile(page: 2, scale: 1, x: 0, y: 0, width: 256, height: 256, preview: false)
    renderer.update([tiles[2], detail], moving: true, historyBytes: history)
    for _ in 0..<500 {
        if renderer.bitmap(for: detail) != nil { break }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    precondition(renderer.bitmap(for: detail) != nil)
    renderer.update([tiles[2]], moving: true, historyBytes: history)
    precondition(renderer.bitmap(for: detail) == nil && renderer.bitmap(for: tiles[1])?.surface === previous)
    renderer.update([tiles[1]], moving: true, historyBytes: history)
    precondition(renderer.layers == [tiles[1]] && renderer.bitmap(for: tiles[1])?.surface === previous)
    renderer.update([tiles[2]], moving: true, historyBytes: history)
    let current = renderer.bitmap(for: tiles[2])?.surface
    renderer.discardHistory()
    precondition(renderer.bytes == one && renderer.layers == [tiles[2]])
    renderer.suspend()
    renderer.suspend()
    precondition(renderer.bytes == one && renderer.document === doc)
    renderer.update([tiles[2]], moving: true, historyBytes: history)
    precondition(renderer.bitmap(for: tiles[2])?.surface === current)
    renderer.update(tiles, moving: true, historyBytes: 0)
    renderer.suspend()
    try await Task.sleep(nanoseconds: 50_000_000)
    precondition(renderer.layers == [tiles[2]] && renderer.bytes == one)
    renderer.reset(nil)
    precondition(renderer.document == nil && renderer.layers.isEmpty && renderer.bytes == 0)
}

@MainActor
private func wait(_ done: () -> Bool) async throws {
    for _ in 0..<500 {
        if done() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    preconditionFailure("Timed out")
}

private func pixels(_ bitmap: Bitmap) -> Data {
    let surface = bitmap.surface
    surface.lock(options: .readOnly, seed: nil)
    defer { surface.unlock(options: .readOnly, seed: nil) }
    var rows = Data()
    for y in 0..<surface.height {
        rows.append(Data(bytes: surface.baseAddress + y * surface.bytesPerRow, count: surface.width * 4))
    }
    return rows
}

/// A page whose sharper picture cannot be drawn keeps the one on screen.
@MainActor
private func testFallback(_ doc: Document) async throws {
    let shown = Tile(page: 0, scale: 0.5, x: 0, y: 0, width: 306, height: 396, preview: true)
    let broken = Tile(page: 0, scale: 1, x: 0, y: 0, width: 1_000_000, height: 792, preview: false)
    let renderer = PageRenderer()
    var failures = 0
    renderer.onFailure = { _ in failures += 1 }
    renderer.reset(doc)
    renderer.update([shown])
    try await wait { renderer.layers == [shown] }
    renderer.update([broken])
    try await wait { failures == 1 }
    try await Task.sleep(nanoseconds: 600_000_000)
    precondition(renderer.layers == [shown] && renderer.bitmap(for: shown) != nil)
}

/// A view that returns shows the restored picture, not a second copy of it.
@MainActor
private func testReturn(_ doc: Document) async throws {
    let tile = Tile(page: 0, scale: 0.5, x: 0, y: 0, width: 306, height: 396, preview: true)
    let renderer = PageRenderer()
    renderer.reset(doc)
    renderer.update([tile])
    try await wait { renderer.layers == [tile] }
    renderer.suspend(visible: false)
    try await wait { renderer.layers.isEmpty }
    renderer.update([tile])
    renderer.restore()
    let surface = renderer.bitmap(for: tile)!.surface
    try await Task.sleep(nanoseconds: 300_000_000)
    precondition(renderer.bitmap(for: tile)!.surface === surface)
}

/// A width that needs padded rows, to compare with the engine's own rows.
@MainActor
private func testPadding(_ doc: Document) throws {
    let tile = Tile(page: 0, scale: 0.5, x: 0, y: 0, width: 301, height: 396, preview: true)
    var expected = [UInt8](repeating: 0, count: tile.width * tile.height * 4)
    try expected.withUnsafeMutableBufferPointer { try doc.draw(tile, order: 0, dark: true, into: $0.baseAddress!) }
    for i in stride(from: 0, to: expected.count, by: 4) { expected.swapAt(i, i + 2) }
    let bitmap = try Bitmap(doc, tile, order: 0, dark: true)
    precondition(tile.bytes == bitmap.surface.bytesPerRow * tile.height)
    precondition(pixels(bitmap) == Data(expected))
    let restored = try Bitmap(tile, compressed: bitmap.compressed()!)
    precondition(pixels(restored) == Data(expected))
}

@MainActor
private func testIdlePreviews(_ doc: Document) async throws {
    let tiles = (0...1).map {
        Tile(page: $0, scale: 0.5, x: 0, y: 0, width: 306, height: 396, preview: true)
    }
    let one = tiles[0].bytes
    let renderer = PageRenderer()
    renderer.reset(doc)
    for dark in [false, true] {
        renderer.dark = dark
        renderer.update([tiles[0]], near: [tiles[1]], moving: true)
        try await wait { renderer.layers.count == 2 }
        let original = pixels(renderer.bitmap(for: tiles[1])!)
        try await Task.sleep(nanoseconds: 500_000_000)
        precondition(renderer.bytes == one * 2, "Compressed a page while the reader moved")
        renderer.update([tiles[0]], near: [tiles[1]])
        try await wait { renderer.bytes < one * 3 / 2 }
        precondition(renderer.layers == [tiles[0]] && renderer.bitmap(for: tiles[1]) == nil)
        renderer.update([tiles[0]], near: [tiles[1]], moving: true)
        try await wait { renderer.layers.count == 2 }
        precondition(pixels(renderer.bitmap(for: tiles[1])!) == original && renderer.bytes == one * 2)
        renderer.suspend()
        precondition(renderer.layers == [tiles[0]] && renderer.bytes == one)
        renderer.suspend(visible: false)
        try await wait { renderer.layers.isEmpty }
        precondition(renderer.bytes < one / 2)
        renderer.update([tiles[0]])
        renderer.restore()
        precondition(renderer.layers == [tiles[0]] && renderer.bytes == one)
    }
    renderer.update([tiles[0]], near: [tiles[1]])
    renderer.reset(nil)
    try await Task.sleep(nanoseconds: 500_000_000)
    precondition(renderer.bytes == 0 && renderer.layers.isEmpty)
}

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [String]()

    func append(_ status: String) {
        lock.lock()
        defer { lock.unlock() }
        values.append(status)
    }

    var last: String? {
        lock.lock()
        defer { lock.unlock() }
        return values.last
    }
}

private func testInterruptedStore(_ url: String) async throws {
    let fm = FileManager.default
    let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("fpv-downloads")
    try? fm.removeItem(at: folder)
    let source = NetworkSource(uri: url + "/replace", headers: ["X-PDF-Test": "reader"], cache: true)
    func read() async throws -> String {
        try await downloadPDF(source, identity: "replace", progress: { _, _, _ in }) { file, _ in
            try String(contentsOf: file, encoding: .utf8)
        }
    }
    let first = try await read()
    let index = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" }!
    let previous = try Data(contentsOf: index)
    let second = try await read()
    precondition(first == "one" && second == "two")
    // Recreate a restart with the previous index after the next body reached disk.
    try previous.write(to: index, options: .atomic)
    let recovered = try await read()
    precondition(recovered == "three", "Old validators accepted the replacement body: \(recovered)")
    let files = try fm.contentsOfDirectory(atPath: folder.path)
    precondition(files.filter { $0.hasSuffix(".pdf") }.count == 1)
}

private func testDelayedValidation(_ url: String) async throws {
    let source = NetworkSource(uri: url + "/delayed", headers: ["X-PDF-Test": "reader"], cache: true)
    @Sendable func read() async throws -> String {
        try await downloadPDF(source, identity: "delayed", progress: { _, _, _ in }) { file, _ in
            try String(contentsOf: file, encoding: .utf8)
        }
    }
    let first = try await read()
    precondition(first == "1")
    try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<2 { group.addTask { try await read() } }
        let replacement = try await group.next()
        precondition(replacement == "3")
        _ = try await URLSession.shared.data(from: URL(string: url + "/release")!)
        let retried = try await group.next()
        precondition(retried == "4", "Delayed 304 validated a different cache entry")
    }
}

private func testRevokedCopy(_ url: String) async throws {
    let source = NetworkSource(uri: url + "/revoked", headers: ["X-PDF-Test": "reader"], cache: true)
    func read(failing: Bool = false) async throws {
        try await downloadPDF(source, identity: "revoked", progress: { _, _, _ in }) { _, _ in
            if failing { throw PdfFailure("invalid", "Snapshot failed") }
        }
    }
    try await read()
    do {
        try await read(failing: true)
        fatalError("The snapshot should fail")
    } catch let failure as PdfFailure { precondition(failure.code == "invalid") }
    do {
        try await read()
        fatalError("A no-store answer left the previous copy available offline")
    } catch let failure as PdfFailure { precondition(failure.code == "network") }
}

private func testInterruptedRevocation(_ url: String) async throws {
    let source = NetworkSource(uri: url + "/cut", headers: ["X-PDF-Test": "reader"], cache: true)
    func read() async throws { try await downloadPDF(source, identity: "cut", progress: { _, _, _ in }) { _, _ in } }
    try await read()
    do {
        try await read()
        fatalError("An interrupted no-store answer opened the previous copy")
    } catch let failure as PdfFailure { precondition(failure.code == "network") }
}

private func testInterruptedDenial(_ url: String) async throws {
    let source = NetworkSource(uri: url + "/denied", headers: ["X-PDF-Test": "reader"], cache: true)
    func read() async throws { try await downloadPDF(source, identity: "denied", progress: { _, _, _ in }) { _, _ in } }
    try await read()
    do {
        try await read()
        fatalError("An interrupted denial opened the saved copy")
    } catch let failure as PdfFailure { precondition(failure.code == "network") }
}

private func testPendingStore(_ url: String) async throws {
    let source = NetworkSource(uri: url + "/pending", headers: ["X-PDF-Test": "reader"], cache: true)
    @Sendable func read() async throws -> String {
        try await downloadPDF(source, identity: "pending", progress: { _, _, _ in }) { file, _ in
            try String(contentsOf: file, encoding: .utf8)
        }
    }
    async let earlier = read()
    _ = try await URLSession.shared.data(from: URL(string: url + "/pending-started")!)
    let revoked = try await read()
    precondition(revoked == "2")
    _ = try await URLSession.shared.data(from: URL(string: url + "/release-pending")!)
    let late = try await earlier
    precondition(late == "1")
    do {
        _ = try await read()
        fatalError("A pending download restored a revoked copy")
    } catch let failure as PdfFailure { precondition(failure.code == "network") }
}

private func testAbandonedDownload(_ url: String) async throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("fpv-staging")
    try? fm.removeItem(at: folder)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let abandoned = folder.appendingPathComponent("abandoned"), active = folder.appendingPathComponent("active")
    let hoursAgo = [FileAttributeKey.modificationDate: Date(timeIntervalSinceNow: -7200)]
    for file in [abandoned, active] { try Data("pdf".utf8).write(to: file) }
    try fm.setAttributes(hoursAgo, ofItemAtPath: abandoned.path)
    let source = NetworkSource(uri: url + "/normal", headers: ["X-PDF-Test": "reader"], cache: false)
    for _ in 0..<2 {
        try await downloadPDF(source, identity: "", progress: { _, _, _ in }) { _, _ in }
        let left = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(left == ["active"], "Leftover downloads: \(left)")
        try fm.setAttributes(hoursAgo, ofItemAtPath: active.path)
    }
    try fm.removeItem(at: active)
}

func testNetwork(_ url: String) async throws {
    try await testAbandonedDownload(url)
    try await testRevokedCopy(url)
    try await testInterruptedRevocation(url)
    try await testInterruptedDenial(url)
    try await testPendingStore(url)
    try await testInterruptedStore(url)
    try await testDelayedValidation(url)
    precondition(sameOrigin(URL(string: "http://Example.org:80")!, URL(string: "http://example.org/path")!))
    precondition(sameOrigin(URL(string: "https://example.org:443")!, URL(string: "https://EXAMPLE.org")!))
    precondition(!sameOrigin(URL(string: "http://example.org:443")!, URL(string: "https://example.org")!))
    func network(_ path: String, log: ProgressLog) -> PdfSource {
        let json = #"{"kind":"http","uri":"\#(url)/\#(path)","headers":{"X-PDF-Test":"reader","Authorization":"explicit"},"cache":true}"#
        return PdfSource(json) { _, _, status in log.append(status) }
    }
    for (path, status) in [("normal", "validated"), ("same", "validated"), ("bounce", "downloaded"), ("offline", "offline"), ("private", "downloaded")] {
        for expected in ["downloaded", status] {
            let log = ProgressLog()
            let doc = try await network(path, log: log).open(password: nil)
            precondition(doc.pages.count == 3 && log.last == expected, "\(path) \(log.last ?? "nil")")
        }
    }
    for expected in ["downloaded", "validated", "downloaded"] {
        let log = ProgressLog()
        let doc = try await network("forget", log: log).open(password: nil)
        let text = try doc.text(0)
        precondition(text == "Alpha searchable Beta" && log.last == expected, "304 no-store: \(log.last ?? "nil")")
    }
    _ = try await network("switch", log: ProgressLog()).open(password: nil)
    do {
        _ = try await network("switch", log: ProgressLog()).open(password: nil)
        fatalError("The original URL validated a redirected PDF")
    } catch let failure as PdfFailure {
        precondition(failure.code == "network")
    }
    _ = try await network("reject", log: ProgressLog()).open(password: nil)
    do {
        _ = try await network("reject", log: ProgressLog()).open(password: nil)
        fatalError("HTTP errors must not serve old documents")
    } catch let failure as PdfFailure {
        precondition(failure.code == "network")
    }
    _ = try await network("cross", log: ProgressLog()).open(password: nil)
    do {
        _ = try await network("cross", log: ProgressLog()).open(password: nil)
        fatalError("Cross-origin 304 accepted")
    } catch let failure as PdfFailure {
        precondition(failure.code == "network")
    }
    let slow = network("slow", log: ProgressLog())
    try await Task.sleep(nanoseconds: 100_000_000)
    slow.cancel()
    do {
        _ = try await slow.open(password: nil)
        fatalError("Cancelled request opened")
    } catch is CancellationError {}
    let concurrent = NetworkSource(uri: url + "/race", headers: ["X-PDF-Test": "reader"], cache: true)
    @Sendable func refresh() async throws {
        _ = try await downloadPDF(concurrent, identity: "race", progress: { _, _, _ in }) { _, _ in 1 }
    }
    try await refresh()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<24 {
            group.addTask { for _ in 0..<5 { try await refresh() } }
        }
        try await group.waitForAll()
    }
    let fm = FileManager.default
    let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("fpv-downloads")
    for index in 0..<16 {
        _ = try await network("entry/\(index)", log: ProgressLog()).open(password: nil)
    }
    for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "pdf" {
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file.path)
    }
    let newest = ProgressLog()
    for _ in 0..<2 { _ = try await network("newest", log: newest).open(password: nil) }
    precondition(newest.last == "validated")
    let entries = try fm.contentsOfDirectory(atPath: folder.path)
    precondition(entries.filter { $0.hasSuffix(".pdf") }.count == 16)
    let cancelled = (0..<200).map { _ in
        Task.detached {
            while !Task.isCancelled { await Task.yield() }
            do {
                try await refresh()
                fatalError("Cancelled task opened a PDF")
            } catch is CancellationError {}
        }
    }
    for task in cancelled { task.cancel() }
    for task in cancelled { try await task.value }
    print("Redirect, cache, error, cancellation and 200 pre-cancelled opens passed")
}
