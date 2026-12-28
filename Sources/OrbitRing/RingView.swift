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

// Only the selected sector's gradient subscribes to pointer movement.
final class WheelHighlight: ObservableObject {
    static let radius: CGFloat = 0.29
    @Published private(set) var position: CGPoint?

    func clear() {
        if position != nil { position = nil }
    }

    func update(_ point: CGPoint, center: CGPoint, size: CGFloat) {
        let dx = point.x - center.x, dy = center.y - point.y
        let reach = size * (0.5 + Self.radius)
        guard size > 0, dx * dx + dy * dy < reach * reach else { clear(); return }
        let next = CGPoint(x: 0.5 + dx / size, y: 0.5 + dy / size)
        if let position, hypot(position.x - next.x, position.y - next.y) * size < 1 { return }
        position = next
    }
}

private struct SectorHighlight: View {
    @ObservedObject var highlight: WheelHighlight
    let wedge: Petal
    let size: CGFloat

    var body: some View {
        if let point = highlight.position {
            wedge.fill(RadialGradient(colors: [.white.opacity(0.25), .clear],
                                      center: .init(x: point.x, y: point.y), startRadius: 0,
                                      endRadius: size * WheelHighlight.radius))
        }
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
    var crossing = false
    var previewHeld = false
    var highlight: WheelHighlight?
    var projectName: String?
    var dragTarget: Int?
    var select: ((Int) -> Void)?
    @State private var hovered: Int?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var reduceMotion: Bool { config.look.entrance(reduceMotion: systemReduceMotion) == .off }
    private var paint: WheelPaint { WheelPaint(config, opaque: reduceTransparency) }

    private var palette: (Color, Color) { config.palette }
    private var count: Int { items.count }
    private var pointedItem: RingAction? {
        WheelGesture.Aim(root: active, branch: branch, leaf: leaf).target(in: items)
    }

    private var hubIcon: String {
        switch pointedItem?.kind {
        case nil: return "xmark"
        case .group: return "circle.grid.2x2"
        case .unassigned: return "exclamationmark.circle"
        default: return "checkmark"
        }
    }

    @State private var sessionHint: (String, String)?
    private var sessionTarget: String? {
        guard mode == .live, let item = pointedItem?.primaryAction ?? pointedItem, item.kind == .layoutRef, ProjectCommand.parse(item.target) != nil else { return nil }
        return item.target
    }

    private var instruction: String {
        guard let item = pointedItem else { return "取消" }
        if item.kind == .unassigned { return "待配置" }
        if item.kind == .group {
            if branch != nil { return "滑向外圈" }
            return GestureEngine.rust && config.gestures.continuous ? "转弯或停留" : "悬停展开"
        }
        if mode == .preview { return previewHeld ? "松开体验" : "点击体验" }
        if let target = sessionTarget {
            return sessionHint?.0 == target ? sessionHint?.1 ?? "待确认" : "检查中"
        }
        if item.kind == .textTools { return "松开预览" }
        return "松开执行"
    }

    var body: some View {
        ZStack {
            if config.look.usesBlur(reduceTransparency: reduceTransparency) {
                let diameter = size * 0.96
                Group {
                    if mode == .editor {
                        Circle().fill(.ultraThinMaterial)
                    } else {
                        DesktopFrost()
                    }
                }.frame(width: diameter, height: diameter).allowsHitTesting(false)
            }
            if mode == .editor && paint.theme != .graphite { dial.allowsHitTesting(false) }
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
        .task(id: sessionTarget) {
            sessionHint = nil
            guard let target = sessionTarget, !Task.isCancelled else { return }
            sessionHint = (target, ProjectWindows.shared.hint(target) ?? "待确认")
        }
        .animation(reduceMotion ? nil : mode == .editor
                   ? .spring(response: min(config.look.duration + 0.05, 0.22), dampingFraction: 0.81)
                   : .easeOut(duration: 0.075), value: active)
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
        let fan = SubmenuFan(parent: parent, roots: count, count: actions.count)
        return ZStack {
            ForEach(Array(actions.enumerated()), id: \.element.id) { i, item in
                let selected = leaf == i
                let angle = fan.angle(i)
                let shape = Petal(angle: angle, count: SubmenuFan.slots, inset: selected ? 0 : 4,
                                  innerRatio: 0.51 * size/extent)
                SectorSurface(path: shape, paint: paint, selected: selected, outer: true)
                    .overlay {
                        VStack(spacing: 4) {
                            SectorIconView(action: item, size: size * 0.061, tint: paint.icon(selected))
                            Text(item.displayName).font(.system(size: max(11, size * 0.036), weight: .medium))
                                .frame(width: size * 0.20).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(paint.label(selected))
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
        let content = SectorSurface(path: wedge, paint: paint, selected: selected)
            .overlay {
                if selected, let highlight, !reduceMotion && paint.theme != .graphite {
                    SectorHighlight(highlight: highlight, wedge: wedge, size: size)
                }
            }
            .overlay(wedge.fill(.white.opacity(hot ? 0.12 : 0)))
            .frame(width: size, height: size)
            .overlay {
                VStack(spacing: size * 0.019) {
                    SectorIconView(action: item, size: size * 0.069, tint: paint.icon(selected))
                        .shadow(color: paint.theme == .neon ? paint.light.opacity(0.75) : .clear, radius: 5)
                        .frame(height: size * (item.iconSource == nil ? 0.078 : 0.095))
                        .scaleEffect(!reduceMotion && (hot || (selected && mode != .editor)) ? 1.14 : 1)
                    Text(item.displayName)
                        .font(.system(size: max(11, size * 0.037), weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.78).truncationMode(.tail)
                        .foregroundStyle(paint.label(selected))
                        .frame(width: size * (count > 6 ? 0.19 : 0.213))
                }
                .offset(offset)
            }
            .overlay {
                if item.kind == .group, item.primaryAction == nil {
                    Image(systemName: "chevron.up")
                        .font(.system(size: size * 0.033, weight: .bold))
                        .foregroundStyle(paint.label(selected).opacity(0.9))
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
                .fill(RadialGradient(colors: paint.center,
                                     center: .top, startRadius: 0, endRadius: size * 0.25))
                .shadow(color: Color.ink.opacity(0.24), radius: 6, y: 4)
            Circle().inset(by: 4).stroke(paint.border(false), lineWidth: 1)
            if let active {
                let children = items.indices.contains(active) ? (items[active].children?.count ?? 0) : 0
                let fan = SubmenuFan(parent: active, roots: count, count: children)
                let sweep = 0.36 / Double(leaf == nil ? count : SubmenuFan.slots)
                let bearing = leaf.map(fan.angle) ?? RingGeometry.angle(active, count: count)
                Circle().inset(by: 4)
                    .trim(from: 0.5 - sweep, to: 0.5 + sweep)
                    .stroke(paint.theme == .neon ? paint.glow : palette.0, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .shadow(color: paint.theme == .neon ? paint.light : .clear, radius: 4)
                    .rotationEffect(.radians(bearing - .pi))
                    .transaction { transaction in
                        // Avoid sweeping the long way around when crossing the zero-angle seam.
                        if mode != .editor { transaction.animation = nil }
                    }
            }
            VStack(spacing: size * 0.009) {
                if mode == .editor {
                    Text(config.trigger.glyph)
                        .font(.system(size: size * (config.trigger.glyph.count > 1 ? 0.061 : 0.082), weight: .medium))
                    Text(config.trigger.label.uppercased())
                        .tracking(config.trigger.glyph.count > 1 ? 0 : 1.3)
                        .lineLimit(1).minimumScaleFactor(0.55).frame(width: size * 0.25)
                        .font(.system(size: size * 0.026, weight: .bold, design: .rounded))
                        .foregroundStyle(paint.centerDetail)
                } else if let projectName {
                    Text(projectName).font(.system(size: max(11, size * 0.043), weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.72).truncationMode(.middle).frame(width: size * 0.255)
                    Text(pointedItem?.displayName ?? "项目轮盘")
                        .font(.system(size: max(10, size * 0.031), weight: .medium))
                        .foregroundStyle(paint.centerDetail)
                } else if crossing {
                    Text("滑向外圈")
                        .font(.system(size: max(11, size * 0.039), weight: .semibold))
                    Text("停留切换")
                        .font(.system(size: max(10, size * 0.031), weight: .medium))
                        .foregroundStyle(paint.centerDetail)
                } else if let item = pointedItem, let primary = item.primaryAction {
                    Text(primary.displayName)
                        .font(.system(size: max(11, size * 0.039), weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8).frame(width: size * 0.25)
                    Text(sessionTarget != nil ? instruction : !item.hasSubmenu ? "松开执行" : branch == nil ? "停留展开" : "滑向外圈")
                        .font(.system(size: max(10, size * 0.031), weight: .medium))
                        .foregroundStyle(paint.centerDetail)
                } else {
                    if let chord = pointedItem?.chord, chord.isValid {
                        Text(chord.title)
                            .font(.system(size: size * 0.058, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.5).frame(width: size * 0.245)
                    } else {
                        Image(systemName: hubIcon)
                            .font(.system(size: size * 0.057, weight: .semibold))
                    }
                    Text(instruction)
                        .font(.system(size: max(10, size * 0.032), weight: .medium))
                }
            }
            .foregroundStyle(paint.centerText)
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
            let tick = paint.theme == .neon ? paint.glow : Color(hex: 0x8987ad)
            context.stroke(marks, with: .color(tick.opacity(0.50)), lineWidth: 1)
            if let active {
                let angle = RingGeometry.angle(active, count: count)
                var cursor = Path()
                cursor.addArc(center: .init(x: mid, y: mid), radius: size * 0.537,
                              startAngle: .radians(angle - 0.16), endAngle: .radians(angle + 0.16), clockwise: false)
                context.stroke(cursor, with: .color(paint.theme == .neon ? paint.glow : palette.1),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
        }.frame(width: size * 1.13, height: size * 1.13)
    }
}
