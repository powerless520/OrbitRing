import XCTest
@testable import OrbitRing

final class SubmenuAimTests: XCTestCase {
    private let origin = CGPoint(x: 620, y: 450)

    private func opened(parent: Int = 1, roots: Int = 5, count: Int = 7, preview: Bool = false,
                        shifted: Bool = false) -> WheelGesture {
        var items = (0..<roots).map { _ in RingAction(kind: .terminal) }
        var group = RingAction(kind: .group)
        group.children = (0..<count).map { _ in RingAction(kind: .folder, target: "~") }
        group.primaryID = group.children?.first?.id
        items[parent] = group
        var wheel = WheelGesture(items: items, size: 330, origin: shifted ? CGPoint(x: 15, y: 20) : origin,
                                 frame: CGRect(x: 0, y: 0, width: 1240, height: 900), preview: preview)
        let start = point(wheel, angle: RingGeometry.angle(parent, count: roots), fraction: 0.33)
        wheel.trackOnScreen(start, time: 0)
        wheel.trackOnScreen(start, time: 0.26)
        XCTAssertEqual(wheel.aim.branch, parent)
        return wheel
    }

    private func point(_ wheel: WheelGesture, angle: CGFloat, fraction: CGFloat) -> CGPoint {
        CGPoint(x: wheel.center.x + wheel.size * fraction * cos(angle),
                y: wheel.center.y - wheel.size * fraction * sin(angle))
    }

    func testStraightPathToBothEndsOfScreenshotFan() {
        for leaf in [3, 4] {
            var wheel = opened()
            let fan = SubmenuFan(parent: 1, roots: 5, count: 7)
            let start = point(wheel, angle: fan.angle(0), fraction: 0.33)
            let end = point(wheel, angle: fan.angle(leaf), fraction: 0.644)
            for i in 1...50 {
                let t = CGFloat(i) / 50
                let cursor = CGPoint(x: start.x + t * (end.x - start.x), y: start.y + t * (end.y - start.y))
                wheel.trackOnScreen(cursor, time: 0.26 + t * 0.8)
                guard wheel.aim.branch == 1 else {
                    XCTFail("Lost submenu going to child \(leaf) at sample \(i)")
                    break
                }
            }
            XCTAssertEqual(wheel.selection?.id, wheel.items[1].children?[leaf].id)
        }
    }
}

extension SubmenuAimTests {
    func testAllFanSizesAndRotationsInLiveAndShiftedPreview() {
        for roots in 3...8 {
            for parent in 0..<roots {
                for count in 3...8 {
                    let fan = SubmenuFan(parent: parent, roots: roots, count: count)
                    for preview in [false, true] {
                        let open = opened(parent: parent, roots: roots, count: count, preview: preview, shifted: preview)
                        let start = point(open, angle: fan.angle(0), fraction: 0.33)
                        for leaf in 0..<count {
                            var wheel = open
                            let end = point(wheel, angle: fan.angle(leaf), fraction: 0.644)
                            for i in 1...30 {
                                let t = CGFloat(i) / 30
                                let cursor = CGPoint(x: start.x + t * (end.x - start.x), y: start.y + t * (end.y - start.y))
                                wheel.trackOnScreen(cursor, time: 0.26 + t * 1.2, releasing: i == 30)
                            }
                            XCTAssertEqual(wheel.selection?.id, wheel.items[parent].children?[leaf].id,
                                           "root \(parent)/\(roots), leaf \(leaf)/\(count), preview \(preview)")
                        }
                    }
                }
            }
        }
    }

    func testTransitCancelsReleaseUntilSwitchIsVisible() {
        var wheel = opened()
        let other = point(wheel, angle: RingGeometry.angle(2, count: 5), fraction: 0.4)
        wheel.trackOnScreen(other, time: 0.3)
        XCTAssertTrue(wheel.aim.crossing)
        XCTAssertNil(wheel.selection)
        XCTAssertEqual(wheel.nextWakeDelay(at: 0.3) ?? 0, 0.18, accuracy: 0.001)
        var release = wheel
        release.trackOnScreen(other, time: 0.49, releasing: true)
        XCTAssertNil(release.selection)
        wheel.trackOnScreen(other, time: 0.49)
        XCTAssertNil(wheel.aim.branch)
        XCTAssertEqual(wheel.selection?.id, wheel.items[2].id)
        XCTAssertNil(wheel.nextWakeDelay(at: 0.49))
    }

    func testMovementRestartsSwitchDelayAndReturningToHubCancels() {
        var wheel = opened()
        let other = RingGeometry.angle(2, count: 5)
        wheel.trackOnScreen(point(wheel, angle: other, fraction: 0.35), time: 0.3)
        wheel.trackOnScreen(point(wheel, angle: other, fraction: 0.40), time: 0.45)
        wheel.trackOnScreen(point(wheel, angle: other, fraction: 0.40), time: 0.49)
        XCTAssertTrue(wheel.aim.crossing)
        XCTAssertNil(wheel.selection)
        wheel.trackOnScreen(origin, time: 0.51)
        XCTAssertNil(wheel.aim.root)
        XCTAssertNil(wheel.nextWakeDelay(at: 0.51))
        wheel.trackOnScreen(point(wheel, angle: other, fraction: 0.35), time: 0.53)
        XCTAssertEqual(wheel.selection?.id, wheel.items[2].id)
    }

    func testReenteringParentRestoresDefaultAndOutsideFanDoesNotTrapPointer() {
        var wheel = opened()
        let fan = SubmenuFan(parent: 1, roots: 5, count: 7)
        wheel.trackOnScreen(point(wheel, angle: fan.angle(3), fraction: 0.64), time: 0.31)
        XCTAssertEqual(wheel.aim.leaf, 3)
        wheel.trackOnScreen(point(wheel, angle: fan.angle(3), fraction: 0.4), time: 0.34)
        XCTAssertNil(wheel.selection)
        wheel.trackOnScreen(point(wheel, angle: fan.angle(0), fraction: 0.33), time: 0.35)
        XCTAssertEqual(wheel.selection?.id, wheel.items[1].primaryID)
        wheel.trackOnScreen(point(wheel, angle: RingGeometry.angle(3, count: 5), fraction: 0.33), time: 0.4)
        XCTAssertEqual(wheel.selection?.id, wheel.items[3].id)
    }
}
