import Foundation
#if canImport(OrbitCore)
import OrbitCore
#endif

/// All offsets use a downward y axis. Index 0 points up, increasing clockwise.
enum RingGeometry {
    static let neutralRatio = 0.17

    static func angle(_ index: Int, count: Int) -> Double {
        Double(index) * 2 * .pi / Double(count) - .pi / 2
    }

    static func bearing(_ index: Int, count: Int, leaf: Int?, children: Int) -> Double {
        let parent = angle(index, count: count)
        guard let leaf, (0..<children).contains(leaf) else { return parent }
        return parent + Double(leaf) * 2 * .pi / Double(children)
    }

    static func selection(dx: CGFloat, dy: CGFloat, size: CGFloat, count: Int, previous: Int? = nil) -> Int? {
        let radius = hypot(dx, dy)
        guard count > 0, radius > size * neutralRatio else { return nil }
        #if canImport(OrbitCore)
        if GestureEngine.rust, (3...8).contains(count) {
            let result = orbit_v1_direction(Double(dx), Double(dy), Int32(count), Int32(clamping: previous ?? -1))
            return result < 0 ? nil : Int(result)
        }
        #endif
        let turns = (atan2(dy, dx) + .pi / 2) / (2 * .pi)
        let next = (Int(floor(turns * Double(count) + 0.5)) + count) % count
        guard let previous, previous != next, (0..<count).contains(previous) else { return next }
        // Hysteresis only on a transition. Cap at 3° so the hub never feels sticky.
        let delta = abs(turns - floor(turns) - Double(previous) / Double(count))
        let distance = min(delta, 1 - delta) * 2 * .pi
        let buffer = min(.pi / 60, 4 / radius)
        return distance < .pi / Double(count) + buffer ? previous : next
    }

    static func center(near origin: CGPoint, frame: CGRect, diameter: CGFloat) -> CGPoint {
        let margin = diameter * 0.5 + 16
        func clamped(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            guard high - low > 2 * margin else { return (low + high) / 2 }
            return max(low + margin, min(value, high - margin))
        }
        return CGPoint(x: clamped(origin.x, frame.minX, frame.maxX),
                       y: clamped(origin.y, frame.minY, frame.maxY))
    }

    /// Near display edges the panel shifts inwards. Releasing without aiming must still cancel.
    static func target(at cursor: CGPoint, origin: CGPoint, center: CGPoint, size: CGFloat, count: Int) -> Int? {
        guard hypot(cursor.x - origin.x, cursor.y - origin.y) >= 10 else { return nil }
        // A shifted wheel can start outside the cursor. Require a hit inside it in this case.
        if origin != center && hypot(cursor.x - center.x, cursor.y - center.y) > size / 2 { return nil }
        return selection(dx: cursor.x - center.x, dy: center.y - cursor.y, size: size, count: count)
    }
}

/// The first child is straight ahead. Wrap the remaining indices around that axis,
/// keeping adjacent choices one slot apart even when the menu has only three items.
struct SubmenuFan {
    static let slots = 15
    static let step = 2 * Double.pi / Double(slots)
    let parent: Int
    let roots: Int
    let count: Int

    private var axis: Double { RingGeometry.angle(parent, count: roots) }
    private var first: Int { -(count - 1) / 2 }
    private var last: Int { count / 2 }

    func angle(_ index: Int) -> Double {
        axis + Double(index <= last ? index : index - count) * Self.step
    }

    func hit(dx: CGFloat, dy: CGFloat, previous: Int?) -> Int? {
        let offset = atan2(dy, dx) - axis
        let slot = atan2(sin(offset), cos(offset)) / Self.step
        guard slot >= Double(first) - 0.5, slot < Double(last) + 0.5 else { return nil }
        if let previous, (0..<count).contains(previous) {
            let old = previous <= last ? previous : previous - count
            if abs(slot - Double(old)) < 0.56 { return previous }
        }
        let index = Int(floor(slot + 0.5))
        return index < 0 ? index + count : index
    }
}
