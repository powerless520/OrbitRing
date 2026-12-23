import SwiftUI

/// A wedge with a constant-width gap on each side, including at the hub.
struct Petal: Shape {
    let angle: Double
    let count: Int
    let inset: CGFloat
    var innerRatio: CGFloat = RingGeometry.neutralRatio

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let scale = min(rect.width, rect.height)
        let inner = scale * innerRatio
        let outer = scale * 0.5 - inset
        let half = Double.pi / Double(count)
        let gap = scale * 0.005
        let corner = scale * 0.024
        let l = angle - half, r = angle + half
        let a = l + gap/outer, b = r - gap/outer
        let c = r - gap/inner, d = l + gap/inner
        func point(_ t: Double, _ radius: CGFloat) -> CGPoint {
            CGPoint(x: center.x + cos(t) * radius, y: center.y + sin(t) * radius)
        }
        var path = Path()
        path.move(to: point(a, outer - corner))
        path.addQuadCurve(to: point(a + corner/outer, outer), control: point(a, outer))
        path.addArc(center: center, radius: outer, startAngle: .radians(a + corner/outer),
                    endAngle: .radians(b - corner/outer), clockwise: false)
        path.addQuadCurve(to: point(b, outer - corner), control: point(b, outer))
        path.addLine(to: point(c, inner + corner))
        path.addQuadCurve(to: point(c - corner/inner, inner), control: point(c, inner))
        path.addArc(center: center, radius: inner, startAngle: .radians(c - corner/inner),
                    endAngle: .radians(d + corner/inner), clockwise: true)
        path.addQuadCurve(to: point(d, inner + corner), control: point(d, inner))
        path.closeSubpath()
        return path
    }
}

struct RingView: View {
    enum Mode { case editor, live, preview }
    let config: Configuration
    let items: [RingAction]
    let size: CGFloat
    let active: Int?
    let mode: Mode
    var branch: Int?
    var leaf: Int?
    var previewHeld = false
    var pointer: CGPoint?
    var dragTarget: Int?
    var select: ((Int) -> Void)?
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: (Color, Color) { config.tint.colors }
    private var count: Int { items.count }
    private var groupSelected: Bool {
        guard let active, items.indices.contains(active) else { return false }
        return items[active].kind == .group && leaf == nil
    }

    private var selectedChord: KeyChord? {
        guard let active, items.indices.contains(active) else { return nil }
        let item = items[active]
        if let leaf, let children = item.children, children.indices.contains(leaf) {
            return children[leaf].chord
        }
        return item.chord
    }

    private var instruction: String {
        if active == nil { return "取消" }
        if groupSelected { return branch == nil ? "悬停展开" : "滑向外圈" }
        if mode == .preview { return previewHeld ? "松开体验" : "点击体验" }
        return "松开执行"
    }

