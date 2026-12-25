import Foundation
import XCTest
@testable import OrbitRing

final class SceneRecipeTests: XCTestCase {
    private var sample: SceneRecipe {
        SceneRecipe(name: "日常办公", steps: [.init(kind: .browser, value: ""),
                                            .init(kind: .application, value: "editor")], text: "第一行\n第二行")
    }

    func testWindowsExamplesAndDuplicateNames() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Windows/Examples/Scenes")
        let examples = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertFalse(examples.isEmpty)
        for file in examples {
            let source = try String(contentsOf: file, encoding: .utf8)
            var config = Configuration()
            guard case .scene(let first) = try PortableImport.preview(source, config: config) else {
                return XCTFail("Expected scene")
            }
            XCTAssertTrue(config.scenes.isEmpty)
            config.scenes.append(first)
            let link = try PortableImport.link(for: first.recipe)
            guard case .scene(let second) = try PortableImport.preview(link, config: config) else {
                return XCTFail("Expected scene link")
            }
            XCTAssertNotEqual(first.id, second.id)
            XCTAssertEqual(second.recipe.name, first.recipe.name + " (2)")
            XCTAssertEqual(second.recipe.steps, first.recipe.steps)
            XCTAssertEqual(second.recipe.text, first.recipe.text)
            XCTAssertTrue(second.bindings.isEmpty)
        }
    }

    func testAssistantExamplesAndPrivacy() throws {
        XCTAssertEqual(SceneRecipe.templates.count, 5)
        for template in SceneRecipe.templates {
            XCTAssertEqual(try SceneRecipe.decode(template.encoded()), template)
        }
        var privateProfile = WheelProfile.original()
        privateProfile.actions[0] = RingAction(kind: .website, name: "private-name", target: "https://private.example/")
        var request = AssistantRequest()
        for task in AssistantRequest.Task.allCases {
            request.task = task
            let text = try request.prompt(trigger: .option, delay: 0.22, profile: privateProfile)
            XCTAssertFalse(text.contains("private-name"))
            XCTAssertFalse(text.contains("private.example"))
            if task == .practice { continue }
            let start = try XCTUnwrap(text.firstIndex(of: "{"))
            let preview = try PortableImport.preview(String(text[start...]), config: Configuration())
            switch preview {
            case .scene: XCTAssertEqual(task, .scene)
            case .wheel: XCTAssertTrue(task == .wheel || task == .improve)
            }
        }
    }

    @MainActor
    func testLocalBindingsAndWheelReferencesStayLocal() async throws {
        var scene = try sample.copy(existing: [])
        scene.recipe.steps[0] = .init(kind: .folder, value: "~")
        let unbound = try await SceneCheck.inspect(scene, terminalID: TerminalApp.systemID)
        XCTAssertEqual(unbound.issues, [2: .application("editor")])
        XCTAssertNil(unbound.plan)
        scene.bindings["editor"] = "/Applications/Local.app"
        let missing = try await SceneCheck.inspect(scene, terminalID: TerminalApp.systemID)
        XCTAssertNil(missing.plan)
        let installed = try XCTUnwrap(TerminalApp.lookup(TerminalApp.systemID)).url.path
        scene.bindings["editor"] = installed
        let ready = try await SceneCheck.inspect(scene, terminalID: TerminalApp.systemID)
        XCTAssertEqual(ready.plan?.last, .open(.application, installed))
        let json = String(decoding: try scene.recipe.encoded(), as: UTF8.self)
        XCTAssertFalse(json.contains(installed))
        var config = Configuration()
        config.scenes = [scene]
        var group = RingAction(kind: .group)
        group.children?[0] = RingAction(kind: .scene, name: "工作", target: scene.id.uuidString)
        config.actions[0] = group
        let data = try ProfileArchive.encode(config.profiles[0], crossPlatform: true)
        let restored = try ProfileArchive.decode(data, existing: [])
        XCTAssertEqual(restored.actions[0].children?[0].kind, .unassigned)
        config.removeScenes(matching: scene.id)
        XCTAssertEqual(config.actions[0].children?[0].kind, .unassigned)
        XCTAssertTrue(config.scenes.isEmpty)
    }

    func testEditingKeepsShortcutsAndBindingsLocal() throws {
        var first = try sample.copy(existing: [])
        first.shortcut = 3
        first.reuseApps = false
        first.copyText = true
        XCTAssertEqual(try JSONDecoder().decode(SavedScene.self, from: JSONEncoder().encode(first)), first)
        first.bindings["editor"] = "/Applications/Local.app"
        var config = Configuration()
        config.scenes = [first]
        let link = try PortableImport.link(for: first.recipe)
        guard case .scene(var second) = try PortableImport.preview(link, config: config) else {
            return XCTFail("Expected scene")
        }
        XCTAssertNil(second.shortcut)
        XCTAssertNil(second.reuseApps)
        XCTAssertNil(second.copyText)
        XCTAssertTrue(second.bindings.isEmpty)
        second.shortcut = 3
        XCTAssertThrowsError(try second.prepared(existing: [first]))
        config.scenes.append(second)
        XCTAssertFalse(config.validLayout)
        second.shortcut = 10
        XCTAssertThrowsError(try second.prepared(existing: [first]))
        second.shortcut = 2
        second.recipe.name = " " + first.recipe.name
        XCTAssertThrowsError(try second.prepared(existing: [first]))
        var edited = first
        edited.recipe.steps.removeLast()
        let saved = try edited.prepared(existing: [first])
        XCTAssertTrue(saved.bindings.isEmpty)
        XCTAssertEqual(saved.shortcut, 3)
        XCTAssertEqual(first.bindings.count, 1)
    }

    @MainActor
    func testBindSelectedChildUndoAndRejectStaleConfirmation() throws {
        var config = Configuration()
        let scene = try SceneRecipe.templates[0].copy(existing: [])
        config.scenes = [scene]
        config.actions[1] = RingAction(kind: .group, name: "工具")
        let old = RingAction(kind: .unassigned, name: "项目", symbol: "star")
        config.actions[1].children?[2] = old
        let model = AppModel(config: config, persists: false)
        model.selected = 1
        model.enterGroup()
        model.selected = 2
        let proposal = try XCTUnwrap(model.proposedBinding(for: scene))
        model.selected = 1
        model.bindScene(proposal)
        XCTAssertEqual(model.config, config)
        model.selected = 2
        model.bindScene(proposal)
        XCTAssertEqual(model.items[2].target, scene.id.uuidString)
        XCTAssertEqual(model.items[2].kind, .scene)
        XCTAssertEqual(model.items[2].id, old.id)
        XCTAssertEqual(model.items[2].name, old.name)
        XCTAssertEqual(model.items[2].symbol, old.symbol)
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.config, config)
        XCTAssertEqual(model.parentID, config.actions[1].id)
        XCTAssertEqual(model.selected, 2)
    }

    @MainActor
    func testEditingRelabelsOnlyUnmodifiedReferences() throws {
        var config = Configuration()
        var scene = try sample.copy(existing: [])
        config.scenes = [scene]
        var group = RingAction(kind: .group)
        group.children?[0] = RingAction(kind: .scene, name: scene.recipe.name, target: scene.id.uuidString)
        config.actions[0] = group
        config.actions[1] = RingAction(kind: .scene, name: "自定义", target: scene.id.uuidString)
        let model = AppModel(config: config, persists: false)
        scene.recipe.name = "  新场景  "
        try model.saveScene(scene)
        XCTAssertEqual(model.config.scenes.count, 1)
        XCTAssertEqual(model.config.actions[0].children?[0].name, "新场景")
        XCTAssertEqual(model.config.actions[1].name, "自定义")
    }

    func testRejectsDeviceFieldsUnsafePathsAndExcessiveWait() throws {
        let json = String(decoding: try sample.encoded(), as: UTF8.self)
        for field in ["bindings", "shortcut", "reuseApps", "copyText", "prefill"] {
            let changed = "{\"\(field)\":true," + String(json.dropFirst())
            XCTAssertThrowsError(try PortableImport.preview(changed, config: Configuration()))
        }
        var invalid = sample
        invalid.steps[1].value = "/Applications/Editor.app"
        XCTAssertThrowsError(try invalid.encoded())
        invalid.steps = [.init(kind: .wait, value: "3000"), .init(kind: .wait, value: "2001"),
                         .init(kind: .browser, value: "")]
        XCTAssertThrowsError(try invalid.encoded())
        XCTAssertThrowsError(try PortableImport.preview(PortableImport.prefix + "_w", config: Configuration()))
    }

    @MainActor
    func testManualImportUndoAndStaleConfirmation() throws {
        let model = AppModel(config: Configuration(), persists: false)
        let link = try PortableImport.link(for: sample)
        let draft = try PortableImport.preview("```text\n" + link + "\n```", config: model.config)
        try model.importCopy(draft)
        let first = try XCTUnwrap(model.recentImport)
        XCTAssertThrowsError(try model.importCopy(draft))
        let before = model.config
        let wheel = try PortableImport.link(for: WheelProfile.original())
        try model.importCopy(PortableImport.preview(wheel, config: model.config))
        XCTAssertThrowsError(try model.undoImport(first))
        XCTAssertEqual(model.config.defaultID, before.defaultID)
        try model.undoImport(XCTUnwrap(model.recentImport))
        XCTAssertEqual(model.config, before)
        XCTAssertEqual(model.editingID, before.defaultID)
        try model.importCopy(PortableImport.preview(link, config: model.config))
        let last = try XCTUnwrap(model.recentImport)
        model.config.sound.toggle()
        model.config.sound.toggle()
        XCTAssertThrowsError(try model.undoImport(last))
    }

    func testUpgradePreservesPreviousConfigurationAndBindings() throws {
        let suite = "OrbitScenes." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = try JSONEncoder().encode(Configuration())
        defaults.set(original, forKey: "orbit.configuration.v11")
        let store = ConfigurationStore(defaults: defaults)
        var next = try XCTUnwrap(store.open { _ in false })
        var scene = try sample.copy(existing: [])
        scene.bindings["editor"] = "/Applications/Local.app"
        next.scenes = [scene]
        next.actions[0] = RingAction(kind: .scene, target: scene.id.uuidString)
        XCTAssertTrue(store.save(next))
        XCTAssertEqual(store.read().configuration, next)
        XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v11"), original)
        XCTAssertEqual(defaults.data(forKey: ConfigurationStore.backup), original)
    }
}
