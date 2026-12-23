import XCTest
@testable import OrbitRing

final class WheelPrecisionTests: XCTestCase {
    private let origin = CGPoint(x: 600, y: 450)
    private func point(_ radius: CGFloat) -> CGPoint { CGPoint(x: origin.x, y: origin.y + radius) }
    private func make(_ first: RingAction, preview: Bool = false) -> WheelGesture {
        var items = RingAction.defaults
        items[0] = first
        return WheelGesture(items: items, size: 330, origin: origin,
                            frame: CGRect(x: 0, y: 0, width: 1200, height: 900), preview: preview)
    }

    func testTimeOutsideCannotOpenSubmenuOnReentry() {
        var wheel = make(RingAction(kind: .group))
        wheel.track(point(100), time: 0)
        wheel.track(point(197), time: 0.18)
        XCTAssertFalse(wheel.awaitingBranch)
        wheel.track(point(104), time: 1)
        XCTAssertNil(wheel.aim.branch)
        wheel.track(point(120), time: 1.24)
        XCTAssertNil(wheel.aim.branch)
        wheel.track(point(120), time: 1.25)
        XCTAssertEqual(wheel.aim.branch, 0)
        var simple = make(RingAction(kind: .terminal))
        simple.track(point(240), time: 0)
        XCTAssertEqual(simple.selection?.kind, .terminal)
    }

    func testPendingSectorsNeverCommitEvenOnFastRelease() {
        let pending = RingAction(kind: .unassigned, name: "原电脑的编辑器")
        var wheel = make(pending)
        XCTAssertNil(wheel.directSelection(at: point(130)))
        wheel.track(point(114), time: 0)
        XCTAssertEqual(wheel.aim.root, 0)
        XCTAssertNil(wheel.selection)
        var group = RingAction(kind: .group)
        group.children = [pending, RingAction(kind: .terminal), RingAction(kind: .browser)]
        var nested = make(group, preview: true)
        nested.track(point(110), time: 0)
        nested.track(point(112), time: 0.26)
        nested.track(point(215), time: 0.3)
        XCTAssertEqual(nested.aim.leaf, 0)
        XCTAssertNil(nested.selection)
    }

    func testReturningToHubCannotRearmFromThreePointsOfDrift() {
        var wheel = make(RingAction(kind: .terminal))
        wheel.track(point(110), time: 0)
        wheel.track(point(54), time: 0.1)
        XCTAssertNil(wheel.selection)
        for radius: CGFloat in [57, 58, 59, 55, 58] {
            wheel.track(point(radius), time: 0.2)
            XCTAssertNil(wheel.selection)
        }
        wheel.track(point(62), time: 0.3)
        XCTAssertEqual(wheel.selection?.kind, .terminal)
        wheel.track(point(57), time: 0.4)
        XCTAssertNotNil(wheel.selection)
    }
}

extension WheelPrecisionTests {
    func testCueCacheStartsEmptyAndRetainsOnlyRequestedTheme() {
        var cache = CueCache()
        XCTAssertTrue(cache.buffers.isEmpty)
        let a = cache.data(for: .tick, theme: .glass)
        XCTAssertEqual(a, Cue.tick.wave(.glass))
        XCTAssertEqual(cache.data(for: .tick, theme: .glass), a)
        XCTAssertEqual(cache.buffers.count, 1)
        _ = cache.data(for: .cancel, theme: .glass)
        XCTAssertEqual(cache.buffers.count, 2)
        let b = cache.data(for: .tick, theme: .tactile)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(cache.buffers, [.tick: b])
    }

    func testRotatedChildBearingForDifferentCounts() {
        for count in 3...8 {
            for root in 0..<count {
                let parent = RingGeometry.angle(root, count: count)
                XCTAssertEqual(RingGeometry.bearing(root, count: count, leaf: nil, children: 0), parent)
                for leaf in 0..<5 {
                    let actual = RingGeometry.bearing(root, count: count, leaf: leaf, children: 5)
                    XCTAssertEqual(actual, parent + Double(leaf) * 2 * .pi / 5, accuracy: 1e-10)
                }
            }
        }
    }

    func testHoverFeedbackOnlyWhenEnteringANewTarget() {
        var items = RingAction.defaults
        items[1] = RingAction(kind: .group)
        items[1].children = [RingAction(kind: .browser), RingAction(kind: .unassigned), RingAction(kind: .terminal)]
        let none = WheelGesture.Aim()
        let parent = WheelGesture.Aim(root: 1)
        let opened = WheelGesture.Aim(root: 1, branch: 1)
        let child = WheelGesture.Aim(root: 1, branch: 1, leaf: 0)
        let pending = WheelGesture.Aim(root: 1, branch: 1, leaf: 1)
        XCTAssertEqual(parent.feedbackIndex(after: none, in: items), 1)
        XCTAssertNil(opened.feedbackIndex(after: parent, in: items))
        XCTAssertEqual(child.feedbackIndex(after: opened, in: items), 0)
        XCTAssertNil(child.feedbackIndex(after: child, in: items))
        XCTAssertNil(pending.feedbackIndex(after: child, in: items))
        XCTAssertNil(opened.feedbackIndex(after: child, in: items))
        XCTAssertNil(none.feedbackIndex(after: parent, in: items))
    }
}
