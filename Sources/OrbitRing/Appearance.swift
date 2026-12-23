import SwiftUI

enum WheelTheme: String, CaseIterable, Codable, Identifiable {
    case classic, glass, neon, graphite
    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "经典"
        case .glass: return "磨砂玻璃"
        case .neon: return "霓虹"
        case .graphite: return "极简暗色"
        }
    }

    var darkCanvas: Bool { self == .neon || self == .graphite }
}

enum Entrance: String, CaseIterable, Codable, Identifiable {
    case pop, fade, spin, off
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pop: return "轻弹"
        case .fade: return "淡入"
        case .spin: return "旋入"
        case .off: return "关闭"
        }
    }
}

struct RingLook: Equatable, Codable {
    var theme = WheelTheme.classic
    var motion = Entrance.pop
    var duration = 0.14
    var frost = 0.63
    var customRGB: Int?

    mutating func normalize() {
        duration = min(0.32, max(0.08, duration))
        frost = min(0.92, max(0.38, frost))
        if let customRGB, !(0...0xffffff).contains(customRGB) { self.customRGB = nil }
    }

    func entrance(reduceMotion: Bool) -> Entrance { reduceMotion ? .off : motion }
    func usesBlur(reduceTransparency: Bool) -> Bool { theme == .glass && !reduceTransparency }

    static func rgb(_ color: Color) -> Int? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return (byte(rgb.redComponent) << 16) | (byte(rgb.greenComponent) << 8) | byte(rgb.blueComponent)
    }

    static func isBright(_ rgb: Int) -> Bool {
        func linear(_ n: Int) -> Double {
            let component = Double(n & 255) / 255
            return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb >> 16) + 0.7152 * linear(rgb >> 8) + 0.0722 * linear(rgb) > 0.25
    }
}

extension Configuration {
    var palette: (Color, Color) {
        if let value = look.customRGB {
            let color = Color(hex: value)
            return (color, color)
        }
        return tint.colors
    }

    mutating func useTint(_ newTint: Tint) {
        tint = newTint
        look.customRGB = nil
    }

    mutating func resetAppearance() {
        look = RingLook()
        tint = .violet
    }
}

/// Shared by the main wheel, nested sectors and the small scheme previews.
struct WheelPaint {
    let theme: WheelTheme
    let light: Color
    let base: Color
    let frost: Double
    private let bright: Bool

    init(_ config: Configuration, theme: WheelTheme? = nil, opaque: Bool = false) {
        self.theme = theme ?? config.look.theme
        (light, base) = config.palette
        bright = config.look.customRGB.map(RingLook.isBright) ?? false
        frost = opaque ? 1 : config.look.frost
    }

    var glow: Color {
        let color = NSColor(light).usingColorSpace(.sRGB) ?? .white
        return Color(nsColor: color.blended(withFraction: 0.34, of: .white) ?? color)
    }

    var center: [Color] {
        switch theme {
        case .classic: return [Color(hex: 0x41405c), Color(hex: 0x222235)]
        case .glass: return [.white.opacity(frost), Color(hex: 0xe6f0ff).opacity(frost)]
        case .neon: return [Color(hex: 0x27223e), Color(hex: 0x090a1b)]
        case .graphite: return [Color(hex: 0x101113), Color(hex: 0x101113)]
        }
    }

    var centerText: Color { theme == .glass ? .ink : .white }
    var centerDetail: Color {
        switch theme {
        case .classic: return Color(hex: 0xc5c2dc)
        case .glass: return Color(hex: 0x404564)
        case .neon: return glow
        case .graphite: return Color(hex: 0xb3b5bb)
        }
    }

