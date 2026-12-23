import SwiftUI

struct AppearanceEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque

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
            HStack {
                Button { model.showsSounds = true } label: {
                    Label("自定义音效", systemImage: "waveform")
                }.buttonStyle(StudioButton())
                Spacer()
                Text("更改自动保存").font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            }
        }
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
                    Canvas { context, bounds in
                        for i in 0..<3 {
                            let y = bounds.height * (0.5 + Double(i) * 0.095)
                            var wave = Path()
                            wave.move(to: CGPoint(x: 0, y: y))
                            wave.addCurve(to: CGPoint(x: bounds.width, y: y - bounds.height * 0.18),
                                          control1: CGPoint(x: bounds.width * 0.35, y: y - bounds.height * 0.56),
                                          control2: CGPoint(x: bounds.width * 0.7, y: y + bounds.height * 0.55))
                            context.stroke(wave, with: .color(.white.opacity(0.2)), lineWidth: 1)
                        }
                    }
                }
                if !compact && (theme == .classic || theme == .neon) {
                    Canvas { context, bounds in
                        var marks = Path()
                        for x in stride(from: 12.0, through: bounds.width, by: 18.0) {
                            for y in stride(from: 12.0, through: bounds.height, by: 18.0) {
                                marks.addEllipse(in: CGRect(x: x, y: y, width: 1.35, height: 1.35))
                            }
                        }
                        context.fill(marks, with: .color(Color(hex: 0x8986ab).opacity(theme == .neon ? 0.19 : 0.32)))
                    }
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
                            Image(systemName: items[index].displaySymbol).font(.system(size: size * 0.094))
                                .foregroundStyle(paint.icon(index == 0))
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
