import CoreGraphics
import Foundation

@main
struct EngineTests {
    @MainActor
    static func main() async throws {
        let folder = URL(fileURLWithPath: "../flutter_pdfview/example/assets", isDirectory: true)
        let url = folder.appendingPathComponent("demo-text.pdf")
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("PDF \(UUID().uuidString).pdf")
        try FileManager.default.copyItem(at: url, to: copy)
        let source = PdfSource(copy.absoluteString)
        let doc = try await source.open(password: nil)
        try FileManager.default.removeItem(at: copy)
        let text = try doc.text(0)
        precondition(text == "Alpha searchable Beta" && doc.pages.count == 3)
        let second = try await source.open(password: nil)
        precondition(second.pages == doc.pages)
        let secured = PdfSource(folder.appendingPathComponent("demo-protected.pdf").path)
        do {
            _ = try await secured.open(password: nil)
            fatalError("Expected password error")
        } catch let failure as PdfFailure {
            precondition(failure.code == "passwordMissing")
        }
        let unlocked = try await secured.open(password: "hunter2")
        precondition(unlocked.pages.count == 2)

        let guide = try await PdfSource(folder.appendingPathComponent("demo-outline.pdf").path).open(password: nil)
        let outline = try guide.query("outline", page: 0)
        let links = try guide.query("links", page: 0)
        precondition(outline.contains("Growth rings") && links.contains("https://example.com/"))
        let book = PageLayout(pages: doc.pages, width: 400, spacing: 20, height: 800,
                              options: LayoutOptions(horizontal: true, paging: true, rtl: true, fit: "page"))
        precondition(book.frames[0].minX == 840 && book.frames[2].minX == 0)
        precondition(book.snapped(from: 0, proposed: 580, zoom: 1) == 420)
        precondition(book.point(CGPoint(x: 1040, y: 100), pages: doc.pages)?.0 == 0)
        precondition(book.visible(in: CGRect(x: 420, y: 0, width: 400, height: 800)) == [1])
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
        let renderer = PageRenderer()
        renderer.reset(doc)
        renderer.update(tiles)
        renderer.update([])
        renderer.update(tiles)
        for _ in 0..<500 {
            if tiles.allSatisfy({ renderer.image(for: $0) != nil }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        for tile in tiles {
            let image = renderer.image(for: tile)!
            precondition(image.width == tile.width && image.height == tile.height)
        }
        let next = Tile.plan(layout: layout, pages: doc.pages, visible: visible, viewport: rect,
                             density: 2, zoom: 3.2)
        renderer.update(next, zooming: true)
        precondition(tiles.allSatisfy { renderer.layers.contains($0) })
        renderer.update(next)
        precondition(tiles.allSatisfy { renderer.layers.contains($0) })
        for _ in 0..<500 {
            if next.allSatisfy({ renderer.image(for: $0) != nil }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(Set(renderer.layers) == Set(next))
        precondition(renderer.bytes <= Tile.budget)
        renderer.reset(nil)
        precondition(renderer.image(for: tiles[0]) == nil)
        if CommandLine.arguments.count > 1 {
            let remote = try await PdfSource(CommandLine.arguments[1]).open(password: nil)
            precondition(remote.pages.count == 6)
        }
        print("Swift host checks passed")
    }
}
