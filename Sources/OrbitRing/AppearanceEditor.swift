import SwiftUI
import UniformTypeIdentifiers

struct AppearanceEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var proposed: ThemeArchive?
    @State private var fileError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("轮盘主题").font(.system(size: 19, weight: .bold))
                Spacer()
                Button("恢复默认外观") {
                    model.config.resetAppearance()
                    model.replay()
                }.buttonStyle(.link).font(.system(size: 12))
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(WheelTheme.allCases) { theme in tile(theme) }
            }
            HStack(spacing: 12) {
                fieldTitle("高亮色")
                Spacer()
                ForEach(Tint.allCases) { tint in swatch(tint) }
                customPicker
            }
            if model.config.look.theme == .glass {
                if opaque {
                    Text("系统已降低透明度，当前使用不透明底色。")
                        .foregroundStyle(Color.secondaryInk).font(.caption)
                } else {
                    control("不透明度", value: $model.config.look.frost, range: 0.38...0.92,
                            step: 0.01, label: "\(Int((model.config.look.frost * 100).rounded()))%")
                }
            }
            Color.line.frame(height: 1)
            HStack {
                Text("唤出动效").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button { model.replay() } label: {
                    HStack(spacing: 4) { Image(systemName: "play.fill"); Text("重播") }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accent)
                }.buttonStyle(.plain).disabled(reduced || model.config.look.motion == .off)
            }
            Picker("唤出动效", selection: $model.config.look.motion) {
                ForEach(Entrance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().disabled(reduced)
            .onChange(of: model.config.look.motion) { _, _ in model.replay() }
            if reduced {
                Text("系统已开启减少动态效果。").font(.caption).foregroundStyle(Color.secondaryInk)
            } else {
                control("动效时长", value: $model.config.look.duration, range: 0.08...0.32,
                        step: 0.01, label: "\(Int((model.config.look.duration * 1000).rounded())) ms",
                        replayOnEnd: true)
                .disabled(model.config.look.motion == .off)
            }
            Spacer(minLength: 0)
            Color.line.frame(height: 1)
            HStack(spacing: 7) {
                Button { model.showsSounds = true } label: {
                    Label("音效", systemImage: "waveform")
                }.buttonStyle(StudioButton())
                Spacer()
                Button("导入主题") { importTheme() }.buttonStyle(StudioButton())
                Button("导出主题") { exportTheme() }.buttonStyle(StudioButton())
            }
        }
        .sheet(item: $proposed) { archive in
            ThemeReview(archive: archive, config: model.config, items: model.items) {
                model.config = archive.applying(to: model.config)
                proposed = nil
                model.replay()
                model.showToast("已应用「\(archive.theme.title)」主题")
            }
        }
        .alert("无法处理主题", isPresented: Binding(get: { fileError != nil }, set: { _ in fileError = nil })) {
            Button("好") { fileError = nil }
        } message: { Text(fileError ?? "") }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "预览主题"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { proposed = try ThemeArchive.read(url) }
        catch { fileError = error.localizedDescription }
    }

    private func exportTheme() {
        let archive = ThemeArchive(model.config)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Vekori-\(archive.theme.rawValue).theme.json"
        panel.message = "导出跨平台外观与内置音色。不会包含轮盘方案、自定义音频或文件路径。"
        panel.prompt = "导出"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try archive.encoded().write(to: url, options: .atomic)
            model.showToast("主题已导出")
        } catch { fileError = error.localizedDescription }
    }

    private var customPicker: some View {
        let rgb = model.config.look.customRGB
        return ColorPicker("自选颜色", selection: Binding(
            get: { model.config.palette.1 },
            set: { if let rgb = RingLook.rgb($0) { model.config.look.customRGB = rgb } }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 26, height: 26)
        .clipShape(Circle())
        .overlay {
            ZStack {
                Circle().fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan,
                                                       .blue, .purple, .pink, .red], center: .center))
                Circle().fill(rgb.map { Color(hex: $0) } ?? .white).padding(3)
                Image(systemName: rgb == nil ? "plus" : "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(rgb.map { RingLook.isBright($0) ? Color.ink : .white } ?? Color.ink)
            }
            .frame(width: 26, height: 26).allowsHitTesting(false)
        }
        .help("自选高亮色")
    }

    private func tile(_ theme: WheelTheme) -> some View {
        let chosen = model.config.look.theme == theme
        return Button {
            model.config.look.theme = theme
            model.replay()
        } label: {
            ZStack {
                WheelBackdrop(theme: theme, compact: true)
                VStack(spacing: 5) {
                    MiniWheel(config: model.config, theme: theme, items: [], size: 53)
                    Text(theme.title).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.darkCanvas ? .white : Color.ink)
                }
            }
            .frame(height: 93)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topTrailing) {
                if chosen {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .bold))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, Color.accent)
                        .background(.white, in: Circle()).padding(8)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(chosen ? Color.accent : Color.line,
                                                              lineWidth: chosen ? 2 : 0.8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(theme.title).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func swatch(_ tint: Tint) -> some View {
        let chosen = model.config.look.customRGB == nil && model.config.tint == tint
        return Button { model.config.useTint(tint) } label: {
            Circle().fill(LinearGradient(colors: [tint.colors.0, tint.colors.1],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 23, height: 23)
                .overlay {
                    if chosen {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    }
                }
        }.buttonStyle(.plain).help(tint.title).accessibilityLabel(tint.title).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func control(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                         step: Double, label: String, replayOnEnd: Bool = false) -> some View {
        HStack(spacing: 12) {
            fieldTitle(title)
            Slider(value: Binding(get: { value.wrappedValue }, set: { raw in
                value.wrappedValue = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
            }), in: range) { moving in
                if !moving && replayOnEnd { model.replay() }
            }.controlSize(.small).accessibilityLabel(title)
            Text(label).monospacedDigit().foregroundStyle(Color.secondaryInk).frame(width: 55, alignment: .trailing)
        }
    }
}

struct WheelBackdrop: View {
    let theme: WheelTheme
    var compact = false

    // One small tile for every window size. The static editor decorations
    // don't need a window-sized drawing surface.
    private static let dot = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
        NSColor(srgbRed: 137 / 255, green: 134 / 255, blue: 171 / 255, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 12, y: 12, width: 1.35, height: 1.35)).fill()
        return true
    }

    var body: some View {
        GeometryReader { proxy in
            let size = max(proxy.size.width, proxy.size.height)
            ZStack {
                switch theme {
                case .classic:
                    RadialGradient(colors: [Color(hex: 0xe6e3fe), Color(hex: 0xf8f8fd)],
                                   center: .center, startRadius: 0, endRadius: size * 0.56)
                case .neon:
                    RadialGradient(colors: [Color(hex: 0x3a235e), Color(hex: 0x111229), Color(hex: 0x070913)],
                                   center: .center, startRadius: 0, endRadius: size * 0.62)
                case .graphite:
                    LinearGradient(colors: [Color(hex: 0x3a3b40), Color(hex: 0x18191c)],
                                   startPoint: .top, endPoint: .bottom)
                case .glass:
                    LinearGradient(colors: [Color(hex: 0xeeeaff), Color(hex: 0xaedbff), Color(hex: 0xffdfdc)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [Color(hex: 0x81ebe0).opacity(0.94), .clear],
                                   center: UnitPoint(x: 0.14, y: 0.7), startRadius: 0, endRadius: size * 0.5)
                    RadialGradient(colors: [Color(hex: 0xc3a1ff), .clear],
                                   center: UnitPoint(x: 0.78, y: 0.3), startRadius: 0, endRadius: size * 0.45)
                    Path { wave in
                        let bounds = proxy.size
                        for i in 0..<3 {
                            let y = bounds.height * (0.5 + Double(i) * 0.095)
                            wave.move(to: CGPoint(x: 0, y: y))
                            wave.addCurve(to: CGPoint(x: bounds.width, y: y - bounds.height * 0.18),
                                          control1: CGPoint(x: bounds.width * 0.35, y: y - bounds.height * 0.56),
                                          control2: CGPoint(x: bounds.width * 0.7, y: y + bounds.height * 0.55))
                        }
                    }.stroke(.white.opacity(0.2), lineWidth: 1)
                }
                if !compact && (theme == .classic || theme == .neon) {
                    Image(nsImage: Self.dot)
                        .resizable(resizingMode: .tile)
                        .opacity(theme == .neon ? 0.19 : 0.32)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

struct MiniWheel: View {
    let config: Configuration
    let theme: WheelTheme
    let items: [RingAction]
    let size: CGFloat

    var body: some View {
        let paint = WheelPaint(config, theme: theme, opaque: true)
        let count = items.isEmpty ? 6 : items.count
        ZStack {
            ForEach(0..<count, id: \.self) { index in
                let angle = RingGeometry.angle(index, count: count)
                let shape = Petal(angle: angle, count: count, inset: index == 0 ? 0 : size * 0.019)
                shape.fill(LinearGradient(colors: paint.fill(selected: index == 0, outer: false),
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.stroke(paint.border(index == 0), lineWidth: 0.65))
                    .overlay {
                        if items.indices.contains(index) {
                            SectorIconView(action: items[index], size: size * 0.094, tint: paint.icon(index == 0), weight: .regular)
                                .offset(x: size * 0.33 * cos(angle), y: size * 0.33 * sin(angle))
                        }
                    }
            }
            Circle().fill(paint.center[1]).frame(width: size * 0.294)
                .overlay {
                    Text(config.trigger.glyph).font(.system(size: size * 0.115, weight: .semibold))
                        .foregroundStyle(paint.centerText)
                }
        }.frame(width: size, height: size)
            .shadow(color: theme == .neon ? paint.light.opacity(0.5) : Color.ink.opacity(0.17), radius: 3, y: 1)
    }
}

struct ThemeReview: View {
    let archive: ThemeArchive
    let config: Configuration
    let items: [RingAction]
    let apply: () -> Void
    @State private var replay = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let candidate = archive.applying(to: config)
        let accent = archive.customRGB.map { String(format: "#%06X", $0) } ?? archive.tint.title
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("预览主题").font(.system(size: 19, weight: .bold))
                Spacer()
                Text(archive.theme.title).foregroundStyle(Color.secondaryInk)
            }
            ZStack {
                WheelBackdrop(theme: archive.theme)
                RingView(config: candidate, items: items, size: 230, active: 0, mode: .editor)
                    .modifier(RingEntrance(look: candidate.look)).id(replay)
            }.frame(height: 272).clipShape(RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 8) {
                Circle().fill(candidate.palette.1).frame(width: 14, height: 14)
                Text(accent)
                Spacer()
                Text(archive.motion == .off ? "动效关闭" : "\(archive.motion.title) · \(archive.durationMS) ms")
                Spacer()
                Label(archive.soundTheme.title, systemImage: "waveform")
            }.font(.system(size: 13, weight: .medium))
            Text("仅更换外观和内置音色。保留轮盘、应用规则、音量、静音状态及自定义音频。")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("重播") { replay += 1 }.buttonStyle(StudioButton())
                    .disabled(reduced || archive.motion == .off)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
                Button("应用主题", action: apply).buttonStyle(StudioButton(primary: true))
            }
        }.padding(24).frame(width: 435).foregroundStyle(Color.ink).background(Color.white)
    }
}
