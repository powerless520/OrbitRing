import Foundation
#if canImport(OrbitCore)
import OrbitCore
#endif

enum GestureEngine {
    #if canImport(OrbitCore)
    static let rust = ProcessInfo.processInfo.environment["ORBITRING_ENGINE"] != "native" &&
        orbit_abi_version() == 4 && MemoryLayout<OrbitWorkflow>.stride == 16 &&
        MemoryLayout<OrbitState>.stride == 56 && MemoryLayout<OrbitInput>.stride == 64 &&
        CoreConfig.supportsCurrentFormats

    static let empty = OrbitState(last_ms: 0, open_ms: -1, root: -1, branch: -1, leaf: -1, returned: 0,
                                  anchor_x: 0, anchor_y: 0, turned: 0)

    static func layout(_ items: [RingAction]) -> UInt64 {
        guard (3...8).contains(items.count) else { return 0 }
        var layout: UInt64 = 0
        for (index, item) in items.enumerated() {
            var width = 1
            if item.hasSubmenu {
                guard let count = item.children?.count, (3...8).contains(count) else { return 0 }
                width = count
            }
            layout |= UInt64(width) << (8 * index)
        }
        return layout
    }
    #else
    static let rust = false
    #endif
}

struct GestureSettings: Codable, Equatable {
    var continuous = false
    var dwellMs: Double = 250
    var turnAngle: Double = 60
    var turnDistance: Double = 44

    mutating func normalize() {
        if !(100...600).contains(dwellMs) { dwellMs = 250 }
        if !(35...90).contains(turnAngle) { turnAngle = 60 }
        if !(24...80).contains(turnDistance) { turnDistance = 44 }
    }
}

struct Flick {
    let start: CGPoint
    let time: TimeInterval

    static func threshold(_ size: CGFloat) -> CGFloat { max(80, size * 0.28) }

    static func hint(size: CGFloat, delay: TimeInterval) -> String {
        let ms = Int((min(delay, 0.28) * 1000).rounded())
        let points = Int(threshold(size).rounded(.up))
        return "按下后立即向目标划出至少 \(points) pt，在 55–\(ms) 毫秒内松键可提前执行。慢一些仍可长按选择，靠近屏幕边缘请长按。"
    }

    func qualifies(at point: CGPoint, time now: TimeInterval, size: CGFloat, screen: CGRect,
                   span: CGFloat? = nil) -> Bool {
        let elapsed = now - time
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            return screen.contains(point) &&
                RingGeometry.center(near: start, frame: screen, diameter: span ?? size) == start &&
                orbit_v1_flick(elapsed * 1000, Double(point.x - start.x), Double(start.y - point.y), Double(size)) == 1
        }
        #endif
        let distance = hypot(point.x - start.x, point.y - start.y)
        return (0.055...0.28).contains(elapsed) && distance >= Self.threshold(size)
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
        var outsideFan = false
        var crossing = false

        func target(in items: [RingAction]) -> RingAction? {
            guard !outsideFan, !crossing, let root, items.indices.contains(root) else { return nil }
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
    private let settings: GestureSettings
    var dwellInterval: TimeInterval { settings.dwellMs / 1000 }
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
    private var pendingSwitch: (index: Int, anchor: CGPoint, deadline: TimeInterval)?
    #if canImport(OrbitCore)
    private var core = GestureEngine.empty
    private let layout: UInt64
    #endif

    init(items: [RingAction], size: CGFloat, origin: CGPoint, frame: CGRect, preview: Bool,
         settings: GestureSettings = GestureSettings()) {
        var tuning = settings
        tuning.normalize()
        self.settings = tuning
        self.items = items
        self.origin = origin
        self.preview = preview
        self.frame = frame
        #if canImport(OrbitCore)
        layout = GestureEngine.layout(items)
        #endif
        let factor = Self.diameter(1, items: items)
        self.size = Self.fittedSize(size, factor: factor, origin: origin, frame: frame)
        span = self.size * factor
        center = RingGeometry.center(near: origin, frame: frame, diameter: span)
    }

    private static func fittedSize(_ size: CGFloat, factor: CGFloat, origin: CGPoint, frame: CGRect) -> CGFloat {
        let usable = min(frame.width, frame.height) - 40
        let clearance = min(origin.x - frame.minX, frame.maxX - origin.x, origin.y - frame.minY, frame.maxY - origin.y)
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            return CGFloat(orbit_v1_fit(Double(size), Double(factor), Double(usable), Double(clearance), 16))
        }
        #endif
        let normal = min(size, max(1, usable / factor))
        let margin = normal * factor / 2 + 16
        let blend = max(0, min(1, 1 - clearance / margin))
        return min(normal, max(240, normal * (1 - 0.18 * blend)))
    }

    static func diameter(_ size: CGFloat, items: [RingAction], expandBuiltInMenus: Bool = false) -> CGFloat {
        items.contains(where: { $0.hasSubmenu || (expandBuiltInMenus && $0.hasBuiltInMenu) }) ? size * 1.58 : size
    }

    var awaitingBranch: Bool {
        #if canImport(OrbitCore)
        if GestureEngine.rust { return core.open_ms >= 0 }
        #endif
        return hoverStart != nil
    }

    var selection: RingAction? {
        guard let target = aim.target(in: items), target.kind != .unassigned else { return nil }
        return target.kind == .group || target.hasSubmenu ? target.primaryAction : target
    }

