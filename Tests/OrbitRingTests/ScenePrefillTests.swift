import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import OrbitRing

final class ScenePrefillTests: XCTestCase {
    private var sample: SavedScene {
        var scene = SavedScene(recipe: SceneRecipe(name: "准备笔记", steps: [
            .init(kind: .application, value: "editor"), .init(kind: .wait, value: "1"),
            .init(kind: .application, value: "editor")
        ], text: "今天的任务"))
        scene.bindApplication("/System/Applications/Utilities/Terminal.app", to: "editor")
        scene.delivery = .prefill
        return scene
    }

    func testLocalConsentOnlyAndRebinding() throws {
        var scene = try sample.prepared(existing: [])
        let saved = try JSONDecoder().decode(SavedScene.self, from: JSONEncoder().encode(scene))
        XCTAssertEqual(saved.delivery, .prefill)
        let link = try PortableImport.link(for: saved.recipe)
        guard case .scene(let imported) = try PortableImport.preview(link, config: Configuration()) else {
            return XCTFail("Missing scene")
        }
        XCTAssertEqual(imported.delivery, .manual)
        XCTAssertTrue(imported.bindings.isEmpty)
        scene.bindApplication("/Applications/Other.app", to: "editor")
        XCTAssertEqual(scene.delivery, .manual)
        scene.delivery = .clipboard
        XCTAssertNil(scene.prefill)
        scene.delivery = .prefill
        XCTAssertNil(scene.copyText)
        scene.copyText = true
        XCTAssertThrowsError(try scene.prepared(existing: []))
        scene = sample
        scene.bindings.removeAll()
        XCTAssertThrowsError(try scene.prepared(existing: []))
        scene = sample
        scene.recipe.steps.append(.init(kind: .browser, value: ""))
        XCTAssertThrowsError(try scene.prepared(existing: []))
        for text in ["", "  ", "a\nb", "a\rb", "a\tb", "a\u{2028}b"] {
            scene = sample
            scene.recipe.text = text
            XCTAssertThrowsError(try scene.prepared(existing: []))
        }
    }

    func testRestrictedRoles() {
        XCTAssertTrue(ScenePrefill.supports(role: kAXTextAreaRole, subrole: nil))
        XCTAssertTrue(ScenePrefill.supports(role: kAXTextFieldRole, subrole: "AXUnknown"))
        XCTAssertFalse(ScenePrefill.supports(role: kAXTextFieldRole, subrole: kAXSecureTextFieldSubrole))
        XCTAssertFalse(ScenePrefill.supports(role: kAXTextFieldRole, subrole: "AXSearchField"))
        XCTAssertFalse(ScenePrefill.supports(role: "AXWebArea", subrole: nil))
    }

    @MainActor
    func testPreflightBlocksEarlyStepsAndOnlyLastAppReceivesText() async {
        let library = PluginLibrary(defaults: nil)
        var log = [String]()
        var problem: SceneCheck.Problem? = .permission
        let scene = sample
        let driver = ScenePrefill(problem: { _ in problem }, launch: { path, text in
            XCTAssertEqual(path, scene.bindings["editor"])
            XCTAssertEqual(library.sceneStatus?.step, 3)
            log.append(text)
            return .filled
        })
        func run(_ dry: Bool) async {
            let task = library.startScene(scene, checkOnly: dry, terminalID: TerminalApp.systemID, prefill: driver,
                open: { _ in log.append("open") }, copy: { _ in XCTFail("Changed clipboard"); return false },
                showIssues: { log.append("repair") }, onError: { XCTFail($0) })
            await task?.value
        }
        await run(false)
        XCTAssertEqual(library.sceneStatus?.issues, [3: .permission])
        XCTAssertEqual(log, ["repair"])
        problem = nil
        await run(true)
        XCTAssertEqual(log, ["repair"])
        await run(false)
        XCTAssertEqual(log, ["repair", "open", scene.recipe.text])
        XCTAssertTrue(library.sceneStatus?.message.contains("未发送") == true)
        let excluded = ScenePrefill.system { _ in false }
        XCTAssertEqual(excluded.problem(scene.bindings["editor"]!), .excluded)
    }

    @MainActor
    func testSceneEditorWithPrefillFitsStudio() {
        _ = NSApplication.shared
        let model = AppModel(config: Configuration(), persists: false)
        let view = NSHostingView(rootView: SceneEditor(model: model, scene: sample))
        let size = view.fittingSize
        XCTAssertGreaterThan(size.width, 500)
        XCTAssertLessThanOrEqual(size.width, StudioView.width)
        XCTAssertLessThanOrEqual(size.height, StudioView.height)
    }

    @MainActor
    func testAppKitBlankOccupiedAndChangingFocus() async throws {
        // Use real AppKit controls in our own process. No system permission prompts, clipboard or key events.
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let first = NSTextView(frame: NSRect(x: 0, y: 0, width: 390, height: 100))
        let second = NSTextView(frame: NSRect(x: 0, y: 110, width: 390, height: 100))
        window.contentView?.addSubview(first)
        window.contentView?.addSubview(second)
        func run(between: () -> Void) async throws -> ScenePrefill.Outcome {
            XCTAssertTrue(window.makeFirstResponder(first))
            return try await ScenePrefill.attempt(text: "测试文字", sleep: { _ in between() }, probe: { () -> ScenePrefill.Probe<NSTextView> in
                guard let view = window.firstResponder as? NSTextView else { return .waiting }
                return view.string.isEmpty ? .ready(view) : .reject(.notEmpty)
            }, write: { view, text in
                view.insertText(text, replacementRange: view.selectedRange())
                return .filled
            })
        }
        let filled = try await run {}
        XCTAssertEqual(filled, .filled)
        XCTAssertEqual(first.string, "测试文字")
        let existing = try await run {}
        XCTAssertEqual(existing, .notEmpty)
        first.string = ""
        let typed = try await run { first.string = "用户刚输入" }
        XCTAssertEqual(typed, .notEmpty)
        XCTAssertEqual(first.string, "用户刚输入")
        first.string = ""
        let changed = try await run { window.makeFirstResponder(second) }
        XCTAssertEqual(changed, .focusChanged)
        XCTAssertTrue(first.string.isEmpty && second.string.isEmpty)
    }

    @MainActor
    func testTimeoutAndCancellationNeverWrite() async throws {
        var clock = 0.0
        let timeout = try await ScenePrefill.attempt(text: "内容", now: { clock }, sleep: { _ in clock += 1 },
            probe: { ScenePrefill.Probe<Int>.waiting }, write: { _, _ in XCTFail(); return .filled })
        XCTAssertEqual(timeout, .timedOut)
        let task = Task { @MainActor in
            try await ScenePrefill.attempt(text: "内容", sleep: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }, probe: { .ready(1) }, write: { _, _ in XCTFail(); return .filled })
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
    }
}
