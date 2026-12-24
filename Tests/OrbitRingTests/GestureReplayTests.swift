import XCTest
@testable import OrbitRing

final class GestureReplayTests: XCTestCase {
    func testExpectedEngine() {
        if let expected = ProcessInfo.processInfo.environment["ORBITRING_EXPECT_ENGINE"] {
            XCTAssertEqual(GestureEngine.rust ? "rust" : "native", expected)
        }
    }

    func testCopiedGestureDoesNotShareHoverHistory() {
        let origin = CGPoint(x: 600, y: 500)
        let items = [RingAction(kind: .group), RingAction(kind: .terminal), RingAction(kind: .browser)]
        var original = WheelGesture(items: items, size: 330, origin: origin, frame: frame, preview: false)
        let parent = CGPoint(x: 600, y: 610)
        original.track(parent, time: 0)
        var copy = original
        copy.track(parent, time: 0.25)
        XCTAssertEqual(copy.aim.branch, 0)
        XCTAssertNil(original.aim.branch)
        XCTAssertTrue(original.awaitingBranch)
        XCTAssertNil(copy.directSelection(at: CGPoint(x: 600, y: 710)))
        XCTAssertEqual(copy.aim.branch, 0)
        original.track(origin, time: 0.26)
        XCTAssertNil(original.selection)
        XCTAssertFalse(original.awaitingBranch)
        XCTAssertEqual(copy.aim.branch, 0)
    }

    private struct Direction: Decodable {
        let count, expected: Int
        let dx, dy: CGFloat
        let previous: Int?
    }
    private struct Throw: Decodable {
        let ms: Int
        let dx, dy: CGFloat
        let startX: CGFloat?
        let hasGroup: Bool?
        let expected: Bool
        let macExpected: Bool?
    }
    private struct Step: Decodable {
        let ms, root: Int
        let dx, dy: CGFloat
        let branch, leaf: Int?
    }
    private struct Trace: Decodable {
        let name: String
        let group, pending: Int?
        let preview, continuous: Bool?
        let dwellMs: Double?
        let steps: [Step]
    }

    private let frame = CGRect(x: 0, y: 0, width: 1200, height: 1000)
    private let size: CGFloat = 330

    private func read<T: Decodable>(_ name: String, as type: T.Type) throws -> [T] {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Fixtures/\(name).json")
        let samples = try JSONDecoder().decode([T].self, from: Data(contentsOf: path))
        XCTAssertFalse(samples.isEmpty, name)
        return samples
    }

    func testGeometryAndFlicks() throws {
        for d in try read("geometry", as: Direction.self) {
            XCTAssertEqual(RingGeometry.selection(dx: d.dx, dy: d.dy, size: size, count: d.count,
                                                  previous: d.previous), d.expected, "\(d)")
        }
        for f in try read("flicks", as: Throw.self) {
            let start = CGPoint(x: f.startX ?? frame.midX, y: frame.midY)
            let point = CGPoint(x: start.x + f.dx, y: start.y - f.dy)
            let items = [RingAction(kind: f.hasGroup == true ? .group : .terminal)]
            let result = Flick(start: start, time: 0).qualifies(at: point, time: Double(f.ms) / 1000,
                size: size, screen: frame, span: WheelGesture.diameter(size, items: items))
            XCTAssertEqual(result, f.macExpected ?? f.expected, "\(f)")
        }
    }

    func testTraces() throws {
        let origin = CGPoint(x: frame.midX, y: frame.midY)
        for name in ["gestures", "navigation", "turns"] {
            for t in try read(name, as: Trace.self) {
                if t.continuous == true && !GestureEngine.rust { continue }
                let items = (0..<4).map { i in
                    RingAction(kind: i == t.group ? .group : i == t.pending ? .unassigned : .terminal)
                }
                var gesture = WheelGesture(items: items, size: size, origin: origin,
                                           frame: frame, preview: t.preview ?? false,
                                           settings: GestureSettings(continuous: t.continuous ?? false, dwellMs: t.dwellMs ?? 250))
                XCTAssertFalse(t.steps.isEmpty, t.name)
                for s in t.steps {
                    let point = CGPoint(x: origin.x + s.dx, y: origin.y - s.dy)
                    gesture.track(point, time: Double(s.ms) / 1000)
                    let context = "\(t.name) @ \(s.ms) ms"
                    XCTAssertEqual(gesture.aim.root ?? -1, s.root, context)
                    XCTAssertEqual(gesture.aim.branch, s.branch, context)
                    XCTAssertEqual(gesture.aim.leaf, s.leaf, context)
                    var expected: RingAction?
                    if let leaf = s.leaf, let parent = s.branch {
                        expected = items[parent].children?[leaf]
                    } else if s.root >= 0 && s.root != t.pending && s.root != t.group {
                        expected = items[s.root]
                    }
                    XCTAssertEqual(gesture.selection?.id, expected?.id, context)
                }
            }
        }
    }
}
