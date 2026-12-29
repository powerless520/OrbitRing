import XCTest
@testable import OrbitRing

final class GeometryTests: XCTestCase {
    func testCardinalsAndDeadZone() {
        for (dx, dy, expected) in [(0, -120, 0), (100, -60, 1), (100, 60, 2),
                                   (0, 120, 3), (-100, 60, 4), (-100, -60, 5)] {
            XCTAssertEqual(RingGeometry.selection(dx: CGFloat(dx), dy: CGFloat(dy), size: 340, count: 6), expected)
        }
        XCTAssertNil(RingGeometry.selection(dx: -25, dy: 39, size: 330, count: 6))
        XCTAssertNil(RingGeometry.selection(dx: 0, dy: 0, size: 330, count: 6))
    }

    func testEverySupportedLayoutAndFlickBeyondRing() {
        for count in Configuration.capacity {
            for i in 0..<count {
                for sectorOffset in [-0.49, 0, 0.49] {
                    let angle = RingGeometry.angle(i, count: count) + sectorOffset * 2 * .pi / Double(count)
                    for radius in [90.0, 170.0, 1400.0] {
                        XCTAssertEqual(RingGeometry.selection(dx: radius*cos(angle), dy: radius*sin(angle),
                                                              size: 330, count: count), i)
                    }
                }
            }
        }
    }

    func testScreenEdgeSafetyWithNegativeDisplayCoordinates() {
        let display = CGRect(x: -1920, y: -250, width: 1920, height: 1080)
        for point in [CGPoint(x: -1920, y: 829), CGPoint(x: -1, y: -250), CGPoint(x: -860, y: 200)] {
            let center = RingGeometry.center(near: point, frame: display, diameter: 360)
            XCTAssertTrue(display.insetBy(dx: 180, dy: 180).contains(center))
            for cursor in [point, CGPoint(x: point.x + 3, y: point.y - 5), center] {
                XCTAssertNil(RingGeometry.target(at: cursor, origin: point, center: center, size: 360, count: 6))
            }
            XCTAssertEqual(RingGeometry.target(at: CGPoint(x: center.x, y: center.y + 120), origin: point,
                                               center: center, size: 360, count: 6), 0)
        }
    }

    func testCornerMotionOutsideShiftedWheelCannotExecute() {
        let center = CGPoint(x: 181, y: 181)
        XCTAssertNil(RingGeometry.target(at: CGPoint(x: 12, y: 0), origin: .zero,
                                         center: center, size: 330, count: 6))
        XCTAssertEqual(RingGeometry.target(at: CGPoint(x: 181, y: 305), origin: .zero,
                                           center: center, size: 330, count: 6), 0)
        XCTAssertEqual(RingGeometry.target(at: CGPoint(x: 181, y: 430), origin: center,
                                           center: center, size: 330, count: 6), 0)
    }
}

final class ConfigurationTests: XCTestCase {
    private func withDefaults(_ test: (UserDefaults) -> Void) {
        let suite = "OrbitRingTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        test(defaults)
    }

    func testCustomizationsSurviveReload() {
        withDefaults { storage in
            var custom = Configuration()
            let original = custom.actions
            let first = custom.actions[0]
            let last = custom.actions.count - 1
            XCTAssertEqual(custom.move(0, by: -1), last)
            XCTAssertEqual(custom.actions[last], first)
            XCTAssertEqual(custom.move(last, by: 1), 0)
            XCTAssertEqual(custom.actions, original)
            custom.actions[2] = RingAction(kind: .shortcut, name: "工作", symbol: "star", target: "启动工作环境")
            custom.delay = 0.44
            custom.trigger = .optionCommand
            custom.theme = .tactile
            custom.sound = false
            custom.tint = .green
            custom.enabled = false
            custom.save(to: storage)
            XCTAssertEqual(Configuration.load(from: storage), custom)
        }
    }

    func testInvalidConfigurationsFallBackSafely() {
        withDefaults { storage in
            var invalid = Configuration()
            invalid.actions = []
            invalid.save(to: storage)
            XCTAssertEqual(Configuration.load(from: storage), Configuration())
            invalid.actions = Array(repeating: RingAction.defaults[1], count: 4)
            invalid.save(to: storage)
            XCTAssertEqual(Configuration.load(from: storage), Configuration())
            invalid = Configuration()
            invalid.volume = 5
            invalid.delay = -1
            invalid.size = 1600
            invalid.save(to: storage)
            let normalized = Configuration.load(from: storage)
            XCTAssertEqual(normalized.volume, 1)
            XCTAssertEqual(normalized.delay, 0.1)
            XCTAssertEqual(normalized.size, 440)
        }
    }
}
