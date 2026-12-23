import Foundation

/// All offsets use a downward y axis. Index 0 points up, increasing clockwise.
enum RingGeometry {
    static let neutralRatio = 0.17

    static func angle(_ index: Int, count: Int) -> Double {
        Double(index) * 2 * .pi / Double(count) - .pi / 2
    }

    static func selection(dx: CGFloat, dy: CGFloat, size: CGFloat, count: Int) -> Int? {
        guard count > 0, hypot(dx, dy) > size * neutralRatio else { return nil }
        let turns = (atan2(dy, dx) + .pi / 2) / (2 * .pi)
        return (Int(floor(turns * Double(count) + 0.5)) + count) % count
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
