import Flutter
import PDFKit

/// The text of a page, with a box for every UTF-16 unit of it.
struct FPVPageText {
    /// Text past this many units on one page is left out, like in the Rust engine.
    static let maxUnits = 2_000_000

    let text: String
    /// Left, top, right and bottom of every box, in points from the top left corner
    /// of the page as it is shown. Units that draw nothing have four zeros.
    let edges: [Float]

    /// What Dart reads.
    var map: [String: Any] {
        ["text": text, "boxes": FlutterStandardTypedData(float32: edges.withUnsafeBufferPointer { Data(buffer: $0) })]
    }

    /// Reads `page`, or returns nil once `isCancelled` says so.
    static func read(_ page: PDFPage, isCancelled: () -> Bool) -> FPVPageText? {
        var units = Array((page.string ?? "").utf16.prefix(maxUnits))
        if let last = units.last, UTF16.isLeadSurrogate(last) { units.removeLast() }
        guard var boxes = boxes(of: units, on: page, isCancelled: isCancelled) else { return nil }
        shareBoxesOfLigatures(in: units, &boxes)
        // PDFKit writes a zero for a code its font does not know.
        let text = String(decoding: units.map { $0 == 0 ? space : $0 }, as: UTF16.self)
        return FPVPageText(
            text: text,
            edges: boxes.flatMap { [$0.minX, $0.minY, $0.maxX, $0.maxY].map(Float.init) }
        )
    }

    /// Asks for one unit at a time as a selection. `characterBounds(at:)` counts
    /// glyphs instead: neither line ends nor the second unit of a pair.
    private static func boxes(
        of units: [UInt16], on page: PDFPage, isCancelled: () -> Bool
    ) -> [CGRect]? {
        let toDisplay = page.displayTransform(for: .cropBox).inverted()
        var boxes: [CGRect] = []
        boxes.reserveCapacity(units.count)
        let chunk = 1024
        for start in stride(from: 0, to: units.count, by: chunk) {
            if isCancelled() { return nil }
            autoreleasepool {
                for index in start..<min(start + chunk, units.count) {
                    // PDFKit selects the character before a line end instead of it.
                    guard !isLineEnd(units[index]),
                          let selection = page.selection(for: NSRange(location: index, length: 1))
                    else {
                        boxes.append(.zero)
                        continue
                    }
                    let bounds = selection.bounds(for: page)
                    let draws = !bounds.isEmpty && !bounds.isInfinite
                    boxes.append(draws ? bounds.applying(toDisplay) : .zero)
                }
            }
        }
        return boxes
    }

    /// Gives each character of a glyph that stands for several, such as "ffi", its
    /// part of the box, in the direction the line runs.
    private static func shareBoxesOfLigatures(in units: [UInt16], _ boxes: inout [CGRect]) {
        var start = 0
        while start < units.count {
            let glyph = boxes[start]
            let end = boxes[start...].firstIndex { $0 != glyph } ?? units.count
            defer { start = end }
            guard end - start > 1, !glyph.isEmpty else { continue }
            let characters = String(decoding: units[start..<end], as: UTF16.self)
            let count = characters.count
            guard count > 1 else { continue }

            var step = CGVector(dx: 1, dy: 0)
            if start > 0, !boxes[start - 1].isEmpty {
                step = CGVector(dx: glyph.midX - boxes[start - 1].midX, dy: glyph.midY - boxes[start - 1].midY)
            } else if end < units.count, !boxes[end].isEmpty {
                step = CGVector(dx: boxes[end].midX - glyph.midX, dy: boxes[end].midY - glyph.midY)
            }
            let isHorizontal = abs(step.dx) >= abs(step.dy)
            let isReversed = isHorizontal ? step.dx < 0 : step.dy < 0
            let size = isHorizontal
                ? CGSize(width: glyph.width / CGFloat(count), height: glyph.height)
                : CGSize(width: glyph.width, height: glyph.height / CGFloat(count))
            var unit = start
            for (position, character) in characters.enumerated() {
                let place = CGFloat(isReversed ? count - 1 - position : position)
                let part = CGRect(
                    x: glyph.minX + (isHorizontal ? place * size.width : 0),
                    y: glyph.minY + (isHorizontal ? 0 : place * size.height),
                    width: size.width, height: size.height
                )
                for _ in character.utf16 {
                    boxes[unit] = part
                    unit += 1
                }
            }
        }
    }

    private static let space: UInt16 = 0x20

    private static func isLineEnd(_ unit: UInt16) -> Bool {
        unit == 0x0A || unit == 0x0D
    }
}
