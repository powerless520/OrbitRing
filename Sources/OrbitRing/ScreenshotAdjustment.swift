import SwiftUI
import AppKit

extension ScreenshotMark {
    static let textOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    var attributedText: NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: width, weight: .semibold),
            .foregroundColor: NSColor(color).withAlphaComponent(1)
        ])
    }

    // Hit testing must agree with the original text layout, even after another crop.
    func frame(in area: CGRect) -> CGRect {
        switch tool {
        case .text:
            guard let anchor = points.first else { return .zero }
            let size = attributedText.boundingRect(with: area.size, options: Self.textOptions).integral.size
            return CGRect(x: max(area.minX, min(anchor.x, area.maxX - size.width)),
                          y: max(area.minY, min(anchor.y, area.maxY - size.height)),
                          width: size.width, height: size.height)
        case .pen: return path.boundingRect
        default: return bounds
        }
    }

    func handles(in area: CGRect) -> [CGPoint] {
        switch tool {
        case .crop: return []
        case .arrow: return points
        default:
            let box = frame(in: area)
            let end = CGPoint(x: box.maxX, y: box.maxY)
            return tool == .text ? [end] : [box.origin, end]
        }
    }

    func contains(_ point: CGPoint, in area: CGRect, tolerance: CGFloat) -> Bool {
        switch tool {
        case .crop: return false
        case .arrow, .pen, .rectangle:
            return path.cgPath.copy(strokingWithWidth: width + 2 * tolerance,
                                    lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        default: return frame(in: area).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    func adjusted(from start: CGPoint, to end: CGPoint, handle: Int?, in area: CGRect, visible: CGRect) -> Self {
        var mark = self
        let box = frame(in: area)
        let dx = end.x - start.x, dy = end.y - start.y
        if let handle {
            switch tool {
            case .crop: break
            case .arrow:
                let other = points[1 - handle]
                if hypot(end.x - other.x, end.y - other.y) >= 2 { mark.points[handle] = end }
            case .text:
                let length = max(1, hypot(box.width, box.height))
                let ratio = 1 + (dx * box.width + dy * box.height) / (length * length)
                mark.width = min(max(width, visible.height * 0.8), max(min(width, 4), width * ratio))
                mark.points = [box.origin]
            case .pen, .rectangle, .mosaic, .cover:
                let fixed = handles(in: area)[1 - handle]
                let delta = handle == 0 ? -1.0 : 1.0
                let w = max(2, (end.x - fixed.x) * delta)
                let h = max(2, (end.y - fixed.y) * delta)
                mark.points = points.map { p in
                    CGPoint(x: fixed.x + (p.x - fixed.x) * w / max(1, box.width),
                            y: fixed.y + (p.y - fixed.y) * h / max(1, box.height))
                }
            }
        } else {
            // A partly cropped mark must not jump when the user starts moving it.
            let x = min(max(0, visible.maxX - box.maxX), max(min(0, visible.minX - box.minX), dx))
            let y = min(max(0, visible.maxY - box.maxY), max(min(0, visible.minY - box.minY), dy))
            mark.points = (tool == .text ? [box.origin] : points).map { CGPoint(x: $0.x + x, y: $0.y + y) }
        }
        return mark
    }

    // Resample a moved mask from its new location. Never stretch pixels from its previous location.
    @MainActor static func replacing(_ index: Int, with mark: Self, in marks: [Self], image: CGImage) -> [Self]? {
        guard marks.indices.contains(index) else { return nil }
        var result = marks
        result[index] = mark
        for i in index..<result.count where result[i].tool == .mosaic {
            let prefix = Array(result.prefix(i))
            // Replay earlier masks in order, but only allocate the pixels this mosaic samples.
            // Coordinates stay in the original image even when a crop separates two layers.
            let sample = result[i].bounds
            guard let base = render(image, prefix, in: sample),
                  result[i].pixelate(base, viewport: sample) else { return nil }
        }
        return result
    }
}

struct MarkAdjustment {
    let index: Int
    let handle: Int?
    let area: CGRect
    var mark: ScreenshotMark
}

// Handle Return inside the text system so input methods can finish composing first.
final class MarkTextView: NSTextView {
    var submit: () -> Void = {}
    var changed: (String) -> Void = { _ in }
    override func didChangeText() {
        super.didChangeText()
        changed(string)
    }
    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode), !hasMarkedText() {
            if event.modifierFlags.contains(.shift) { insertNewline(nil) }
            else { submit() }
            return
        }
        super.keyDown(with: event)
    }
}

struct MarkTextInput: NSViewRepresentable {
    @Binding var value: String
    let submit: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let input = MarkTextView(frame: scroll.contentView.bounds)
        input.isRichText = false
        input.allowsUndo = true
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainer?.widthTracksTextView = true
        input.font = .systemFont(ofSize: 16)
        input.string = value
        input.changed = { value = $0 }
        scroll.documentView = input
        DispatchQueue.main.async { input.window?.makeFirstResponder(input) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? MarkTextView)?.submit = submit
    }
}
