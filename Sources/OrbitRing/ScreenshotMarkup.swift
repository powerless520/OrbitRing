import SwiftUI
import AppKit

enum DrawingTool: String, CaseIterable {
    case arrow = "箭头", rectangle = "矩形", pen = "画笔", text = "文字"
    case mosaic = "马赛克", cover = "实色遮挡", crop = "裁剪"

    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .pen: return "pencil"
        case .text: return "textformat"
        case .mosaic: return "square.grid.3x3.fill"
        case .cover: return "rectangle.fill"
        case .crop: return "crop"
        }
    }

    var hint: String {
        switch self {
        case .text: return "点选文字位置，再输入内容"
        case .mosaic: return "拖动框选像素化区域。敏感信息请用实色遮挡"
        case .cover: return "拖动框选，用不透明色覆盖原图"
        case .crop: return "拖动框选要保留的区域，松开裁剪 · ⌘Z 撤销"
        default: return "在图上拖动绘制" + rawValue
        }
    }
}

/// All coordinates are original-image pixels from the top left, even after successive crops.
struct ScreenshotMark {
    let tool: DrawingTool
    let color: Color
    let width: CGFloat
    var points: [CGPoint]
    var text = ""
    var tiles: CGImage?

    var bounds: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                      width: abs(b.x - a.x), height: abs(b.y - a.y)).integral
    }

    var path: Path {
        Path { path in
            guard let start = points.first, let end = points.last else { return }
            switch tool {
            case .pen: path.addLines(points)
            case .arrow:
                path.move(to: start)
                path.addLine(to: end)
                let angle = atan2(end.y - start.y, end.x - start.x)
                let length = min(width * 5, hypot(end.x - start.x, end.y - start.y) * 0.45)
                for a in [angle - 0.55, angle + 0.55] {
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - length * cos(a), y: end.y - length * sin(a)))
                }
            default: path.addRect(bounds)
            }
        }
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // Sample the already edited image. Overlapping mosaics must never reveal a previous redaction.
    mutating func pixelate(_ current: CGImage, viewport: CGRect) -> Bool {
        let area = bounds.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
        let block = max(10, width * 4)
        let w = max(1, Int(area.width / block)), h = max(1, Int(area.height / block))
        guard let part = current.cropping(to: area), let small = Self.context(w, h) else { return false }
        small.interpolationQuality = .high
        small.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        tiles = small.makeImage()
        return tiles != nil
    }

    static func viewport(_ original: CGImage, _ marks: [Self]) -> CGRect {
        marks.last { $0.tool == .crop }?.bounds ?? CGRect(x: 0, y: 0, width: original.width, height: original.height)
    }

    // Preview, save, pin, OCR and clipboard all use this same flattened bitmap.
    @MainActor static func render(_ original: CGImage, _ marks: [Self]) -> CGImage? {
        guard !marks.isEmpty else { return original }
        let viewport = viewport(original, marks)
        guard let cropped = original.cropping(to: viewport),
              let canvas = context(cropped.width, cropped.height) else { return nil }
        canvas.draw(cropped, in: CGRect(origin: .zero, size: viewport.size))
        canvas.translateBy(x: -viewport.minX, y: viewport.maxY)
        canvas.scaleBy(x: 1, y: -1)
        canvas.setLineJoin(.round)
        canvas.setLineCap(.round)
        var area = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        for mark in marks {
            canvas.saveGState()
            defer { canvas.restoreGState() }
            let ink = NSColor(mark.color).withAlphaComponent(1)
            switch mark.tool {
            case .crop: area = mark.bounds
            case .cover:
                canvas.setShouldAntialias(false)
                canvas.setFillColor(ink.cgColor)
                canvas.fill(mark.bounds)
            case .mosaic:
                guard let tiles = mark.tiles else { return nil }
                canvas.interpolationQuality = .none
                canvas.translateBy(x: mark.bounds.minX, y: mark.bounds.maxY)
                canvas.scaleBy(x: 1, y: -1)
                canvas.draw(tiles, in: CGRect(origin: .zero, size: mark.bounds.size))
            case .text:
                guard let anchor = mark.points.first else { return nil }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
                defer { NSGraphicsContext.restoreGraphicsState() }
                let string = NSAttributedString(string: mark.text, attributes: [
                    .font: NSFont.systemFont(ofSize: mark.width, weight: .semibold), .foregroundColor: ink
                ])
                let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                let box = string.boundingRect(with: area.size, options: options).integral
                let origin = CGPoint(x: max(area.minX, min(anchor.x, area.maxX - box.width)),
                                     y: max(area.minY, min(anchor.y, area.maxY - box.height)))
                string.draw(with: CGRect(origin: origin, size: box.size), options: options)
            case .arrow, .rectangle, .pen:
                canvas.setStrokeColor(ink.cgColor)
                canvas.setLineWidth(mark.width)
                canvas.addPath(mark.path.cgPath)
                canvas.strokePath()
            }
        }
        return canvas.makeImage()
    }
}
