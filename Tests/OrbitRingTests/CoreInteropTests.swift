import XCTest
import COrbitCore
@testable import OrbitRing

final class CoreInteropTests: XCTestCase {
    func testRustABIMatchesNativeLayout() {
        XCTAssertEqual(orbit_abi_version(), 1)
        XCTAssertEqual(MemoryLayout<OrbitState>.size, 24)
        XCTAssertEqual(MemoryLayout<OrbitState>.offset(of: \.open_at_ms), 0)
        XCTAssertEqual(MemoryLayout<OrbitState>.offset(of: \.root), 8)
        XCTAssertEqual(MemoryLayout<OrbitState>.offset(of: \.rearm), 20)
        XCTAssertEqual(WheelGesture.dwell, 0.25)
    }

    func testNativeReplayMatchesPreviousRelease() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let rows = try String(contentsOf: root.appendingPathComponent("Benchmarks/trace.csv"), encoding: .utf8)
            .split(separator: "\n").dropFirst()
        XCTAssertEqual(rows.count, 64)
        var actions = RingAction.defaults
        actions[0] = RingAction(kind: .group)
        var wheel = WheelGesture(items: actions, size: 320, origin: CGPoint(x: 700, y: 500),
                                 frame: CGRect(x: 0, y: 0, width: 1400, height: 1000), preview: false)
        var digest: UInt32 = 0
        for row in rows {
            let fields = try row.split(separator: ",").map { try XCTUnwrap(Double($0)) }
            guard fields.count == 3 else { return XCTFail("Invalid row \(row)") }
            wheel.track(CGPoint(x: 700 + fields[1], y: 500 - fields[2]), time: fields[0] / 1000)
            let aim = wheel.aim
            let value = ((aim.root ?? -1) + 1) * 100 + ((aim.branch ?? -1) + 1) * 10 + ((aim.leaf ?? -1) + 1)
            digest = digest &* 31 &+ UInt32(value)
        }
        XCTAssertEqual(digest, 166605165)
    }
}
