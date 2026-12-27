import Foundation
import XCTest
@testable import OrbitRing

final class PluginTests: XCTestCase {
    private var shared: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared")
    }
    private func plugin(_ file: String) throws -> PluginManifest {
        try PluginManifest.read(from: shared.appendingPathComponent("Plugins/\(file).plugin.json"))
    }

    func testWindowsExportCanBeEditedAndSharedWithoutLocalBindings() throws {
        let original = try plugin("Desk")
        let generated = try PluginManifest.read(from: shared.appendingPathComponent("FromWindows.plugin.json"))
        XCTAssertEqual(original, generated)
        XCTAssertEqual(try PluginManifest.decode(original.encoded()), original)
        let input = ProcessInfo.processInfo.environment["ORBIT_PLUGIN_INPUT"]
        let url = input.map { URL(fileURLWithPath: $0) } ?? shared.appendingPathComponent("Plugins/Developer.plugin.json")
        let developer = try PluginManifest.read(from: url)
        XCTAssertEqual(developer, try plugin("Developer"))
        XCTAssertEqual(developer.slots, ["editor"])
        var installed = InstalledPlugin(manifest: developer)
        installed.enabled = true
        installed.bindings["editor"] = "/Applications/Local.app"
        let bytes = try installed.manifest.encoded()
        for field in ["Local.app", "enabled", "bindings", "profiles", "rules"] {
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(field))
        }
        if let file = ProcessInfo.processInfo.environment["ORBIT_PLUGIN_OUTPUT"] {
            try bytes.write(to: URL(fileURLWithPath: file))
        }
    }

    func testSharedPluginCases() throws {
        typealias Object = [String: Any]
        let data = try Data(contentsOf: shared.appendingPathComponent("Fixtures/plugins.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [Object])
        let template = try plugin("Desk").encoded()
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: template) as? Object)
        for row in cases {
            let name = try XCTUnwrap(row["name"] as? String)
            let steps = try XCTUnwrap(row["steps"] as? [Object])
            let valid = try XCTUnwrap(row["valid"] as? Bool)
            root["commands"] = [["id": "test", "name": "Test", "steps": steps] as Object]
            let bytes = try JSONSerialization.data(withJSONObject: root)
            if !valid {
                XCTAssertThrowsError(try PluginManifest.decode(bytes), name)
                continue
            }
            let file = try PluginManifest.decode(bytes)
            XCTAssertEqual(try PluginManifest.decode(file.encoded()), file, name)
            var entry = InstalledPlugin(manifest: file)
            entry.enabled = true
            let app = "/Applications/Local.app"
            if file.slots.contains("editor") { entry.bindings["editor"] = app }
            let plan = try entry.plan("test", exists: { _ in true })
            XCTAssertEqual(plan.count, steps.count, name)
            for (operation, step) in zip(plan, file.commands[0].steps) {
                switch operation {
                case .local: XCTFail("Portable fixture contains a local step")
                case .delay(let ms):
                    XCTAssertEqual(step.kind, .wait, name)
                    XCTAssertEqual(String(ms), step.value, name)
                case .open(let kind, let target):
                    XCTAssertEqual(kind.rawValue, step.kind.rawValue, name)
                    XCTAssertEqual(target, step.kind == .application ? app : step.value, name)
                }
            }
        }
    }

    func testEditorTemplateAndReferenceFormat() throws {
        let template = try PluginManifest.decode(Data(PluginManifest.template.utf8))
        XCTAssertEqual(template.commands.first?.steps.count, 3)
        XCTAssertEqual(PluginManifest.reference("org.demo.tool/start")?.command, "start")
        for input in ["", "org.example", "../bad/run", "org.example/one/two", "org.example/:bad", "org.Example/app", "a..b/c"] {
            XCTAssertNil(PluginManifest.reference(input))
        }
    }

    func testRejectsMalformedContentExtraFieldsAndOversizedFiles() {
        let sample = PluginManifest.template
        for (old, bad) in [
            ("OrbitRingPlugin", "OrbitRingTheme"), ("local.workspace", "bad name"),
            ("\"version\": 1", "\"version\": 2"), ("\"revision\": 1", "\"revision\": 0"),
            ("\"id\": \"start\"", "\"id\": \"start\",\"enabled\":true"),
            ("\"kind\":\"folder\"", "\"kind\":\"folder\",\"args\":\"hidden\""),
            ("\"name\":", "\"bindings\":{},\"name\":"),
            ("\"terminal\"", "\"script\""), ("\"350\"", "350"), ("~/Downloads", "other")
        ] {
            let test = sample.replacingOccurrences(of: old, with: bad)
            XCTAssertNotEqual(test, sample)
            XCTAssertThrowsError(try PluginManifest.decode(Data(test.utf8)))
        }
        XCTAssertThrowsError(try PluginManifest.decode(Data(count: 65537)))
        XCTAssertThrowsError(try PluginManifest.decode(Data("{}".utf8)))
    }

    func testStepAllowListAndWaitLimits() throws {
        for value in ["file:///test", "http://example.org", "https://name:pass@example.org",
                      "https://example.org/a b", "https://user@example.org", "javascript:1",
                      "https://example.org/\u{202e}hidden", "https://bad\\path/"] {
            XCTAssertThrowsError(try PluginManifest.Step(kind: .website, value: value).validate(), value)
        }
        for path in ["/Applications", "~/Documents/../Other", "open editor", "~/Library", "C:\\x"] {
            XCTAssertThrowsError(try PluginManifest.Step(kind: .terminal, value: path).validate())
            XCTAssertThrowsError(try PluginManifest.Step(kind: .folder, value: path).validate())
            XCTAssertThrowsError(try PluginManifest.Step(kind: .application, value: path).validate())
        }
        for delay in ["0", "-1", "1.5", "30001", "0100", "200ms"] {
            XCTAssertThrowsError(try PluginManifest.Step(kind: .wait, value: delay).validate())
        }
        XCTAssertEqual(try PluginManifest.Step(kind: .wait, value: "3000").validate(), 3000)
        XCTAssertEqual(try PluginManifest.Step(kind: .browser, value: "").validate(), 0)
        XCTAssertThrowsError(try PluginManifest.Step(kind: .browser, value: "anything").validate())
    }

    func testRejectsTooManyStepsDuplicateCommandsAndTrailingWait() throws {
        typealias Step = PluginManifest.Step
        let folder = Step(kind: .folder, value: "~")
        let wait = Step(kind: .wait, value: "30000")
        for steps in [[], [folder, wait], [wait, wait, wait, wait, wait, folder], Array(repeating: folder, count: 33)] {
            let command = PluginManifest.Command(id: "start", name: "Start", steps: steps)
            let file = PluginManifest(format: "OrbitRingPlugin", version: 1, id: "local.test", name: "Test",
                                      revision: 1, commands: [command])
            XCTAssertThrowsError(try file.validate())
        }
        let single = PluginManifest.Command(id: "start", name: "Start", steps: [folder])
        let dup = PluginManifest(format: "OrbitRingPlugin", version: 1, id: "local.test", name: "Test",
                                 revision: 1, commands: [single, single])
        XCTAssertThrowsError(try dup.validate())
    }

    func testPreflightAndExplicitOptIn() throws {
        var entry = InstalledPlugin(manifest: try plugin("Developer"))
        XCTAssertThrowsError(try entry.plan("work", exists: { _ in true }))
        entry.enabled = true
        XCTAssertThrowsError(try entry.plan("work", exists: { _ in true }))
        entry.bindings["editor"] = "/Applications/Demo.app"
        XCTAssertThrowsError(try entry.plan("work", exists: { _ in false }))
        XCTAssertEqual(try entry.plan("work", exists: { _ in true }),
                       [.open(.application, "/Applications/Demo.app"), .delay(500), .open(.terminal, "~/Documents")])
        XCTAssertEqual(try entry.plan("project", exists: { _ in false }).count, 3)
        XCTAssertThrowsError(try entry.plan("missing", exists: { _ in true }))
    }

    @MainActor
    func testExecutionOrderFailureAndCancellationWithoutOpeningApps() async throws {
        let steps: [InstalledPlugin.Operation] = [.open(.folder, "~"), .delay(1), .open(.terminal, "~")]
        var log: [ActionKind] = []
        try await PluginLibrary.execute(steps) { log.append($0.kind) }
        XCTAssertEqual(log, [.folder, .terminal])
        log = []
        do {
            try await PluginLibrary.execute(steps) { item in
                log.append(item.kind)
                throw CocoaError(.fileNoSuchFile)
            }
            XCTFail("expected failure")
        } catch PluginManifest.Issue.failed(let index, _) { XCTAssertEqual(index, 1) }
        XCTAssertEqual(log, [.folder])
        log = []
        let task = Task { @MainActor in
            try await PluginLibrary.execute(steps) { item in
                log.append(item.kind)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do { try await task.value; XCTFail("expected cancellation") } catch is CancellationError {}
        XCTAssertEqual(log, [.folder])
    }

    @MainActor
    func testCancellationDuringLastAction() async throws {
        let task = Task { @MainActor in
            try await PluginLibrary.execute([.open(.browser, "")]) { item in
                XCTAssertEqual(item.kind, .browser)
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            XCTFail("final action ignored cancellation")
        } catch is CancellationError {}
    }

    func testReinstallationDisablesAndUninstallationUnbindsNestedMenus() async throws {
        let manifest = try plugin("Desk")
        try await MainActor.run {
            let model = AppModel(config: Configuration(), persists: false)
            try model.installPlugin(manifest)
            XCTAssertEqual(model.plugins.installed.count, 1)
            let reference = manifest.id + "/downloads"
            XCTAssertThrowsError(try model.plugins.plan(for: reference))
            model.plugins.setEnabled(true, id: manifest.id)
            XCTAssertEqual(try model.plugins.plan(for: reference).count, 3)
            model.items[0] = RingAction(kind: .plugin, name: "工作台", target: reference)
            model.items[2] = RingAction(kind: .group)
            model.items[2].children?[1] = RingAction(kind: .plugin, name: "工作台", target: reference)
            for cross in [true, false] {
                let bytes = try ProfileArchive.encode(model.editingProfile, crossPlatform: cross)
                let imported = try ProfileArchive.decode(bytes, existing: [])
                // The Mac file menu also contains Recent Files and Favorites, which are local-only.
                let pending = imported.pending
                XCTAssertEqual(pending.filter { $0.parent == nil }.map(\.position), [0])
                XCTAssertEqual(pending.filter { $0.parent == imported.actions[2].id }.map(\.position), [1])
                XCTAssertEqual(pending.filter { $0.parent == imported.actions[3].id }.map(\.position), cross ? [3, 4] : [])
                XCTAssertEqual(pending.count, cross ? 4 : 2)
                XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(reference))
            }
            try model.installPlugin(manifest)
            XCTAssertEqual(model.plugins.installed.count, 1)
            XCTAssertThrowsError(try model.plugins.plan(for: reference))
            XCTAssertEqual(model.editingProfile.pending.count, 0)
            model.uninstallPlugin(manifest.id)
            XCTAssertTrue(model.plugins.installed.isEmpty)
            XCTAssertEqual(model.editingProfile.pending.count, 2)
            XCTAssertTrue(model.items[0].target.isEmpty)
        }
    }

    func testLibraryPersistenceAndV22SettingsUpgrade() async throws {
        let manifest = try plugin("Desk")
        try await MainActor.run {
            let suite = "PluginTests.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            var old = Configuration()
            old.look.theme = .glass
            old.actions = KeyChord.editorActions()
            let data = try JSONEncoder().encode(old)
            defaults.set(data, forKey: "orbit.configuration.v9")
            let library = PluginLibrary(defaults: defaults)
            try library.install(manifest)
            library.setEnabled(true, id: manifest.id)
            let restored = PluginLibrary(defaults: defaults)
            XCTAssertEqual(restored.installed, library.installed)
            XCTAssertEqual(Configuration.load(from: defaults), old)
            var changed = old
            changed.actions[1] = RingAction(kind: .plugin, target: manifest.id + "/downloads")
            changed.save(to: defaults)
            XCTAssertEqual(Configuration.load(from: defaults), changed)
            XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v9"), data)
        }
    }
}
