import Foundation
import XCTest
@testable import OrbitRing

final class TerminalTests: XCTestCase {
    private let suite = "OrbitRing.TerminalTests." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private let custom = "example.OrbitRing.MissingTerminal"

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testLegacyDefaultOverrideAndUnavailableApp() throws {
        let old = try JSONEncoder().encode(RingAction(kind: .terminal))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("terminalID"))
        var action = try JSONDecoder().decode(RingAction.self, from: old)
        XCTAssertEqual(try TerminalApp.resolve(action, defaults: defaults).id, TerminalApp.systemID)
        defaults.set(custom, forKey: TerminalApp.defaultKey)
        XCTAssertThrowsError(try TerminalApp.resolve(action, defaults: defaults))
        action.terminalID = TerminalApp.systemID
        XCTAssertEqual(try TerminalApp.resolve(action, defaults: defaults).id, TerminalApp.systemID)
        defaults.removeObject(forKey: TerminalApp.defaultKey)
        action.terminalID = custom
        XCTAssertThrowsError(try TerminalApp.resolve(action, defaults: defaults))
        XCTAssertNotNil(RingAction(kind: .terminal, terminalID: "/tmp/Fake.app").validationMessage)
        XCTAssertNotNil(RingAction(kind: .folder, target: "~", terminalID: custom).validationMessage)
    }

    func testLocalOverrideSurvivesSaveAndCopyButNeverTransfers() throws {
        var config = Configuration()
        let item = RingAction(kind: .terminal, target: "~/Downloads", terminalID: custom)
        config.actions[0] = item
        config.actions[1] = RingAction(kind: .group)
        config.actions[1].children?[0] = item.duplicate()
        let store = ConfigurationStore(defaults: defaults)
        XCTAssertTrue(store.save(config))
        let saved = store.read().configuration.profiles[0]
        XCTAssertEqual(saved.actions[0].terminalID, custom)
        XCTAssertEqual(saved.actions[1].children?[0].terminalID, custom)
        for shared in [false, true] {
            let data = try ProfileArchive.encode(saved, crossPlatform: shared)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(custom))
            let copy = try ProfileArchive.decode(data, existing: [])
            XCTAssertEqual(copy.actions[0].target, item.target)
            XCTAssertNil(copy.actions[0].terminalID)
            XCTAssertNil(copy.actions[1].children?[0].terminalID)
        }
        let supplied = ProfileArchive(format: "OrbitRing", version: 7, profile: saved, platform: "macOS", portable: false)
        let imported = try ProfileArchive.decode(JSONEncoder().encode(supplied), existing: [])
        XCTAssertNil(imported.actions[0].terminalID)
        XCTAssertNil(imported.actions[1].children?[0].terminalID)
    }

    func testDirectoryAndHomePreference() async throws {
        let fm = FileManager.default
        let item = RingAction(kind: .terminal)
        let empty = try await item.workingDirectory(defaults: defaults)
        XCTAssertNil(empty)
        defaults.set(true, forKey: TerminalApp.openHomeKey)
        let home = try await item.workingDirectory(defaults: defaults)
        XCTAssertEqual(home?.path, fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path)
        let dir = fm.temporaryDirectory.appendingPathComponent("项目 A & B \(UUID())")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let selected = try await RingAction(kind: .terminal, target: dir.path).workingDirectory(defaults: defaults)
        XCTAssertEqual(selected?.path, dir.resolvingSymlinksInPath().path)
        let file = dir.appendingPathComponent("test.command")
        try Data().write(to: file)
        let link = dir.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        for path in [file.path, link.path, "/System/Applications/Utilities/Terminal.app", dir.path + "/missing"] {
            do {
                _ = try await RingAction(kind: .terminal, target: path).workingDirectory(defaults: defaults)
                XCTFail("Accepted a non-directory target")
            } catch {}
        }
    }

    @MainActor
    func testFinderDirectoryByDefaultAndExplicitPathWins() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("测试 A & B #\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = RingAction(kind: .terminal, target: " ")
        var reads = 0
        func finder() -> URL {
            reads += 1
            return dir
        }
        let current = try await item.workingDirectory(defaults: defaults, fromFinder: true, finderFolder: finder)
        XCTAssertEqual(current?.path, dir.resolvingSymlinksInPath().path)
        let outside = try await item.workingDirectory(defaults: defaults, finderFolder: finder)
        XCTAssertNil(outside)
        let path = RingAction(kind: .terminal, target: "~")
        let explicit = try await path.workingDirectory(defaults: defaults, fromFinder: true, finderFolder: finder)
        XCTAssertEqual(explicit?.path, FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path)
        defaults.set(true, forKey: TerminalApp.openHomeKey)
        let preferred = try await item.workingDirectory(defaults: defaults, fromFinder: true, finderFolder: finder)
        XCTAssertEqual(preferred?.path, current?.path)
        defaults.set(false, forKey: TerminalApp.followFinderKey)
        let home = try await item.workingDirectory(defaults: defaults, fromFinder: true, finderFolder: finder)
        XCTAssertEqual(home?.path, explicit?.path)
        XCTAssertEqual(reads, 2)
    }

    @MainActor
    func testFinderFailureDoesNotSilentlyOpenHomeOrPassAFile() async throws {
        defaults.set(true, forKey: TerminalApp.openHomeKey)
        let item = RingAction(kind: .terminal)
        do {
            _ = try await item.workingDirectory(defaults: defaults, fromFinder: true) {
                throw CocoaError(.fileReadNoPermission)
            }
            XCTFail("Expected Finder permission error")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadNoPermission) }
        do {
            _ = try await item.workingDirectory(defaults: defaults, fromFinder: true) {
                URL(fileURLWithPath: #filePath)
            }
            XCTFail("Expected a regular file to be rejected")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadUnknown) }
    }

    @MainActor
    func testWorkflowInheritsTerminalAndPreservesDirectory() async throws {
        defaults.set(custom, forKey: TerminalApp.defaultKey)
        var opened = false
        try await PluginLibrary.execute([.open(.terminal, "~/Documents")]) { action in
            opened = true
            XCTAssertEqual(action.kind, .terminal)
            XCTAssertEqual(action.target, "~/Documents")
            XCTAssertNil(action.terminalID)
            XCTAssertThrowsError(try TerminalApp.resolve(action, defaults: defaults))
        }
        XCTAssertTrue(opened)
    }
}