    var body: some View {
        ZStack {
            if mode == .editor { dial.allowsHitTesting(false) }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                sector(i, item)
            }
            if let branch, items.indices.contains(branch), let outer = items[branch].children {
                outerRing(outer, parent: branch)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.88).combined(with: .opacity))
                    .zIndex(2)
            }
            hub
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.81), value: active)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: branch)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: leaf)
        .onContinuousHover { event in
            guard mode == .editor else { return }
            if case .active(let p) = event, hypot(p.x-size/2, p.y-size/2) <= size/2 {
                hovered = RingGeometry.selection(dx: p.x-size/2, dy: p.y-size/2, size: size, count: count)
            } else { hovered = nil }
        }
    }

    private func outerRing(_ actions: [RingAction], parent: Int) -> some View {
        let extent = WheelGesture.diameter(size, items: items)
        let phase = Double(parent) * 2 * .pi / Double(count)
        return ZStack {
            ForEach(Array(actions.enumerated()), id: \.element.id) { i, item in
                let selected = leaf == i
                let angle = phase + RingGeometry.angle(i, count: actions.count)
                let shape = Petal(angle: angle, count: actions.count, inset: selected ? 0 : 4,
                                  innerRatio: 0.51 * size/extent)
                shape.fill(LinearGradient(colors: selected ? [palette.0, palette.1] :
                                            [Color(hex: 0x41425b), Color(hex: 0x28283b)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(shape.stroke(.white.opacity(0.25), lineWidth: 1))
                    .shadow(color: (selected ? palette.1 : .black).opacity(0.22), radius: 6, y: 3)
                    .overlay {
                        VStack(spacing: 4) {
                            Image(systemName: item.displaySymbol).font(.system(size: size * 0.061, weight: .medium))
                            Text(item.displayName).font(.system(size: max(11, size * 0.036), weight: .medium))
                                .frame(width: size * 0.235).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(.white)
                        .scaleEffect(selected && !reduceMotion ? 1.06 : 1)
                        .offset(x: size * 0.644 * cos(angle), y: size * 0.644 * sin(angle))
                    }
            }
        }.frame(width: extent, height: extent)
    }

    private func sector(_ i: Int, _ item: RingAction) -> some View {
        let selected = i == (dragTarget ?? active)
        let hot = mode == .editor && hovered == i && !selected && dragTarget == nil
        let angle = RingGeometry.angle(i, count: count)
        let distance = size * (selected || hot ? 0.337 : 0.326)
        let offset = CGSize(width: cos(angle) * distance, height: sin(angle) * distance)
        let wedge = Petal(angle: angle, count: count, inset: selected ? 0 : size * 0.018)
        let normal = [Color(hex: 0x38384c), Color(hex: 0x222235)]
        let gradient = LinearGradient(colors: selected ? [palette.0, palette.1] : normal,
                                      startPoint: .init(x: 0.5 + cos(angle) * 0.49, y: 0.5 + sin(angle) * 0.49),
                                      endPoint: .init(x: 0.5 + cos(angle) * 0.13, y: 0.5 + sin(angle) * 0.13))
        let content = wedge.fill(gradient)
            .overlay {
                if selected, let pointer, !reduceMotion {
                    wedge.fill(RadialGradient(colors: [.white.opacity(0.25), .clear],
                                              center: .init(x: pointer.x, y: pointer.y),
                                              startRadius: 0, endRadius: size * 0.29))
                }
            }
            .overlay(wedge.fill(.white.opacity(hot ? 0.12 : 0)))
            .overlay(wedge.stroke(.white.opacity(selected ? 0.35 : 0.14), lineWidth: 1))
            .frame(width: size, height: size)
            .shadow(color: (selected ? palette.1 : Color(hex: 0x101131)).opacity(selected ? 0.32 : 0.20),
                    radius: size * 0.024, y: size * 0.015)
            .overlay {
                VStack(spacing: size * 0.019) {
                    Image(systemName: item.displaySymbol)
                        .font(.system(size: size * 0.069, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color(hex: 0xe0defc))
                        .frame(height: size * 0.078)
                        .scaleEffect(!reduceMotion && (hot || (selected && mode != .editor)) ? 1.14 : 1)
                    Text(item.displayName)
                        .font(.system(size: max(11, size * 0.037), weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.78).truncationMode(.tail)
                        .foregroundStyle(.white)
                        .frame(width: size * (count > 6 ? 0.19 : 0.213))
                }
                .offset(offset)
            }
            .overlay {
                if item.kind == .group {
                    Image(systemName: "chevron.up")
                        .font(.system(size: size * 0.033, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .rotationEffect(.radians(angle + .pi/2))
                        .offset(x: cos(angle) * size * 0.446, y: sin(angle) * size * 0.446)
                }
            }
            .contentShape(wedge)

        return Group {
            if let select {
                Button { select(i) } label: { content }
                    .buttonStyle(.plain)
                    .accessibilityLabel("编辑分区 \(i + 1)，\(item.displayName)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            } else { content }
        }.zIndex(selected ? 1 : 0)
    }

    private var hub: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0x41405c), Color(hex: 0x222235)],
                                     center: .top, startRadius: 0, endRadius: size * 0.25))
                .shadow(color: Color.ink.opacity(0.24), radius: 6, y: 4)
            Circle().inset(by: 4).stroke(Color.white.opacity(0.14), lineWidth: 1)
            if let active {
                let sweep = 0.36 / Double(count)
                Circle().inset(by: 4)
                    .trim(from: 0.5 - sweep, to: 0.5 + sweep)
                    .stroke(palette.0, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.radians(RingGeometry.angle(active, count: count) - .pi))
            }
            VStack(spacing: size * 0.009) {
                if mode == .editor {
                    Text(config.trigger.glyph)
                        .font(.system(size: size * (config.trigger == .optionCommand ? 0.061 : 0.082), weight: .medium))
                    Text(config.trigger.label.uppercased())
                        .tracking(1.3)
                        .font(.system(size: size * 0.026, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(hex: 0xc5c2dc))
                } else {
                    if let chord = selectedChord, chord.isValid {
                        Text(chord.title)
                            .font(.system(size: size * 0.058, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.5).frame(width: size * 0.245)
                    } else {
                        Image(systemName: active == nil ? "xmark" : (groupSelected ? "circle.grid.2x2" : "checkmark"))
                            .font(.system(size: size * 0.057, weight: .semibold))
                    }
                    Text(instruction)
                        .font(.system(size: max(10, size * 0.032), weight: .medium))
                }
            }
            .foregroundStyle(.white)
        }
        .frame(width: size * 0.304, height: size * 0.304)
    }

    private var dial: some View {
        Canvas { context, bounds in
            let mid = bounds.width / 2
            var marks = Path()
            for i in 0..<120 {
                let angle = Double(i) * .pi / 60
                let long = i.isMultiple(of: 5)
                let r = size * 0.538
                let length = size * (long ? 0.023 : 0.010)
                marks.move(to: CGPoint(x: mid + cos(angle) * r, y: mid + sin(angle) * r))
                marks.addLine(to: CGPoint(x: mid + cos(angle) * (r - length), y: mid + sin(angle) * (r - length)))
            }
            context.stroke(marks, with: .color(Color(hex: 0x8987ad).opacity(0.50)), lineWidth: 1)
            if let active {
                let angle = RingGeometry.angle(active, count: count)
                var cursor = Path()
                cursor.addArc(center: .init(x: mid, y: mid), radius: size * 0.537,
                              startAngle: .radians(angle - 0.16), endAngle: .radians(angle + 0.16), clockwise: false)
                context.stroke(cursor, with: .color(palette.1), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }.frame(width: size * 1.13, height: size * 1.13)
    }
}
