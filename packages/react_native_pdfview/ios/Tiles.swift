import CoreGraphics
import Foundation

struct PageLayout {
    let frames: [CGRect]
    let size: CGSize

    init(pages: [CGSize], width: CGFloat, spacing: CGFloat) {
        var top: CGFloat = 0
        frames = pages.map { page in
            let frame = CGRect(x: 0, y: top, width: width, height: width * page.height / page.width)
            top = frame.maxY + spacing
            return frame
        }
        size = CGSize(width: width, height: frames.last?.maxY ?? 0)
    }

    func page(at y: CGFloat) -> Int {
        var low = 0
        var high = frames.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if frames[mid].minY <= y { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func visible(in rect: CGRect) -> [Int] {
        let range = page(at: rect.minY)...page(at: rect.maxY)
        return range.filter { !frames[$0].intersection(rect).isEmpty }
    }

    func point(_ location: CGPoint, pages: [CGSize]) -> (Int, CGPoint)? {
        let index = page(at: location.y)
        let frame = frames[index]
        guard frame.contains(location) else { return nil }
        let scale = pages[index].width / frame.width
        return (index, CGPoint(x: location.x * scale, y: (location.y - frame.minY) * scale))
    }
}

struct Tile: Hashable {
    let page: Int
    let scale: CGFloat
    let x, y, width, height: Int
    let preview: Bool
    var bytes: Int { width * height * 4 }
    static let budget = 48 * 1024 * 1024

    var region: CGRect {
        CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale,
               width: CGFloat(width) / scale, height: CGFloat(height) / scale)
    }

    static func plan(layout: PageLayout, pages: [CGSize], visible: [Int], viewport: CGRect,
                     density: CGFloat, zoom: CGFloat) -> [Tile] {
        let edge = 512
        var remaining = budget
        var tiles = [Tile]()
        var details = [Int]()
        func add(_ tile: Tile) {
            guard tile.bytes <= remaining else { return }
            remaining -= tile.bytes
            tiles.append(tile)
        }
        func pixels(_ value: CGFloat) -> Int { max(1, Int(ceil(value - 0.00001))) }
        for index in visible {
            let size = pages[index]
            let fit = layout.size.width * density / size.width
            let width = ceil(size.width * fit)
            let height = ceil(size.height * fit)
            let whole = max(width, height) <= 4096 && width * height <= 2 * 1024 * 1024
            let scale = whole ? fit : min(fit, 768 / max(size.width, size.height))
            add(Tile(page: index, scale: scale, x: 0, y: 0,
                     width: pixels(size.width * scale), height: pixels(size.height * scale), preview: true))
            if fit * zoom > scale { details.append(index) }
        }
        for index in details {
            let frame = layout.frames[index]
            let clip = frame.intersection(viewport).offsetBy(dx: -frame.minX, dy: -frame.minY)
            let ratio = zoom * density
            let firstX = Int(max(0, clip.minX * ratio)) / edge * edge
            let firstY = Int(max(0, clip.minY * ratio)) / edge * edge
            let width = pixels(frame.width * ratio)
            let height = pixels(frame.height * ratio)
            for y in stride(from: firstY, to: min(height, pixels(clip.maxY * ratio)), by: edge) {
                for x in stride(from: firstX, to: min(width, pixels(clip.maxX * ratio)), by: edge) {
                    add(Tile(page: index, scale: frame.width * ratio / pages[index].width,
                             x: x, y: y, width: min(edge, width - x), height: min(edge, height - y),
                             preview: false))
                }
            }
        }
        return tiles
    }
}
