import Foundation

struct Flick {
    let start: CGPoint
    let time: TimeInterval

    func qualifies(at point: CGPoint, time now: TimeInterval, size: CGFloat, screen: CGRect,
                   span: CGFloat? = nil) -> Bool {
        let elapsed = now - time
        let distance = hypot(point.x - start.x, point.y - start.y)
        return (0.055...0.28).contains(elapsed) && distance >= max(80, size * 0.28)
            && screen.contains(point)
            && RingGeometry.center(near: start, frame: screen, diameter: span ?? size) == start
    }
}

/// A held sector opens its children on the same axis. Returning to the hub clears both rings.
struct WheelGesture {
    struct Aim: Equatable {
        var root: Int?
        var branch: Int?
        var leaf: Int?
    }
    static let dwell: TimeInterval = 0.25
    private(set) var aim = Aim()
    let items: [RingAction]
    let size: CGFloat
    let origin: CGPoint
    let center: CGPoint
    let span: CGFloat
    private let preview: Bool
    private var hoverStart: TimeInterval?

    init(items: [RingAction], size: CGFloat, origin: CGPoint, frame: CGRect, preview: Bool) {
        self.items = items
        self.size = size
        self.origin = origin
        self.preview = preview
        span = Self.diameter(size, items: items)
        center = RingGeometry.center(near: origin, frame: frame, diameter: span)
    }

    static func diameter(_ size: CGFloat, items: [RingAction]) -> CGFloat {
        items.contains(where: { $0.kind == .group }) ? size * 1.58 : size
    }

    var awaitingBranch: Bool { hoverStart != nil }

    var selection: RingAction? {
        guard let index = aim.root else { return nil }
        let item = items[index]
        if item.kind == .group {
            guard let child = aim.leaf else { return nil }
            return item.children?[child]
        }
        return item
    }

    mutating func track(_ cursor: CGPoint, time: TimeInterval) {
        let dx = cursor.x - center.x, dy = center.y - cursor.y
        let distance = hypot(dx, dy)
        let constrained = origin != center || preview
        let limit = aim.branch == nil ? size/2 : span/2
        let radius = hypot(cursor.x - origin.x, cursor.y - origin.y)
        guard radius >= 10, distance > size * RingGeometry.neutralRatio,
              !constrained || distance <= limit else {
            aim = Aim()
            hoverStart = nil
            return
        }
        if let parent = aim.branch, distance >= size * 0.49, let children = items[parent].children {
            let angle = Double(parent) * 2 * .pi / Double(items.count)
            aim.leaf = distance < size * 0.51 ? nil :
                RingGeometry.selection(dx: dx*cos(angle) + dy*sin(angle),
                                       dy: dy*cos(angle) - dx*sin(angle), size: size, count: children.count)
            return
        }
        let index = RingGeometry.selection(dx: dx, dy: dy, size: size, count: items.count)
        if index != aim.root {
            aim = Aim(root: index)
            hoverStart = index.flatMap { items[$0].kind == .group ? time : nil }
        } else {
            aim.leaf = nil
            if let start = hoverStart, time - start >= Self.dwell, distance <= size * 0.5 {
                aim.branch = index
                hoverStart = nil
            }
        }
    }
}
