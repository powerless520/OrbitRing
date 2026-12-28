import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ScreenshotEditor: View {
    let image: CGImage
    let pin: (CGImage) -> Void
    let recognize: (CGImage) -> Void
    let copied: () -> Void
    @State private var tool: DrawingTool = .arrow
    @State private var color = Color.red
    @State private var coverColor = Color.black
    @State private var marks: [ScreenshotMark] = []
    @State private var undone: [ScreenshotMark] = []
    @State private var rendered: CGImage?
    @State private var draft: ScreenshotMark?
    @State private var message: String?
    @State private var exportTask: Task<Void, Never>?
    @State private var text = ""
    @State private var textPoint: CGPoint?
    @State private var fontSize: CGFloat = 22
    @State private var textScale: CGFloat = 1
    @FocusState private var typing: Bool
    private var current: CGImage { rendered ?? image }
    private var viewport: CGRect { ScreenshotMark.viewport(image, marks) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / viewport.width, proxy.size.height / viewport.height)
                if scale > 0 {
                    Image(decorative: current, scale: 1).resizable()
                        .frame(width: viewport.width * scale, height: viewport.height * scale)
                        .overlay { preview(scale) }
                        .clipped()
                        .contentShape(Rectangle())
                        .gesture(draw(scale: scale))
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .padding(18).background(.black.opacity(0.07))
            Divider()
            HStack {
                Text("\(current.width) × \(current.height)").monospacedDigit()
                Spacer()
                Text(message ?? tool.hint).lineLimit(2)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 10)
            HStack {
                Button { recognize(current) } label: { Label("识字", systemImage: "text.viewfinder") }
                Button { pin(current) } label: { Label("贴图", systemImage: "pin") }
                Spacer()
                Button("另存为…", action: save).keyboardShortcut("s")
                Button("复制并关闭", action: copyImage).keyboardShortcut("c").buttonStyle(.borderedProminent)
            }.padding(12)
        }
        .disabled(exportTask != nil)
        .onDisappear { exportTask?.cancel() }
        .sheet(isPresented: Binding(get: { textPoint != nil }, set: { if !$0 { textPoint = nil } })) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("添加文字").font(.headline)
                    Spacer()
                    ColorPicker("颜色", selection: $color, supportsOpacity: false).labelsHidden()
                    Stepper("字号 \(Int(fontSize))", value: $fontSize, in: 10...72, step: 2).fixedSize()
                }
                TextEditor(text: $text).focused($typing).font(.system(size: 16))
                    .frame(width: 350, height: 94).padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                HStack {
                    Spacer()
                    Button("取消") { textPoint = nil }.keyboardShortcut(.cancelAction)
                    Button("添加") {
                        guard let point = textPoint else { return }
                        commit(ScreenshotMark(tool: .text, color: color, width: max(1, fontSize / textScale),
                                              points: [point], text: text))
                        textPoint = nil
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                }
            }.padding(20).onAppear { typing = true }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            ForEach(DrawingTool.allCases, id: \.self) { item in
                Button {
                    tool = item
                    message = nil
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.system(size: 15, weight: .medium)).frame(height: 19)
                        Text(item.rawValue).font(.system(size: 11))
                    }
                    .frame(width: 54, height: 46)
                    .background(tool == item ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(tool == item ? Color.accentColor : .primary)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.hint)
            }
            Spacer(minLength: 0)
            ColorPicker("颜色", selection: tool == .cover ? $coverColor : $color, supportsOpacity: false)
                .labelsHidden().disabled(tool == .crop || tool == .mosaic)
            Divider().frame(height: 20)
            Button {
                if let last = marks.last, update(Array(marks.dropLast())) { undone.append(last) }
            } label: { Image(systemName: "arrow.uturn.backward") }
            .help("撤销").disabled(marks.isEmpty).keyboardShortcut("z")
            Button {
                if let last = undone.last, update(marks + [last]) { undone.removeLast() }
            } label: { Image(systemName: "arrow.uturn.forward") }
            .help("重做").disabled(undone.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
        }.padding(10)
    }

    @ViewBuilder private func preview(_ scale: CGFloat) -> some View {
        if let draft {
            let path = draft.path.applying(CGAffineTransform(scaleX: scale, y: scale)
                .translatedBy(x: -viewport.minX, y: -viewport.minY))
            if draft.tool == .cover {
                path.fill(draft.color)
            } else if draft.tool == .crop || draft.tool == .mosaic {
                ZStack {
                    if draft.tool == .crop {
                        Path { p in
                            p.addRect(CGRect(origin: .zero, size: CGSize(width: viewport.width * scale, height: viewport.height * scale)))
                            p.addPath(path)
                        }.fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                    } else { path.fill(.gray.opacity(0.65)) }
                    path.stroke(.black.opacity(0.6), lineWidth: 2)
                    path.stroke(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
            } else {
                path.stroke(draft.color, style: StrokeStyle(lineWidth: draft.width * scale, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func draw(scale: CGFloat) -> some Gesture {
        func pixel(_ point: CGPoint) -> CGPoint {
            CGPoint(x: viewport.minX + min(viewport.width, max(0, point.x / scale)),
                    y: viewport.minY + min(viewport.height, max(0, point.y / scale)))
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard tool != .text else { return }
                if draft == nil {
                    draft = ScreenshotMark(tool: tool, color: tool == .cover ? coverColor : color,
                                           width: max(1, 3 / scale), points: [pixel(value.startLocation)])
                }
                if draft?.tool != .pen && draft?.points.count == 2 { draft?.points.removeLast() }
                draft?.points.append(pixel(value.location))
            }
            .onEnded { value in
                if tool == .text {
                    text = ""
                    textScale = scale
                    textPoint = pixel(value.startLocation)
                    return
                }
                guard var mark = draft else { return }
                draft = nil
                if [.mosaic, .crop, .cover, .rectangle].contains(mark.tool),
                   mark.bounds.width < 2 || mark.bounds.height < 2 { message = "请拖动框选更大的区域"; return }
                if mark.tool == .mosaic, !mark.pixelate(current, viewport: viewport) {
                    message = "马赛克处理失败，请重新框选"
                    return
                }
                commit(mark)
            }
    }

    private func commit(_ mark: ScreenshotMark) {
        if update(marks + [mark]) { undone.removeAll() }
    }

    private func update(_ next: [ScreenshotMark]) -> Bool {
        guard let result = ScreenshotMark.render(image, next) else {
            message = "处理失败，已保留上一步图片"
            return false
        }
        marks = next
        rendered = result
        message = nil
        return true
    }

    private func copyImage() {
        guard exportTask == nil else { return }
        exportTask = Task { @MainActor in
            defer { exportTask = nil }
            guard await CaptureFeedback.copyImage(current) else { message = "未复制，请重试或另存为 PNG"; return }
            copied()
        }
    }

    private func save() {
        guard exportTask == nil else { return }
        exportTask = Task { @MainActor in
            defer { exportTask = nil }
            do {
                if let url = try await CaptureFeedback.save(current) { message = "已保存 · \(url.lastPathComponent)" }
            } catch { message = "保存失败。\(error.localizedDescription)" }
        }
    }
}
