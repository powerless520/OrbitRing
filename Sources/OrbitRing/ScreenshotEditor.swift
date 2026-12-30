import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ScreenshotEditor: View {
    let image: CGImage
    let copies: ScreenshotCopies
    let pin: (CGImage) -> Void
    let recognize: (CGImage) -> Void
    let copied: () -> Void
    @State private var tool: DrawingTool = .arrow
    @State private var color = Color.red
    @State private var coverColor = Color.black
    @State private var marks: [ScreenshotMark] = []
    @State private var history: [[ScreenshotMark]] = []
    @State private var undone: [[ScreenshotMark]] = []
    @State private var selection: Int?
    @State private var adjusting: MarkAdjustment?
    @State private var movePreview: CGImage?
    @State private var previewTime: TimeInterval = 0
    @State private var rendered: CGImage?
    @State private var draft: ScreenshotMark?
    @State private var message: String?
    @State private var exportTask: Task<Void, Never>?
    @State private var text = ""
    @State private var textPoint: CGPoint?
    @State private var fontSize: CGFloat = 22
    @State private var textScale: CGFloat = 1
    private var drawing: Bool { draft != nil || adjusting != nil }
    private var hint: String {
        if selection != nil { return "拖动标注移动，拖动圆点缩放 · 点其他标注切换 · ⌘Z 撤销" }
        return tool.hint + " · 点已有标注可调整"
    }
    private var current: CGImage { rendered ?? image }
    private var viewport: CGRect { ScreenshotMark.viewport(image, marks) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar.disabled(drawing)
            Divider()
            GeometryReader { proxy in
                let scale = min(proxy.size.width / viewport.width, proxy.size.height / viewport.height)
                if scale > 0 {
                    Image(decorative: movePreview ?? current, scale: 1).resizable()
                        .frame(width: viewport.width * scale, height: viewport.height * scale)
                        .overlay(alignment: .topLeading) { preview(scale) }
                        .overlay(alignment: .topLeading) { controls(scale) }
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
                Text(message ?? hint).lineLimit(2)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.top, 10)
            HStack {
                Button { recognize(current) } label: { Label("识字", systemImage: "text.viewfinder") }
                Button { pin(current) } label: { Label("贴图", systemImage: "pin") }
                Spacer()
                Button("另存为…", action: save).keyboardShortcut("s")
                Button("复制并关闭", action: copyImage).keyboardShortcut("c").buttonStyle(.borderedProminent)
            }.padding(12).disabled(drawing)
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
                MarkTextInput(value: $text, submit: addText)
                    .frame(width: 350, height: 94).padding(6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                HStack {
                    Text("回车添加 · ⇧ 回车换行").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") { textPoint = nil }.keyboardShortcut(.cancelAction)
                    Button("添加", action: addText)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)
                }
            }.padding(20)
        }
    }

    private func addText() {
        guard let point = textPoint, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        commit(ScreenshotMark(tool: .text, color: color, width: max(1, fontSize / textScale),
                              points: [point], text: text))
        textPoint = nil
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            ForEach(DrawingTool.allCases, id: \.self) { item in
                Button {
                    tool = item
                    selection = nil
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
                let old = marks
                if let previous = history.last, update(previous) {
                    history.removeLast()
                    undone.append(old)
                }
            } label: { Image(systemName: "arrow.uturn.backward") }
            .help("撤销").disabled(history.isEmpty).keyboardShortcut("z")
            Button {
                let old = marks
                if let next = undone.last, update(next) {
                    undone.removeLast()
                    history.append(old)
                }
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

    private func area(at index: Int) -> CGRect {
        marks[..<index].last { $0.tool == .crop }?.bounds ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
    }

    @ViewBuilder private func controls(_ scale: CGFloat) -> some View {
        if let i = selection, marks.indices.contains(i) {
            let mark = adjusting?.mark ?? marks[i]
            let rect = mark.frame(in: area(at: i))
            ZStack(alignment: .topLeading) {
                if mark.tool != .arrow {
                    Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: rect.width * scale, height: rect.height * scale)
                        .offset(x: (rect.minX - viewport.minX) * scale, y: (rect.minY - viewport.minY) * scale)
                }
                ForEach(Array(mark.handles(in: area(at: i)).enumerated()), id: \.offset) { _, point in
                    Circle().fill(.white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                        .frame(width: 10, height: 10)
                        .position(x: (point.x - viewport.minX) * scale, y: (point.y - viewport.minY) * scale)
                }
            }.allowsHitTesting(false)
        }
    }

    private func hit(_ point: CGPoint, scale: CGFloat) -> MarkAdjustment? {
        if let i = selection, marks.indices.contains(i) {
            let handles = marks[i].handles(in: area(at: i))
            if let h = handles.firstIndex(where: { hypot(point.x - $0.x, point.y - $0.y) <= 9 / scale }) {
                return MarkAdjustment(index: i, handle: h, area: area(at: i), mark: marks[i])
            }
        }
        let visible = viewport
        for i in marks.indices.reversed() {
            let canvas = marks[i].tool == .text ? area(at: i) : visible
            if marks[i].contains(point, in: canvas, tolerance: 5 / scale) {
                return MarkAdjustment(index: i, handle: nil, area: canvas, mark: marks[i])
            }
        }
        return nil
    }

    private func adjusted(_ edit: MarkAdjustment, from: CGPoint, to: CGPoint) -> ScreenshotMark {
        marks[edit.index].adjusted(from: from, to: to, handle: edit.handle, in: edit.area, visible: viewport)
    }

    private func draw(scale: CGFloat) -> some Gesture {
        func pixel(_ point: CGPoint) -> CGPoint {
            CGPoint(x: viewport.minX + min(viewport.width, max(0, point.x / scale)),
                    y: viewport.minY + min(viewport.height, max(0, point.y / scale)))
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = pixel(value.startLocation)
                if draft == nil && adjusting == nil && selection != nil {
                    let target = hit(start, scale: scale)
                    // Allow overlapping strokes. Only drag a selected object, otherwise a tap selects it.
                    if let target, target.index == selection {
                        adjusting = target
                    }
                }
                if var edit = adjusting {
                    guard hypot(value.translation.width, value.translation.height) >= 2 else { return }
                    edit.mark = adjusted(edit, from: start, to: pixel(value.location))
                    adjusting = edit
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - previewTime >= 1.0 / 30 {
                        previewTime = now
                        if let next = ScreenshotMark.replacing(edit.index, with: edit.mark, in: marks, image: image) {
                            movePreview = ScreenshotMark.render(image, next)
                        }
                    }
                    return
                }
                guard tool != .text else { return }
                if draft == nil {
                    draft = ScreenshotMark(tool: tool, color: tool == .cover ? coverColor : color,
                                           width: max(1, 3 / scale), points: [pixel(value.startLocation)])
                }
                if draft?.tool != .pen && draft?.points.count == 2 { draft?.points.removeLast() }
                draft?.points.append(pixel(value.location))
            }
            .onEnded { value in
                let start = pixel(value.startLocation)
                let tapped = hypot(value.translation.width, value.translation.height) < 2
                if let edit = adjusting {
                    adjusting = nil
                    movePreview = nil
                    guard !tapped else { return }
                    let changed = adjusted(edit, from: start, to: pixel(value.location))
                    guard changed.points != marks[edit.index].points || changed.width != marks[edit.index].width else { return }
                    guard let next = ScreenshotMark.replacing(edit.index, with: changed, in: marks, image: image) else {
                        message = "处理失败，已保留上一步图片"
                        return
                    }
                    record(next, selected: edit.index)
                    return
                }
                if tapped, let target = hit(start, scale: scale) {
                    draft = nil
                    message = nil
                    selection = target.index
                    return
                }
                selection = nil
                if tool == .text {
                    text = ""
                    textScale = scale
                    textPoint = pixel(value.startLocation)
                    return
                }
                if tapped && tool != .pen { draft = nil; return }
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
        record(marks + [mark], selected: mark.tool == .crop ? nil : marks.count)
    }

    private func record(_ next: [ScreenshotMark], selected: Int?) {
        let old = marks
        guard update(next) else { return }
        history.append(old)
        if history.count > 64 { history.removeFirst() }
        undone.removeAll()
        selection = selected
    }

    private func update(_ next: [ScreenshotMark]) -> Bool {
        guard let result = ScreenshotMark.render(image, next) else {
            message = "处理失败，已保留上一步图片"
            return false
        }
        adjusting = nil
        movePreview = nil
        selection = nil
        marks = next
        rendered = result
        message = nil
        return true
    }

    private func copyImage() {
        guard exportTask == nil else { return }
        let copy = copies.prepare(current)
        exportTask = Task { @MainActor in
            defer { exportTask = nil }
            guard await copy() else { message = "未复制，请重试或另存为 PNG"; return }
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
