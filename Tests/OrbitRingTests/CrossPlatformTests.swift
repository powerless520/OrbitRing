import XCTest
@testable import OrbitRing

final class CrossPlatformTests: XCTestCase {
    private var samples: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared")
    }

    func testWindowsRunnerExportAndSwiftRoundTrip() throws {
        let windows = try ProfileArchive.read(from: samples.appendingPathComponent("FromWindows.orbitring.json"), existing: [])
        let original = try ProfileArchive.read(from: samples.appendingPathComponent("Example.orbitring.json"), existing: [])
        XCTAssertEqual(windows.name, original.name)
        XCTAssertEqual(windows.actions.map(\.kind), original.actions.map(\.kind))
        XCTAssertEqual(windows.actions.map(\.target), original.actions.map(\.target))
        let children = try XCTUnwrap(windows.actions[4].children)
        XCTAssertEqual(children.map(\.kind), [.website, .folder, .unassigned, .window])
        XCTAssertEqual(children[0].target, "https://github.com/powerless520/OrbitRing")
        XCTAssertEqual(children[1].target, "~/Documents")
        XCTAssertEqual(children[3].placement, .left)
        let data = try ProfileArchive.encode(windows, crossPlatform: true)
        let archive = try JSONDecoder().decode(ProfileArchive.self, from: data)
        XCTAssertEqual(archive.version, 7)
        XCTAssertEqual(archive.platform, "macOS")
        XCTAssertEqual(archive.portable, true)
        let copy = try ProfileArchive.decode(data, existing: [windows])
        XCTAssertNotEqual(copy.id, windows.id)
        XCTAssertNotEqual(copy.name, windows.name)
        XCTAssertEqual(copy.actions[4].children?.map(\.kind), children.map(\.kind))
        if let path = ProcessInfo.processInfo.environment["ORBIT_INTERCHANGE_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    func testPrivateActionsAndCustomPathsAreUnboundOnlyInPortableCopy() throws {
        var profile = WheelProfile.original()
        profile.actions = [
            RingAction(kind: .application, target: "/Applications/Example.app"),
            RingAction(kind: .keyPress, chord: KeyChord.examples[0].chord),
            RingAction(kind: .browser, browserID: "com.apple.Safari"),
            RingAction(kind: .shortcut, target: "internal-workflow"),
            RingAction(kind: .terminal, target: "/Users/demo/private"),
            RingAction(kind: .folder, target: "/Users/demo/Documents"),
            RingAction(kind: .group)
        ]
        profile.actions[6].children?[0] = RingAction(kind: .clipboardHistory)
        let full = try ProfileArchive.encode(profile, home: "/Users/demo")
        let nativeCopy = try ProfileArchive.decode(full, existing: [])
        XCTAssertEqual(nativeCopy.actions.map(\.kind), profile.actions.map(\.kind))
        XCTAssertEqual(nativeCopy.actions[0].target, "/Applications/Example.app")
        let portable = try ProfileArchive.encode(profile, home: "/Users/demo", crossPlatform: true)
        let data = String(decoding: portable, as: UTF8.self)
        for value in ["private", "internal-workflow", "Example.app", "com.apple.Safari", "chord", "clipboardHistory"] {
            XCTAssertFalse(data.contains(value), value)
        }
        let copy = try ProfileArchive.decode(portable, existing: [])
        XCTAssertEqual(copy.actions.prefix(5).map(\.kind), Array(repeating: .unassigned, count: 5))
        XCTAssertEqual(copy.actions[5].target, "~/Documents")
        XCTAssertEqual(copy.actions[6].children?[0].kind, .unassigned)
        XCTAssertTrue(copy.isValid)
    }

    func testForeignTargetsCannotLaunchAsLocalPrograms() throws {
        var profile = WheelProfile.original()
        profile.actions[0] = RingAction(kind: .application, target: "C:\\Test\\App.exe")
        profile.actions[1] = RingAction(kind: .folder, target: "C:\\Users\\Someone\\Work")
        profile.actions[2] = RingAction(kind: .website, target: "https://example.org")
        let input = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
        let result = try ProfileArchive.decode(JSONEncoder().encode(input), existing: [])
        XCTAssertEqual(result.actions[0].kind, .unassigned)
        XCTAssertEqual(result.actions[1].kind, .unassigned)
        XCTAssertTrue(result.actions[0].target.isEmpty)
        XCTAssertTrue(result.actions[1].target.isEmpty)
        XCTAssertEqual(result.actions[2].kind, .website)
        var forged = input
        forged.platform = "unknown"
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(forged), existing: []))
        profile.actions[2].target = "file:///Applications/Safari.app"
        forged = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(forged), existing: []))
    }

    func testV19ConfigurationCanBeRetainedForDowngrade() throws {
        let suite = "CrossPlatform.\(UUID())"
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        var old = Configuration()
        old.actions = WindowPlacement.preset()
        old.look.theme = .glass
        let bytes = try JSONEncoder().encode(old)
        storage.set(bytes, forKey: "orbit.configuration.v8")
        var current = Configuration.load(from: storage)
        XCTAssertEqual(old, current)
        current.actions[1] = RingAction(kind: .unassigned)
        current.save(to: storage)
        XCTAssertEqual(Configuration.load(from: storage), current)
        XCTAssertEqual(bytes, storage.data(forKey: "orbit.configuration.v8"))
    }

    func testReleaseURLsAreStrictAndComparedNumerically() throws {
        let latest = try XCTUnwrap(ReleaseVersion.from(tag: URL(string: ReleaseVersion.releases + "tag/v2.1.10")!))
        XCTAssertGreaterThan(latest, try XCTUnwrap(ReleaseVersion("2.1.9")))
        XCTAssertGreaterThan(try XCTUnwrap(ReleaseVersion("2.0.0")), try XCTUnwrap(ReleaseVersion("1.99.99")))
        XCTAssertEqual(latest.description, "2.1.10")
        for item in ["2.0", "2.1.0-rc1", "1.02.3", "1.2.3.4", "3.0.-1", "1.0.0?next=x", "1.2.3/"] {
            XCTAssertNil(ReleaseVersion.from(tag: URL(string: ReleaseVersion.releases + "tag/v" + item)!))
        }
        XCTAssertNil(ReleaseVersion.from(tag: URL(string: "https://github.com/another/OrbitRing/releases/tag/v9.0.0")!))
        XCTAssertNil(ReleaseVersion.from(tag: URL(string: "https://github.com.example.org/powerless520/OrbitRing/releases/tag/v9.0.0")!))
    }
}
