import PDFKit
import UIKit

/// A highlight or marker of the app, in PDF points from the top left corner of
/// the page as it is shown.
enum FPVPageMark: Equatable {
    case highlight(rects: [CGRect], color: UIColor)
    case marker(center: CGPoint, radius: CGFloat, color: UIColor)

    /// Reads `PdfAnnotation.toMap` of Dart into the marks of each page, skipping
    /// kinds this version does not know.
    static func marks(from annotations: Any?) -> [Int: [FPVPageMark]] {
        var marks: [Int: [FPVPageMark]] = [:]
        for case let map as [String: Any] in annotations as? [Any] ?? [] {
            guard let page = (map["page"] as? NSNumber)?.intValue, let mark = FPVPageMark(map) else { continue }
            marks[page, default: []].append(mark)
        }
        return marks
    }

    private init?(_ map: [String: Any]) {
        guard let argb = (map["color"] as? NSNumber)?.uint32Value else { return nil }
        let component = { (shift: UInt32) in CGFloat((argb >> shift) & 0xFF) / 255 }
        let color = UIColor(
            red: component(16), green: component(8), blue: component(0), alpha: component(24)
        )
        let number = { (key: String) in (map[key] as? NSNumber).map { CGFloat($0.doubleValue) } }
        switch map["type"] as? String {
        case "highlight":
            let rects = (map["rects"] as? [[NSNumber]] ?? []).filter { $0.count == 4 }.map { sides in
                CGRect(
                    x: sides[0].doubleValue,
                    y: sides[1].doubleValue,
                    width: sides[2].doubleValue - sides[0].doubleValue,
                    height: sides[3].doubleValue - sides[1].doubleValue
                )
            }
            self = .highlight(rects: rects, color: color)
        case "marker":
            guard let x = number("x"), let y = number("y"), let radius = number("radius") else { return nil }
            self = .marker(center: CGPoint(x: x, y: y), radius: radius, color: color)
        default:
            return nil
        }
    }

    /// Draws in `context`, where one unit is a point.
    func draw(in context: CGContext) {
        switch self {
        case let .highlight(rects, color):
            // One path, so that lines that overlap are not darker there.
            context.addRects(rects)
            context.setFillColor(color.cgColor)
            context.fillPath()
        case let .marker(center, radius, color):
            let disc = CGRect(x: center.x, y: center.y, width: 0, height: 0)
                .insetBy(dx: -radius * 0.9, dy: -radius * 0.9)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: disc)
            context.setStrokeColor(UIColor.white.cgColor)
            context.setLineWidth(radius * 0.2)
            context.strokeEllipse(in: disc)
        }
    }
}

extension PDFPage {
    /// The size of `box` as shown: width and height swap for a page rotated by
    /// 90° or 270°.
    func shownSize(for box: PDFDisplayBox) -> CGSize {
        let bounds = bounds(for: box)
        let quarterTurns = ((rotation % 360) + 360) % 360 / 90
        return quarterTurns % 2 == 1
            ? CGSize(width: bounds.height, height: bounds.width)
            : bounds.size
    }

    /// Turns a place on the page as it is shown, counted from its top left corner,
    /// into the coordinates of the PDF, which know nothing of the crop box and
    /// `/Rotate`.
    func displayTransform(for box: PDFDisplayBox) -> CGAffineTransform {
        let bounds = bounds(for: box)
        switch ((rotation % 360) + 360) % 360 {
        case 90:
            return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: bounds.minX, ty: bounds.minY)
        case 180:
            return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: bounds.maxX, ty: bounds.minY)
        case 270:
            return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: bounds.maxX, ty: bounds.maxY)
        default:
            return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: bounds.minX, ty: bounds.maxY)
        }
    }
}
