import UIKit

@MainActor
final class TextMarks {
    private struct Match {
        let index: Int
        let rect: CGRect
    }

    private struct Selection: Decodable {
        let page: Int
        let rects: [[CGFloat]]
        let copy: Bool
    }

    private var highlights = [Int: [Match]]()
    private var selection: Selection?
    private let start = UIView()
    private let end = UIView()
    private let copy = UIButton(type: .system)
    private var active = -1
    var action: ((String, CGPoint) -> Void)?

    func attach(to reader: UIView) {
        for (handle, label) in [(start, "Selection start"), (end, "Selection end")] {
            handle.bounds.size = CGSize(width: 40, height: 40)
            let dot = UIView(frame: CGRect(x: 14, y: 14, width: 12, height: 12))
            dot.backgroundColor = .systemBlue
            dot.layer.cornerRadius = 6
            handle.addSubview(dot)
            handle.accessibilityIdentifier = label
            handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:))))
            reader.addSubview(handle)
        }
        copy.setTitle("Copy", for: .normal)
        copy.accessibilityIdentifier = "pdf-copy"
        copy.setTitleColor(.white, for: .normal)
        copy.backgroundColor = UIColor(white: 0.12, alpha: 0.95)
        copy.layer.cornerRadius = 9
        copy.bounds.size = CGSize(width: 68, height: 36)
        copy.addTarget(self, action: #selector(copyPressed), for: .touchUpInside)
        reader.addSubview(copy)
        hideHandles()
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        guard let handle = pan.view, let reader = handle.superview else { return }
        action?(handle === start ? "start" : "end", pan.location(in: reader))
    }

    @objc private func copyPressed() { action?("copy", .zero) }

    func hideHandles() {
        start.isHidden = true
        end.isHidden = true
        copy.isHidden = true
    }

    func update(highlights json: String?, active: Int, handles: String?) {
        self.active = active
        if let json {
            highlights.removeAll()
            let values = try? JSONDecoder().decode([[CGFloat]].self, from: Data(json.utf8))
            for row in values ?? [] where row.count == 6 {
                let rect = CGRect(x: row[2], y: row[3], width: row[4] - row[2], height: row[5] - row[3])
                highlights[Int(row[0]), default: []].append(Match(index: Int(row[1]), rect: rect))
            }
        }
        if let handles {
            selection = try? JSONDecoder().decode(Selection.self, from: Data(handles.utf8))
            if selection == nil { hideHandles() }
        }
    }

    func position(visible: [Int], bounds: CGRect, project: (Int, CGPoint) -> CGPoint) {
        guard let selection, visible.contains(selection.page), let a = selection.rects.first,
              let b = selection.rects.last else { return hideHandles() }
        let first = project(selection.page, CGPoint(x: a[0], y: a[1]))
        let last = project(selection.page, CGPoint(x: b[2], y: b[3]))
        start.center = CGPoint(x: first.x, y: first.y - 5)
        end.center = CGPoint(x: last.x, y: last.y + 5)
        start.isHidden = false
        end.isHidden = false
        let x = project(selection.page, CGPoint(x: (a[0] + a[2]) / 2, y: 0)).x
        let y = first.y >= 56 ? first.y - 36 : last.y + 36
        copy.center = CGPoint(x: min(bounds.width - 36, max(36, x)), y: min(bounds.height - 18, max(18, y)))
        copy.isHidden = !selection.copy || last.y < 0 || first.y >= bounds.height || !bounds.contains(copy.center)
    }

    func draw(in context: CGContext, page: Int, rect: CGRect, scale: CGFloat) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scale, y: scale)
        for mark in highlights[page] ?? [] {
            let color = mark.index == active ? UIColor.systemOrange : .systemYellow
            context.setFillColor(color.withAlphaComponent(0.55).cgColor)
            context.fill(mark.rect)
        }
        if let selection, selection.page == page {
            context.setFillColor(UIColor.systemBlue.withAlphaComponent(0.3).cgColor)
            for box in selection.rects {
                context.fill(CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1]))
            }
            if let a = selection.rects.first, let b = selection.rects.last {
                context.setStrokeColor(UIColor.systemBlue.cgColor)
                context.setLineWidth(2 / scale)
                context.strokeLineSegments(between: [CGPoint(x: a[0], y: a[1]), CGPoint(x: a[0], y: a[3]),
                                                      CGPoint(x: b[2], y: b[1]), CGPoint(x: b[2], y: b[3])])
            }
        }
        context.restoreGState()
    }
}