    func fill(selected: Bool, outer: Bool) -> [Color] {
        if selected {
            switch theme {
            case .graphite: return [.white, Color(hex: 0xececee)]
            case .glass: return [light.opacity(frost == 1 ? 1 : 0.94), base]
            case .neon:
                let navy = Color(hex: 0x19172e)
                let rim = bright ? Color(nsColor: NSColor(base).blended(withFraction: 0.55, of: NSColor(navy)) ?? NSColor(base)) : base
                return [rim, navy]
            case .classic: return [light, base]
            }
        }
        switch theme {
        case .classic: return outer ? [Color(hex: 0x41425b), Color(hex: 0x28283b)] :
            [Color(hex: 0x38384c), Color(hex: 0x222235)]
        case .glass: return [.white.opacity(min(1, frost + 0.16)), Color(hex: 0xe7f0ff).opacity(frost)]
        case .neon: return [Color(hex: 0x18182d), Color(hex: 0x0a0b1c)]
        case .graphite: return [Color(hex: 0x212224), Color(hex: 0x212224)]
        }
    }

    func label(_ selected: Bool) -> Color {
        if selected {
            if theme == .graphite { return Color(hex: 0x111215) }
            return bright && theme != .neon ? .ink : .white
        }
        return centerText
    }

    func icon(_ selected: Bool) -> Color {
        if selected && theme == .graphite && !bright { return base }
        if selected { return label(true) }
        switch theme {
        case .classic: return Color(hex: 0xe0defc)
        case .glass: return Color(hex: 0x26324a)
        case .neon: return glow
        case .graphite: return .white
        }
    }

    func border(_ selected: Bool) -> Color {
        switch theme {
        case .classic: return .white.opacity(selected ? 0.35 : 0.14)
        case .glass: return .white.opacity(selected ? 0.8 : 0.92)
        case .neon: return glow.opacity(selected ? 1 : 0.48)
        case .graphite: return selected ? light : .white.opacity(0.09)
        }
    }
}

struct SectorSurface: View {
    let path: Petal
    let paint: WheelPaint
    let selected: Bool
    var outer = false

    var body: some View {
        let angle = path.angle
        let neon = paint.theme == .neon
        let shadow = selected ? paint.base : Color(hex: 0x171832)
        let colors = paint.fill(selected: selected, outer: outer)
        let gradient = LinearGradient(colors: colors,
            startPoint: .init(x: 0.5 + cos(angle) * 0.49, y: 0.5 + sin(angle) * 0.49),
            endPoint: .init(x: 0.5 + cos(angle) * (outer ? 0.32 : 0.13), y: 0.5 + sin(angle) * (outer ? 0.32 : 0.13)))
        path.fill(gradient)
            .overlay {
                if paint.theme == .glass {
                    path.fill(LinearGradient(colors: [.white.opacity(0.23), .clear, .white.opacity(0.09)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay(path.stroke(paint.border(selected), lineWidth: selected && (neon || paint.theme == .graphite) ? 2 : 1))
            .shadow(color: shadow.opacity(paint.theme == .graphite ? 0 : (selected ? 0.3 : 0.15)),
                    radius: selected ? 9 : 6, y: neon ? 0 : 4)
            .overlay {
                if neon {
                    path.stroke(paint.glow.opacity(selected ? 1 : 0.3), lineWidth: selected ? 2 : 0.75)
                        .shadow(color: paint.light, radius: selected ? 6 : 2)
                }
            }
    }
}

/// Use AppKit's desktop compositor for the overlay. No screen capture is needed.
struct DesktopFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.blendingMode = .behindWindow
        effect.material = .underWindowBackground
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantLight)
        effect.maskImage = NSImage(size: NSSize(width: 600, height: 600), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        return effect
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct RingEntrance: ViewModifier {
    let look: RingLook
    var live = false
    var instant = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        let motion = look.entrance(reduceMotion: reduceMotion)
        let visible = instant || shown || motion == .off
        let zoom = motion == .pop || motion == .spin
        return content
            .scaleEffect(visible || !zoom ? 1 : (live ? 0.91 : 0.81))
            .rotationEffect(.degrees(visible || motion != .spin ? 0 : (live ? -8 : -17)))
            .opacity(visible ? 1 : (live ? 0.45 : 0.12))
            .onAppear {
                if instant || motion == .off { shown = true }
                else {
                    let timing = motion == .pop ? Animation.spring(duration: look.duration, bounce: 0.2)
                        : Animation.easeOut(duration: look.duration)
                    withAnimation(timing) { shown = true }
                }
            }
    }
}
