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

        func target(in items: [RingAction]) -> RingAction? {
            guard let root, items.indices.contains(root) else { return nil }
            guard let leaf else { return items[root] }
            guard let children = items[root].children, children.indices.contains(leaf) else { return nil }
            return children[leaf]
        }

        func feedbackIndex(after previous: Aim, in items: [RingAction]) -> Int? {
            guard root != previous.root || (leaf != nil && leaf != previous.leaf),
                  let item = target(in: items), item.kind != .unassigned else { return nil }
            return leaf ?? root
        }
    }
    static let dwell: TimeInterval = 0.25
    private(set) var aim = Aim()
    let items: [RingAction]
    let size: CGFloat
    let origin: CGPoint
    let center: CGPoint
    let span: CGFloat
    private let preview: Bool
    private let frame: CGRect
    private var hoverStart: TimeInterval?
    private var returnedToHub = false

    init(items: [RingAction], size: CGFloat, origin: CGPoint, frame: CGRect, preview: Bool) {
        self.items = items
        self.origin = origin
        self.preview = preview
        self.frame = frame
        let factor = Self.diameter(1, items: items)
        let normal = min(size, max(1, (min(frame.width, frame.height) - 40) / factor))
        let clearance = min(origin.x - frame.minX, frame.maxX - origin.x, origin.y - frame.minY, frame.maxY - origin.y)
        let margin = normal * factor / 2 + 16
        let blend = max(0, min(1, 1 - clearance / margin))
        self.size = min(normal, max(240, normal * (1 - 0.18 * blend)))
        span = self.size * factor
        center = RingGeometry.center(near: origin, frame: frame, diameter: span)
    }

    static func diameter(_ size: CGFloat, items: [RingAction]) -> CGFloat {
        items.contains(where: { $0.kind == .group }) ? size * 1.58 : size
    }

    var awaitingBranch: Bool { hoverStart != nil }

    var selection: RingAction? {
        guard let target = aim.target(in: items), target.kind != .group, target.kind != .unassigned else { return nil }
        return target
    }

    // A flick that ends before presentation has no hover history and cannot open a submenu.
    func directSelection(at cursor: CGPoint) -> RingAction? {
        guard !preview, center == origin else { return nil }
        var fresh = self
        fresh.aim = Aim()
        fresh.hoverStart = nil
        fresh.returnedToHub = false
        fresh.track(cursor, time: 0)
        return fresh.selection
    }

    mutating func track(_ cursor: CGPoint, time: TimeInterval) {
        let dx = cursor.x - center.x, dy = center.y - cursor.y
        let distance = hypot(dx, dy)
        let constrained = origin != center || preview
        let limit = aim.branch == nil ? size/2 : span/2
        let radius = hypot(cursor.x - origin.x, cursor.y - origin.y)
        let hub = size * RingGeometry.neutralRatio
        // Apply the extra margin only after a deliberate return, never to the initial aim.
        if distance <= hub, aim.root != nil { returnedToHub = true }
        guard frame.contains(cursor), radius >= (origin == center ? 10 : 28), distance > hub + (returnedToHub ? 4 : 0),
              !constrained || distance <= limit else {
            aim = Aim()
            hoverStart = nil
            return
        }
        returnedToHub = false
        if let parent = aim.branch, distance >= size * 0.49, let children = items[parent].children {
            let angle = Double(parent) * 2 * .pi / Double(items.count)
            aim.leaf = distance < size * 0.51 ? nil :
                RingGeometry.selection(dx: dx*cos(angle) + dy*sin(angle),
                                       dy: dy*cos(angle) - dx*sin(angle), size: size, count: children.count, previous: aim.leaf)
            return
        }
        let index = RingGeometry.selection(dx: dx, dy: dy, size: size, count: items.count, previous: aim.root)
        // Unbounded throws still work for direct actions. Submenus require an uninterrupted hit.
        if let index, items[index].kind == .group, distance > size / 2 {
            aim = Aim()
            hoverStart = nil
            return
        }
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
