import CoreGraphics
import Foundation
import IOSurface

struct LayoutOptions: Equatable {
    var horizontal = false
    var paging = false
    var rtl = false
    var fit = "width"
}

struct PageLayout {
    let frames: [CGRect]
    let size: CGSize
    let options: LayoutOptions
    private let starts: [CGFloat]
    private let viewport: CGSize

    init(pages: [CGSize], width: CGFloat, spacing: CGFloat, height: CGFloat = 0,
         options: LayoutOptions = LayoutOptions()) {
        self.options = options
        viewport = CGSize(width: width, height: height)
        let horizontal = options.horizontal
        var cursor: CGFloat = 0
        var cross: CGFloat = 0
        var positions = [CGFloat]()
        var rects = [CGRect](repeating: .zero, count: pages.count)
        for slot in pages.indices {
            let index = horizontal && options.rtl ? pages.count - 1 - slot : slot
            let page = pages[index]
            let w = width / page.width
            let h = height / page.height
            let scale = options.fit == "height" ? h : options.fit == "page" ? min(w, h) : w
            let scaled = CGSize(width: page.width * scale, height: page.height * scale)
            let length = horizontal ? scaled.width : scaled.height
            let extent = options.paging ? max(length, horizontal ? width : height) : length
            let start = cursor + (extent - length) / 2
            positions.append(start)
            let origin = horizontal ? CGPoint(x: start, y: 0) : CGPoint(x: 0, y: start)
            rects[index] = CGRect(origin: origin, size: scaled)
            cursor += extent + spacing
            cross = max(cross, horizontal ? scaled.height : scaled.width)
        }
        starts = positions
        frames = rects.map { rect in
            horizontal ? rect.offsetBy(dx: 0, dy: (cross - rect.height) / 2)
                       : rect.offsetBy(dx: (cross - rect.width) / 2, dy: 0)
        }
        size = horizontal ? CGSize(width: cursor - spacing, height: cross)
                          : CGSize(width: cross, height: cursor - spacing)
    }

    private func mirror(_ index: Int) -> Int {
        options.horizontal && options.rtl ? frames.count - 1 - index : index
    }

    private func slot(at position: CGFloat) -> Int {
        var low = 0
        var high = frames.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= position { low = mid } else { high = mid - 1 }
        }
        return low
    }

    func page(at position: CGFloat) -> Int { mirror(slot(at: position)) }

    func visible(in rect: CGRect) -> [Int] {
        let first = slot(at: options.horizontal ? rect.minX : rect.minY)
        let last = slot(at: options.horizontal ? rect.maxX : rect.maxY)
        return (first...last).map(mirror).filter { !frames[$0].intersection(rect).isEmpty }
    }

    func point(_ location: CGPoint, pages: [CGSize]) -> (Int, CGPoint)? {
        let index = page(at: options.horizontal ? location.x : location.y)
        let frame = frames[index]
        guard frame.contains(location) else { return nil }
        let scale = pages[index].width / frame.width
        return (index, CGPoint(x: (location.x - frame.minX) * scale, y: (location.y - frame.minY) * scale))
    }

    func rest(_ page: Int, _ proposed: CGFloat, zoom: CGFloat) -> CGFloat {
        let frame = frames[page]
        let start = (options.horizontal ? frame.minX : frame.minY) * zoom
        let length = (options.horizontal ? frame.width : frame.height) * zoom
        let extent = options.horizontal ? viewport.width : viewport.height
        let extra = length - extent
        let position = extra <= 0 ? start + extra / 2 : max(start, min(start + extra, proposed))
        let overflow = (options.horizontal ? size.width : size.height) * zoom - extent
        return overflow < 0 ? overflow / 2 : min(overflow, max(0, position))
    }

    func snapped(from page: Int, proposed: CGFloat, zoom: CGFloat) -> CGFloat {
        let edge = rest(page, proposed, zoom: zoom)
        let threshold = (options.horizontal ? viewport.width : viewport.height) / 4
        let step = proposed > edge + threshold ? 1 : proposed < edge - threshold ? -1 : 0
        let slot = min(frames.count - 1, max(0, mirror(page) + step))
        return rest(mirror(slot), edge, zoom: zoom)
    }
}

struct Tile: Hashable {
    let page: Int
    let scale: CGFloat
    let x, y, width, height: Int
    let preview: Bool
    var rowBytes: Int { IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4) }
    var bytes: Int { rowBytes * height }
    static let budget = 48 * 1024 * 1024

    static func historyBytes(size: CGSize, density: CGFloat) -> Int {
        let screen = Tile(page: 0, scale: density, x: 0, y: 0, width: Int(size.width * density),
                          height: Int(size.height * density), preview: true)
        return min(budget, screen.bytes)
    }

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
            let fit = layout.frames[index].width * density / size.width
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
