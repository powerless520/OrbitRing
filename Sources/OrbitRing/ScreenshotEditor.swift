import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum DrawingTool: String, CaseIterable {
    case arrow = "箭头", rectangle = "矩形", pen = "画笔"
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .pen: return "pencil"
        }
    }
}

/// Keep annotations in source pixels, independent of the window size and display scale.
private struct Stroke {
    let tool: DrawingTool
    let color: Color
    let width: CGFloat
    var points: [CGPoint]

    var path: Path {
        Path { path in
            guard let start = points.first, let end = points.last else { return }
            switch tool {
            case .rectangle:
                path.addRect(CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                    width: abs(end.x - start.x), height: abs(end.y - start.y)))
            case .pen:
                path.addLines(points)
            case .arrow:
                path.move(to: start)
                path.addLine(to: end)
                let angle = atan2(end.y - start.y, end.x - start.x)
                let length = min(width * 5, hypot(end.x - start.x, end.y - start.y) * 0.45)
                for a in [angle - 0.55, angle + 0.55] {
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - length * cos(a), y: end.y - length * sin(a)))
                }
            }
        }
    }
}

struct ScreenshotEditor: View {
    let image: CGImage
    let copied: () -> Void
    @State private var tool: DrawingTool = .arrow
    @State private var color = Color.red
    @State private var strokes: [Stroke] = []
    @State private var undone: [Stroke] = []
    @State private var draft: Stroke?
    @State private var message = "在图片上拖动即可标注"
    private var pixels: CGSize { CGSize(width: image.width, height: image.height) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("标注工具", selection: $tool) {
                    ForEach(DrawingTool.allCases, id: \.self) { item in
                        Label(item.rawValue, systemImage: item.symbol).tag(item)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                ColorPicker("颜色", selection: $color, supportsOpacity: false).labelsHidden()
                Divider().frame(height: 18)
                Button {
                    if let stroke = strokes.popLast() { undone.append(stroke) }
                } label: { Image(systemName: "arrow.uturn.backward") }
                .help("撤销").disabled(strokes.isEmpty).keyboardShortcut("z")
                Button {
                    if let stroke = undone.popLast() { strokes.append(stroke) }
                } label: { Image(systemName: "arrow.uturn.forward") }
                .help("重做").disabled(undone.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
                Spacer()
                Button("另存为…", action: save).keyboardShortcut("s")
                Button("复制并关闭", action: copyImage).keyboardShortcut("c").buttonStyle(.borderedProminent)
            }
            .padding(12)
            Divider()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / pixels.width, proxy.size.height / pixels.height)
                if scale > 0 {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: pixels.width * scale, height: pixels.height * scale)
                        .overlay {
                            Canvas { context, _ in
                                context.scaleBy(x: scale, y: scale)
                                for stroke in strokes + (draft.map { [$0] } ?? []) {
                                    context.stroke(stroke.path, with: .color(stroke.color),
                                                   style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                                }
                            }
                        }
                        .clipped().contentShape(Rectangle()).gesture(draw(scale: scale))
                        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .padding(20).background(.black.opacity(0.07))
            Divider()
            Text(message).font(.callout).foregroundStyle(.secondary).padding(9)
        }
    }

    private func draw(scale: CGFloat) -> some Gesture {
        func pixel(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(pixels.width, max(0, point.x / scale)),
                    y: min(pixels.height, max(0, point.y / scale)))
        }
        return DragGesture(minimumDistance: 1)
            .onChanged { value in
                if draft == nil {
                    draft = Stroke(tool: tool, color: color, width: max(1, 3 / scale),
                                   points: [pixel(value.startLocation)])
                }
                if draft?.tool != .pen && draft?.points.count == 2 { draft?.points.removeLast() }
                draft?.points.append(pixel(value.location))
            }
            .onEnded { _ in
                guard let draft else { return }
                strokes.append(draft)
                undone.removeAll()
                self.draft = nil
                message = "⌘Z 撤销 · ⌘C 复制并关闭 · ⌘S 另存为"
            }
    }

    @MainActor private func png() -> Data? {
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.draw(image, in: CGRect(origin: .zero, size: pixels))
        canvas.translateBy(x: 0, y: pixels.height)
        canvas.scaleBy(x: 1, y: -1)
        canvas.setLineJoin(.round)
        canvas.setLineCap(.round)
        for stroke in strokes {
            canvas.setStrokeColor(NSColor(stroke.color).cgColor)
            canvas.setLineWidth(stroke.width)
            canvas.addPath(stroke.path.cgPath)
            canvas.strokePath()
        }
        guard let result = canvas.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])
    }

    @MainActor private func copyImage() {
        guard let data = png(), CaptureFeedback.copyPNG(data) else {
            message = "复制失败，请重试或另存为 PNG"
            return
        }
        copied()
    }

    @MainActor private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图标注.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = png() else { message = "无法生成图片，请重试"; return }
        do {
            try data.write(to: url, options: .atomic)
            message = "已保存 · \(url.lastPathComponent)"
        } catch { message = "保存失败。\(error.localizedDescription)" }
    }
}
