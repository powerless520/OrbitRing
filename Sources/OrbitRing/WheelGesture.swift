import Foundation
import COrbitCore

struct Flick {
    static let earliest = orbit_flick_start_ms() / 1000
    static let latest = orbit_flick_end_ms() / 1000
    let start: CGPoint
    let time: TimeInterval

    func qualifies(at point: CGPoint, time now: TimeInterval, size: CGFloat, screen: CGRect,
                   span: CGFloat? = nil) -> Bool {
        let room = screen.contains(point)
            && RingGeometry.center(near: start, frame: screen, diameter: span ?? size) == start
        return orbit_flick((now - time) * 1000, point.x - start.x, point.y - start.y, size, room ? 1 : 0) != 0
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
    static let dwell = orbit_dwell_ms() / 1000
    private static let initial = OrbitState(open_at_ms: -1, root: -1, branch: -1, leaf: -1, rearm: 0)
    private var state = initial
    private let groups: UInt32
    private let bounds: UInt32

    var aim: Aim {
        Aim(root: state.root < 0 ? nil : Int(state.root),
            branch: state.branch < 0 ? nil : Int(state.branch),
            leaf: state.leaf < 0 ? nil : Int(state.leaf))
    }
    let items: [RingAction]
    let size: CGFloat
    let origin: CGPoint
    let center: CGPoint
    let span: CGFloat
    private let preview: Bool
    private let frame: CGRect

    init(items: [RingAction], size: CGFloat, origin: CGPoint, frame: CGRect, preview: Bool) {
        self.items = items
        self.origin = origin
        self.preview = preview
        self.frame = frame
        let factor = Self.diameter(1, items: items)
        let clearance = min(origin.x - frame.minX, frame.maxX - origin.x, origin.y - frame.minY, frame.maxY - origin.y)
        self.size = orbit_fit(size, factor, min(frame.width, frame.height), clearance, 40, 16)
        span = self.size * factor
        center = RingGeometry.center(near: origin, frame: frame, diameter: span)
        bounds = (preview ? 1 : 0) | (center != origin ? 2 : 0)
        // The ABI carries only child counts. All actions and user data stay in Swift.
        var layout: UInt32 = 0
        for (index, item) in items.prefix(8).enumerated() where item.kind == .group {
            let count = item.children?.count ?? 0
            layout |= UInt32((3...8).contains(count) ? count : 15) << (4 * index)
        }
        groups = layout
    }

    static func diameter(_ size: CGFloat, items: [RingAction]) -> CGFloat {
        items.contains(where: { $0.kind == .group }) ? size * 1.58 : size
    }

    var awaitingBranch: Bool { state.open_at_ms >= 0 }

    var selection: RingAction? {
        guard let target = aim.target(in: items), target.kind != .group, target.kind != .unassigned else { return nil }
        return target
    }

    // A flick that ends before presentation has no hover history and cannot open a submenu.
    func directSelection(at cursor: CGPoint) -> RingAction? {
        guard !preview, center == origin else { return nil }
        var fresh = self
        fresh.state = Self.initial
        fresh.track(cursor, time: 0)
        return fresh.selection
    }

    mutating func track(_ cursor: CGPoint, time: TimeInterval) {
        let travel = frame.contains(cursor) ? hypot(cursor.x - origin.x, cursor.y - origin.y) : 0
        state = orbit_track(state, groups, Int32(items.count), cursor.x - center.x, center.y - cursor.y,
                            size, travel, time * 1000, bounds)
    }
}