    // A flick that ends before presentation has no hover history and cannot open a submenu.
    func directSelection(at cursor: CGPoint) -> RingAction? {
        guard !preview, center == origin else { return nil }
        var fresh = self
        fresh.aim = Aim()
        fresh.hoverStart = nil
        fresh.pendingSwitch = nil
        fresh.returnedToHub = false
        #if canImport(OrbitCore)
        fresh.core = GestureEngine.empty
        #endif
        fresh.track(cursor, time: 0)
        return fresh.selection
    }

    // Reuse the dwell timer. Movement may have extended the deadline since the last wake-up.
    func nextWakeDelay(at time: TimeInterval) -> TimeInterval? {
        if let pendingSwitch { return max(0, pendingSwitch.deadline - time) }
        return awaitingBranch ? dwellInterval : nil
    }

    // A wide fan overlaps other roots. While travelling underneath it, keep the
    // engine on its open parent and suppress both the parent default and the root below.
    private mutating func crossingFan(_ cursor: CGPoint, dx: CGFloat, dy: CGFloat, radius: CGFloat,
                                      time: TimeInterval, releasing: Bool) -> Bool {
        guard let parent = aim.branch, radius < size * 0.49, radius > size * RingGeometry.neutralRatio,
              frame.contains(cursor), hypot(cursor.x - origin.x, cursor.y - origin.y) >= (origin == center ? 10 : 28),
              let count = items[parent].children?.count else { return false }
        #if canImport(OrbitCore)
        // The continuous gesture measures the second stroke from its turn, not the hub.
        if GestureEngine.rust && core.turned != 0 { return false }
        #endif
        guard let index = RingGeometry.selection(dx: dx, dy: dy, size: size, count: items.count, previous: parent),
              index != parent,
              SubmenuFan(parent: parent, roots: items.count, count: count).hit(dx: dx, dy: dy, previous: nil) != nil
        else { return false }

        if let pendingSwitch, pendingSwitch.index == index,
           hypot(cursor.x - pendingSwitch.anchor.x, cursor.y - pendingSwitch.anchor.y) <= 4 {
            // A release must never choose a different root before it was highlighted.
            return releasing || time < pendingSwitch.deadline
        }
        pendingSwitch = (index, cursor, time + 0.18)
        return true
    }

    // Keep the Mac fan projection separate from the shared full-circle replay format.
    mutating func trackOnScreen(_ cursor: CGPoint, time: TimeInterval, releasing: Bool = false) {
        let previous = aim
        let dx = cursor.x - center.x, dy = center.y - cursor.y
        let radius = hypot(dx, dy)
        if crossingFan(cursor, dx: dx, dy: dy, radius: radius, time: time, releasing: releasing) {
            aim = Aim(root: previous.branch, branch: previous.branch, crossing: true)
            return
        }
        pendingSwitch = nil
        aim.crossing = false
        aim.outsideFan = false
        track(cursor, time: time)
        guard let parent = aim.branch, let children = items[parent].children else { return }
        if radius >= size * 0.51 {
            let fan = SubmenuFan(parent: parent, roots: items.count, count: children.count)
            aim.leaf = fan.hit(dx: dx, dy: dy, previous: previous.branch == parent ? previous.leaf : nil)
            // Releasing over empty space must not run the parent’s default action.
            aim.outsideFan = aim.leaf == nil
        } else if radius >= size * 0.49 && aim.leaf == nil {
            aim.outsideFan = true
        }
    }

    mutating func track(_ cursor: CGPoint, time: TimeInterval) {
        let dx = cursor.x - center.x, dy = center.y - cursor.y
        let constrained = origin != center || preview
        let radius = hypot(cursor.x - origin.x, cursor.y - origin.y)
        // Both engines discard throws past an unopened group. Recover only groups with an explicit release action.
        let wasOpen = aim.branch != nil
        defer {
            if !wasOpen, aim.root == nil, !constrained, radius > size / 2, frame.contains(cursor),
               let index = RingGeometry.selection(dx: dx, dy: dy, size: size, count: items.count),
               items[index].hasSubmenu, items[index].primaryAction != nil {
                aim = Aim(root: index)
            }
        }
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            guard core.root != -2 else { return }
            let sample = OrbitInput(ms: time * 1000, dx: Double(dx), dy: Double(dy),
                                    travel: frame.contains(cursor) ? Double(radius) : 0,
                                    diameter: Double(size), bounded: constrained ? 1 : 0,
                                    shifted: origin != center ? 1 : 0, dwell_ms: UInt32(settings.dwellMs),
                                    turn_angle: settings.continuous ? UInt32(settings.turnAngle) : 0,
                                    turn_distance: settings.turnDistance)
            core = orbit_v2_step(layout, core, sample)
            aim = Aim(root: core.root < 0 ? nil : Int(core.root),
                      branch: core.branch < 0 ? nil : Int(core.branch),
                      leaf: core.leaf < 0 ? nil : Int(core.leaf))
            return
        }
        #endif
        let distance = hypot(dx, dy)
        let limit = aim.branch == nil ? size/2 : span/2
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
        if let index, items[index].hasSubmenu, distance > size / 2 {
            aim = Aim()
            hoverStart = nil
            return
        }
        if index != aim.root || (aim.branch == nil && hoverStart == nil && index.map { items[$0].hasSubmenu } == true) {
            aim = Aim(root: index)
            hoverStart = index.flatMap { items[$0].hasSubmenu ? time : nil }
        } else {
            aim.leaf = nil
            if let start = hoverStart, time - start >= dwellInterval, distance <= size * 0.5 {
                aim.branch = index
                hoverStart = nil
            }
        }
    }
}
