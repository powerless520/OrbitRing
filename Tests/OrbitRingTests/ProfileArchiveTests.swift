import Foundation
import XCTest
@testable import OrbitRing

final class ProfileArchiveTests: XCTestCase {
    func testPortableWheelPreview() throws {
        let profile = WheelProfile.original()
        let link = try PortableImport.link(for: profile)
        guard case .wheel(let copy) = try PortableImport.preview(link, config: Configuration()) else {
            return XCTFail("Expected wheel preview")
        }
        XCTAssertNotEqual(copy.id, profile.id)
        XCTAssertEqual(copy.name, profile.name + " (2)")
        XCTAssertThrowsError(try PortableImport.preview(link + "&data=abc", config: Configuration()))
        XCTAssertThrowsError(try PortableImport.preview(link.replacingOccurrences(of: "import", with: "run"), config: Configuration()))
        let native = try ProfileArchive.encode(profile)
        XCTAssertThrowsError(try PortableImport.preview(String(decoding: native, as: UTF8.self), config: Configuration()))
        var local = profile
        local.actions[0] = RingAction(kind: .application, target: "/Applications/Local.app")
        let unsafe = ProfileArchive(format: "OrbitRing", version: 7, profile: local, platform: "macOS", portable: true)
        let source = String(decoding: try JSONEncoder().encode(unsafe), as: UTF8.self)
        XCTAssertThrowsError(try PortableImport.preview(source, config: Configuration()))
    }

    func testPortableLayoutRoundTripPreservesNestedActions() throws {
        var profile = WheelProfile(name: "开发工具", actions: Preset.developer.items(copying: .original()))
        profile.actions[1].children?[0].target = "/Users/demo/Projects"
        profile.actions[2].target = "/Users/demo"
        profile.actions[4].target = "/Users/demo-other/Music"
        let data = try ProfileArchive.encode(profile, home: "/Users/demo")
        let restored = try ProfileArchive.decode(data, existing: [profile])
        XCTAssertNotEqual(restored.id, profile.id)
        XCTAssertNotEqual(restored.actions[1].children?[0].id, profile.actions[1].children?[0].id)
        XCTAssertEqual(restored.name, "开发工具 (2)")
        XCTAssertEqual(restored.actions[1].children?[0].target, "~/Projects")
        XCTAssertEqual(restored.actions[2].target, "~")
        XCTAssertEqual(restored.actions[4].target, "/Users/demo-other/Music")
        XCTAssertEqual(restored.actions[1].children?.map(\.kind), profile.actions[1].children?.map(\.kind))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("defaultID"))
    }

    func testInvalidVersionsMalformedAndOversizedFiles() throws {
        let unknown = ProfileArchive(format: "OrbitRing", version: 7, profile: .original())
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(unknown), existing: []))
        XCTAssertThrowsError(try ProfileArchive.decode(Data("{".utf8), existing: []))
        XCTAssertThrowsError(try ProfileArchive.decode(Data(count: ProfileArchive.limit + 1), existing: []))
        var invalid = WheelProfile.original()
        invalid.actions[0] = RingAction(kind: .group)
        invalid.actions[0].children?[0] = RingAction(kind: .group)
        let nested = ProfileArchive(format: "OrbitRing", version: 1, profile: invalid)
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(nested), existing: []))
        invalid.actions[0] = RingAction(kind: .website, target: "file:///tmp/demo")
        XCTAssertThrowsError(try ProfileArchive.encode(invalid))
    }

    func testConflictingNamesAndFileRead() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let original = WheelProfile.original()
        try ProfileArchive.encode(original).write(to: file)
        let a = try ProfileArchive.read(from: file, existing: [original])
        let b = try ProfileArchive.read(from: file, existing: [original, a])
        XCTAssertEqual(b.name, "通用轮盘 (3)")
        XCTAssertTrue(b.isValid)
    }

    func testFlickRequiresEnoughRoomForTheWholeLayout() {
        let flick = Flick(start: CGPoint(x: 210, y: 420), time: 1)
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let end = CGPoint(x: 320, y: 455)
        XCTAssertTrue(flick.qualifies(at: end, time: 1.12, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: end, time: 1.12, size: 330, screen: screen, span: 521))
    }
}
