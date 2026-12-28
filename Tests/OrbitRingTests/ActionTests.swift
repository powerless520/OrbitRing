import AppKit
import XCTest
@testable import OrbitRing

final class ActionTests: XCTestCase {
    func testDefaultsAreStableAndRoundTrip() throws {
        let actions = RingAction.defaults
        XCTAssertEqual(actions.map(\.kind), [.terminal, .captureClipboard, .browser, .folder, .folder])
        XCTAssertEqual(Set(actions.map(\.id)).count, actions.count)
        XCTAssertEqual(actions, RingAction.defaults)
        XCTAssertTrue(actions.allSatisfy { $0.validationMessage == nil })
        let encoded = try JSONEncoder().encode(actions)
        XCTAssertEqual(try JSONDecoder().decode([RingAction].self, from: encoded), actions)
    }

    func testFiveSectorTemplateAndPresetsHaveOneClipboardCamera() throws {
        let defaults = RingAction.defaults
        XCTAssertEqual(defaults[1].displaySymbol, "camera.viewfinder")
        XCTAssertEqual(defaults[1].displayName, "选区截图")
        XCTAssertEqual(defaults[2].id, RingAction.originalBrowserSlot)
        XCTAssertEqual(defaults.suffix(2).map(\.target), ["~", "~/Downloads"])
        for preset in [Preset.original, .developer, .productivity] {
            let actions = preset.items(copying: .original())
            XCTAssertEqual(actions.count, preset == .original ? 6 : 5)
            XCTAssertEqual(actions.filter { $0.kind == .captureClipboard }.count, 1)
            XCTAssertFalse(actions.contains { $0.kind == .screenshot })
        }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Five.orbitring.json")
        let imported = try ProfileArchive.read(from: sample, existing: [])
        XCTAssertEqual(imported.actions.map(\.kind), defaults.map(\.kind))
        XCTAssertEqual(imported.actions.map(\.target), defaults.map(\.target))
        XCTAssertEqual(imported.actions[1].displayName, "选区截图")
        XCTAssertEqual(imported.actions[1].displaySymbol, "camera.viewfinder")
        XCTAssertTrue(imported.pending.isEmpty)
    }

    func testSixSectorSettingsStillSaveToDesktopWhereRequested() throws {
        let suite = "OrbitRing.Capture.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        var old = Configuration()
        old.actions = [RingAction(kind: .screenshot, name: "存档"), RingAction(kind: .folder, target: "~/Downloads"),
                       RingAction(kind: .terminal), RingAction(kind: .browser, browserID: InstalledBrowser.safariID),
                       RingAction(kind: .folder, target: "~"), RingAction(kind: .captureClipboard)]
        old.save(to: storage)
        XCTAssertEqual(Configuration.load(from: storage), old)
        let copy = try ProfileArchive.decode(ProfileArchive.encode(old.profiles[0]), existing: [])
        XCTAssertEqual(copy.actions.map(\.kind), old.actions.map(\.kind))
        XCTAssertEqual(copy.actions.first?.name, "存档")
        XCTAssertNotEqual(ActionKind.screenshot.title, ActionKind.captureClipboard.title)
    }

    func testBuiltInSymbolsExist() {
        let symbols = ActionKind.allCases.map(\.symbol) + RingAction.defaults.map(\.symbol).filter { !$0.isEmpty }
        for symbol in symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    func testLabelsAndTargets() {
        XCTAssertEqual(RingAction(kind: .folder, target: "~/Demo").displayName, "Demo")
        XCTAssertEqual(RingAction(kind: .application, target: "/Applications/Demo App.app").displayName, "Demo App")
        XCTAssertEqual(RingAction(kind: .website, name: " Wiki ", target: "https://example.org").displayName, "Wiki")
        XCTAssertNil(RingAction(kind: .terminal).validationMessage)
        XCTAssertNil(RingAction(kind: .terminal, target: "~/项目/Hello World").validationMessage)
        XCTAssertNil(RingAction(kind: .shortcut, target: "专注模式").validationMessage)
        XCTAssertNotNil(RingAction(kind: .shortcut, target: "--help").validationMessage)
        XCTAssertNotNil(RingAction(kind: .shortcut, target: "   ").validationMessage)
        XCTAssertNotNil(RingAction(kind: .terminal, target: "echo foo").validationMessage)
        XCTAssertNotNil(RingAction(kind: .application, target: "/usr/bin/true").validationMessage)
        XCTAssertNotNil(RingAction(kind: .folder, target: "relative").validationMessage)
    }

    func testOnlyWebURLsAllowed() {
        for value in ["http://localhost:3000/test", "https://www.example.com/目录?x=1&y=2"] {
            XCTAssertNil(RingAction(kind: .website, target: value).validationMessage, value)
        }
        for value in ["", "https://", "file:///tmp", "javascript:alert(1)", "example.com", "https://%2f",
                      "https://name:secret@example.com", "https://example.com:65536"] {
            XCTAssertNotNil(RingAction(kind: .website, target: value).validationMessage, value)
        }
    }
}
