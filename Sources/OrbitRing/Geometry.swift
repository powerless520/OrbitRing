import Foundation
import COrbitCore

/// All offsets use a downward y axis. Index 0 points up, increasing clockwise.
enum RingGeometry {
    static let neutralRatio = orbit_hub_ratio()

    static func angle(_ index: Int, count: Int) -> Double {
        orbit_bearing(Int32(index), Int32(count), -1, 0)
    }

    static func bearing(_ index: Int, count: Int, leaf: Int?, children: Int) -> Double {
        orbit_bearing(Int32(index), Int32(count), Int32(leaf ?? -1), Int32(children))
    }

    static func selection(dx: CGFloat, dy: CGFloat, size: CGFloat, count: Int, previous: Int? = nil) -> Int? {
        guard (3...8).contains(count), hypot(dx, dy) > size * neutralRatio else { return nil }
        let result = orbit_direction(dx, dy, Int32(count), Int32(clamping: previous ?? -1))
        return result < 0 ? nil : Int(result)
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
