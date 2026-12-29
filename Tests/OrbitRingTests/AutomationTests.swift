import Foundation
import XCTest
@testable import OrbitRing

final class AutomationTests: XCTestCase {
    typealias Step = PluginManifest.Step

    @MainActor
    func testDirectScriptBindingKeepsConfirmationPathAndDoesNotTravel() throws {
        let model = AppModel(config: Configuration(), persists: false)
        let original = model.items
        let item = LibraryScript(name: "测试脚本", code: "echo test")
        model.bindScript(item)
        XCTAssertEqual(model.items[0].kind, .scriptRef)
        XCTAssertEqual(model.items[0].id, original[0].id)
        XCTAssertTrue(model.config.referencesScript(item.id))
        XCTAssertTrue(model.config.scenes.isEmpty)
        let results = SearchItem.catalog(profile: model.editingProfile, scenes: [], plugins: [], favorites: [])
        XCTAssertFalse(results.contains { result in
            if case .action(let action) = result.destination { return action.kind == .scriptRef }
            return false
        })
        XCTAssertEqual(item.singleRun.recipe.steps.first?.value, item.id.uuidString)
        for shared in [true, false] {
            let data = try ProfileArchive.encode(model.editingProfile, crossPlatform: shared)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(item.id.uuidString))
            XCTAssertEqual(try ProfileArchive.decode(data, existing: []).actions[0].kind, .unassigned)
        }
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.items, original)
        model.restoreEdit(redo: true)
        XCTAssertEqual(model.items[0].target, item.id.uuidString)
    }

    func testLocalStepsRoundTripAndCannotBeShared() throws {
        let id = UUID().uuidString
        let first = Step(kind: .script, value: id, rule: LocalStep())
        let condition = LocalStep(parent: first.rule?.id, condition: 3, match: "ready", pass: true)
        let second = Step(kind: .script, value: id, rule: condition)
        let recipe = SceneRecipe(name: "本机流程", steps: [first, second], text: "")
        let scene = SavedScene(recipe: recipe, runMode: 2)
        XCTAssertTrue(scene.valid)
        let data = try JSONEncoder().encode(scene)
        XCTAssertEqual(try JSONDecoder().decode(SavedScene.self, from: data), scene)
        XCTAssertThrowsError(try recipe.encoded())
        XCTAssertThrowsError(try PortableImport.link(for: recipe))
        XCTAssertThrowsError(try SceneRecipe.decode(JSONEncoder().encode(recipe)))
        XCTAssertThrowsError(try LocalStep.validate([second, first]))
        XCTAssertNotEqual(second.duplicateStep().rule?.id, second.rule?.id)
        XCTAssertThrowsError(try LocalStep.validate([first, first]))
    }

    func testParametersAndTemplates() throws {
        for example in ScriptIdea.examples {
            let script = try example.1.draft(category: example.0)
            XCTAssertEqual(try JSONDecoder().decode(LibraryScript.self, from: JSONEncoder().encode(script)), script)
        }
        let bad = ScriptParameter(key: "INPUT", label: "占用保留参数")
        XCTAssertThrowsError(try ScriptSetup(fields: [bad]).validate())
        let file = ScriptParameter(key: "FILE", label: "文件", type: "file")
        XCTAssertThrowsError(try ScriptSetup(fields: [file, file]).validate())
        XCTAssertThrowsError(try ScriptSetup(timeout: 601).validate())
    }

    @MainActor
    func testStepConditionsAndInput() async throws {
        let engine = AutomationRun()
        let first = Step(kind: .script, value: "script", rule: LocalStep())
        let next = Step(kind: .script, value: "target",
                        rule: LocalStep(parent: first.rule?.id, condition: 3, match: "ready", pass: true))
        var received: String?
        _ = try await engine.perform(first, at: 0, name: "source") { _ in "ready ✓" }
        _ = try await engine.perform(next, at: 1, name: "target") { value in received = value; return "" }
        XCTAssertEqual(received, "ready ✓")
        let failed = Step(kind: .application, value: "app", rule: LocalStep(parent: first.rule?.id, condition: 2))
        _ = try await engine.perform(failed, at: 2, name: "skip") { _ in XCTFail(); return "" }
        XCTAssertEqual(engine.skipped, [3])
    }

    @MainActor
    func testParallelAndMixedUseAtMostFourRequests() async throws {
        let steps = (0..<9).map { _ in Step(kind: .browser, value: "") }
        let scene = SavedScene(recipe: SceneRecipe(name: "混合", steps: steps, text: ""), runMode: 2)
        let plan = steps.map { _ in InstalledPlugin.Operation.open(.browser, "") }
        var active = 0, peak = 0, completed = 0
        _ = try await AutomationRun().runScene(scene, plan: plan, terminalID: TerminalApp.systemID,
            prefill: .live, open: { _ in
                active += 1
                peak = max(active, peak)
                try await Task.sleep(nanoseconds: 1_000_000)
                active -= 1
                completed += 1
            }, progress: { index in
                if index == 8 { XCTAssertEqual(completed, 8) }
            })
        XCTAssertEqual(completed, 9)
        XCTAssertLessThanOrEqual(peak, 4)
    }
}
