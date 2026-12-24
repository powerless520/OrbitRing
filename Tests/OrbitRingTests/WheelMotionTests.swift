import XCTest
@testable import OrbitRing

final class WheelMotionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let origin = CGPoint(x: 700, y: 450)

    private func at(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + cos(angle) * radius, y: origin.y - sin(angle) * radius)
    }

    func testBothDirectionsAtEveryBoundaryAndImmediateCancellation() {
        var raw = 0, stable = 0, cases = 0
        for count in 3...8 {
            let items = (0..<count).map { _ in RingAction(kind: .terminal) }
            for i in items.indices {
                for sign in [-1, 1] {
                    var wheel = WheelGesture(items: items, size: 330, origin: origin, frame: screen, preview: false)
                    let angle = RingGeometry.angle(i, count: count) + CGFloat(sign) * .pi / CGFloat(count)
                    var sampleTime: TimeInterval = 0
                    func sample(_ offset: CGFloat) -> Int? {
                        let cursor = at(angle + CGFloat(sign) * offset / 120, 120)
                        wheel.track(cursor, time: sampleTime)
                        return RingGeometry.selection(dx: cursor.x - origin.x, dy: origin.y - cursor.y,
                                                      size: 330, count: count)
                    }
                    var previous = sample(-12)
                    XCTAssertEqual(wheel.aim.root, i)
                    for j: CGFloat in [1, -1, 2, -2, 1.5, -1.5, 2.5, -2.5, 3, -3] {
                        let before = wheel.aim
                        let next = sample(j)
                        if next != previous { raw += 1 }
                        if before != wheel.aim { stable += 1 }
                        previous = next
                    }
                    _ = sample(6)
                    XCTAssertEqual(wheel.aim.root, (i + sign + count) % count)
                    wheel.track(origin, time: 0.2)
                    sampleTime = 0.21
                    XCTAssertNil(wheel.selection)
                    _ = sample(-1)
                    XCTAssertEqual(wheel.aim.root, i, "Re-entering from the hub takes a fresh bearing")
                    cases += 1
                }
            }
        }
        XCTAssertEqual(cases, 66)
        XCTAssertEqual(raw, 660)
        XCTAssertEqual(stable, 0)
    }

    func testThreeDegreeCapAndFarSideWrap() {
        func aim(_ degrees: Double, radius: Double, previous: Int) -> Int? {
            let a = degrees * .pi / 180
            return RingGeometry.selection(dx: radius * sin(a), dy: -radius * cos(a),
                                          size: 330, count: 8, previous: previous)
        }
        XCTAssertEqual(aim(25, radius: 60, previous: 0), 0)
        XCTAssertEqual(aim(26, radius: 60, previous: 0), 1)
        XCTAssertEqual(aim(24, radius: 240, previous: 0), 1)
        XCTAssertEqual(aim(-90, radius: 100, previous: 7), 6)
        XCTAssertEqual(aim(-22, radius: 120, previous: 7), 7)
    }

    func testJitterPreservesDwellAndRotatedChildUntilGap() {
        var items = RingAction.defaults
        items[2] = RingAction(kind: .group)
        let children = Array(RingAction.defaults.prefix(4))
        items[2].children = children
        var wheel = WheelGesture(items: items, size: 330, origin: origin, frame: screen, preview: false)
        let angle = RingGeometry.angle(2, count: items.count)
        let edge = angle + .pi / Double(items.count)
        wheel.track(at(edge - 0.08, 120), time: 0)
        wheel.track(at(edge + 0.015, 120), time: 0.251)
        XCTAssertEqual(wheel.aim.branch, 2)
        let leaf = angle + .pi / Double(children.count)
        wheel.track(at(leaf - 0.06, 210), time: 0.26)
        wheel.track(at(leaf + 0.012, 210), time: 0.27)
        XCTAssertEqual(wheel.selection, children[0])
        wheel.track(at(leaf + 0.04, 210), time: 0.28)
        XCTAssertEqual(wheel.selection, children[1])
        wheel.track(at(leaf, 165), time: 0.29)
        XCTAssertNil(wheel.selection)
        wheel.track(at(leaf - 0.002, 210), time: 0.30)
        XCTAssertEqual(wheel.selection, children[0])
    }

    func testCornerFitAndBoundedReleaseOnNegativeDisplay() {
        let frame = CGRect(x: -1440, y: -160, width: 1440, height: 830)
        var items = RingAction.defaults
        items[1] = RingAction(kind: .group)
        for x in [frame.minX, frame.maxX - 1] {
            for y in [frame.minY, frame.maxY - 1] {
                let start = CGPoint(x: x, y: y)
                var wheel = WheelGesture(items: items, size: 330, origin: start, frame: frame, preview: false)
                XCTAssertEqual(wheel.size, 270.6, accuracy: 0.3)
                XCTAssertTrue(frame.insetBy(dx: wheel.span/2, dy: wheel.span/2).contains(wheel.center))
                wheel.track(start, time: 0)
                XCTAssertNil(wheel.selection)
                let inside = CGPoint(x: wheel.center.x, y: wheel.center.y + 106)
                wheel.track(inside, time: 0.1)
                XCTAssertEqual(wheel.selection, items[0])
                wheel.track(CGPoint(x: wheel.center.x, y: wheel.center.y + 150), time: 0.2)
                XCTAssertNil(wheel.selection)
            }
        }
    }

    func testPartialShiftProtectsAgainstTinyMovementAndCrossingScreen() {
        let start = CGPoint(x: 70, y: 400)
        var wheel = WheelGesture(items: RingAction.defaults, size: 330, origin: start, frame: screen, preview: false)
        XCTAssertNotEqual(wheel.center, start)
        wheel.track(CGPoint(x: 70, y: 423), time: 0.12)
        XCTAssertNil(wheel.selection)
        wheel.track(CGPoint(x: 70, y: 437), time: 0.13)
        XCTAssertNotNil(wheel.selection)
        var unbounded = WheelGesture(items: RingAction.defaults, size: 330, origin: origin, frame: screen, preview: false)
        XCTAssertEqual(unbounded.size, 330)
        unbounded.track(CGPoint(x: 1400, y: 450), time: 0.15)
        XCTAssertNotNil(unbounded.selection)
        unbounded.track(CGPoint(x: 1442, y: 450), time: 0.18)
        XCTAssertNil(unbounded.selection)
    }

    func testDirectReleaseSkipsPreviewGroupAndOffscreenTargets() {
        var items = RingAction.defaults
        items[1] = RingAction(kind: .group)
        let main = WheelGesture(items: items, size: 330, origin: origin, frame: screen, preview: false)
        let top = at(-.pi / 2, 110)
        XCTAssertEqual(main.directSelection(at: top), items[0])
        XCTAssertNil(main.directSelection(at: at(RingGeometry.angle(1, count: items.count), 120)))
        XCTAssertNil(main.directSelection(at: at(0, 900)))
        XCTAssertNil(main.directSelection(at: origin))
        XCTAssertNil(WheelGesture(items: items, size: 330, origin: origin, frame: screen, preview: true)
            .directSelection(at: top))
        let edge = WheelGesture(items: items, size: 330, origin: .zero, frame: screen, preview: false)
        XCTAssertNil(edge.directSelection(at: CGPoint(x: edge.center.x, y: edge.center.y + 120)))
    }

    func testQuickFlickBoundsTimeAndFullSpan() {
        let flick = Flick(start: origin, time: 0)
        XCTAssertTrue(flick.qualifies(at: at(0, 100), time: 0.055, size: 330, screen: screen))
        XCTAssertTrue(flick.qualifies(at: at(0, 100), time: 0.28, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: at(0, 90), time: 0.13, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: at(0, 800), time: 0.14, size: 330, screen: screen))
        let edge = Flick(start: CGPoint(x: 205, y: 450), time: 0)
        XCTAssertFalse(edge.qualifies(at: origin, time: 0.12, size: 330, screen: screen, span: 521))
    }
}
