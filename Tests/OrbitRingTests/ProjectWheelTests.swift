import AppKit
import XCTest
@testable import OrbitRing

final class ProjectWheelTests: XCTestCase {
    private func workspace(_ name: String) -> InstalledPlugin {
        var item = WorkflowDraft.workspace(directory: URL(fileURLWithPath: "/tmp/" + name), app: "/Applications/Code.app").entry
        item.enabled = true
        return item
    }

    @MainActor
    func testDirectionsAndFastRelease() throws {
        let source = workspace("demo-b")
        let project = try XCTUnwrap(ProjectWheel.choices([source]).first)
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/ProjectWheel.json")
        let rows = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        let origin = CGPoint(x: 500, y: 500)
        for address in ["https://example.org/b", ""] {
            let items = project.items(document: address, terminal: "com.mitchellh.ghostty")
            XCTAssertEqual(items.count, rows.count)
            XCTAssertEqual(items[0].terminalID, "com.mitchellh.ghostty")
            XCTAssertEqual(items[0].target, source.project)
            XCTAssertEqual(items[1].target, address)
            XCTAssertEqual(items[2].target, project.link.reference)
            XCTAssertEqual(items[3].target, source.project)
            XCTAssertEqual(items[4].target, project.link.editor)
            for (i, row) in rows.enumerated() {
                let empty = i == 1 && address.isEmpty
                XCTAssertEqual(items[i].kind.rawValue, empty ? "unassigned" : row[0])
                XCTAssertEqual(items[i].displayName, empty ? "待配置" : row[1])
                if !empty { XCTAssertNil(items[i].validationMessage) }
                let angle = Double.pi * 2 * Double(i) / Double(rows.count) - .pi / 2
                let point = CGPoint(x: origin.x + cos(angle) * 110, y: origin.y - sin(angle) * 110)
                var wheel = WheelGesture(items: items, size: 330, origin: origin,
                    frame: CGRect(x: 0, y: 0, width: 1000, height: 1000), preview: false)
                XCTAssertEqual(wheel.directSelection(at: point), empty ? nil : items[i])
                wheel.trackOnScreen(point, time: 0)
                XCTAssertEqual(wheel.selection, empty ? nil : items[i])
            }
        }
    }

    @MainActor
    func testLocalSelectionAndRules() throws {
        let suite = "test.projectwheel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let selection = ProjectWheelSelection(defaults: defaults)
        var config = Configuration()
        var plugins = [workspace("demo-a"), workspace("demo-b")]
        let options = ProjectWheel.choices(plugins)
        XCTAssertEqual(options.count, 2)
        XCTAssertNil(selection.active(in: config, bundle: "editor"))
        selection.select(options[0])
        try selection.save("https://example.org/a", for: options[0])
        let front = NSRunningApplication.current
        selection.arm(front, config: config)
        let shot = try XCTUnwrap(selection.press)
        XCTAssertTrue(selection.valid(shot, config: config, plugins: plugins, front: front))
        XCTAssertFalse(selection.valid(shot, config: config, plugins: plugins, front: nil))
        let revision = selection.generation
        selection.select(options[1])
        XCTAssertNotEqual(revision, selection.generation)
        XCTAssertFalse(selection.valid(shot, config: config, plugins: plugins, front: front))
        selection.select(options[0])
        XCTAssertFalse(selection.valid(shot, config: config, plugins: plugins, front: front))
        selection.select(options[1])
        XCTAssertEqual(selection.active(in: config, bundle: "editor"), options[1])
        XCTAssertEqual(selection.document(options[1]), "")
        try selection.save("https://example.org/b", for: options[1])
        try selection.save(" ", for: options[1])
        for bad in ["file:///tmp", "https://me:pw@example.org", "https://example.org/a b"] {
            XCTAssertThrowsError(try selection.save(bad, for: options[1]))
        }
        let restored = ProjectWheelSelection(defaults: defaults)
        XCTAssertNil(restored.selected)
        XCTAssertEqual(restored.document(options[0]), "https://example.org/a")
        XCTAssertEqual(restored.document(options[1]), "")
        config.rules = [AppRule(id: "editor", name: "Code", profileID: config.defaultID)]
        XCTAssertNil(selection.active(in: config, bundle: "editor"))
        config.rules[0].profileID = nil
        XCTAssertNil(selection.active(in: config, bundle: "editor"))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(config), as: UTF8.self).contains("example.org"))
        plugins[0].enabled = false
        plugins[1].project = "/tmp/elsewhere"
        XCTAssertFalse(options[1].isCurrent(plugins))
        XCTAssertEqual(ProjectWheel.choices(plugins).count, 1)
    }
}
