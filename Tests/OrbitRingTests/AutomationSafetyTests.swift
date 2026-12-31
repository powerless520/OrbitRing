import AppKit
import XCTest
@testable import OrbitRing

final class AutomationSafetyTests: XCTestCase {
    typealias Step = PluginManifest.Step
    private func site(_ rule: LocalStep? = nil) -> Step {
        Step(kind: .website, value: "https://example.org/", rule: rule)
    }

    @MainActor func testSharedConditionsAndMissingParents() async throws {
        struct Sample: Decodable {
            let condition: Int
            let ok, run: Bool
            let output, pattern: String
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/automation.json")
        for row in try JSONDecoder().decode([Sample].self, from: Data(contentsOf: file)) {
            let rule = LocalStep(parent: UUID(), condition: row.condition, match: row.pattern)
            XCTAssertEqual(try AutomationRun.matches(rule, ok: row.ok, output: row.output), row.run)
        }
        for rule in [LocalStep(condition: 2), LocalStep(pass: true), LocalStep(match: "x")] {
            let step = site(rule)
            XCTAssertThrowsError(try LocalStep.validate([step]))
            do {
                _ = try await AutomationRun().perform(step, at: 0, name: "orphan") { _ in XCTFail(); return "" }
                XCTFail("Missing parent must fail closed")
            } catch is WorkflowFailure {}
        }
        XCTAssertEqual(try AutomationRun.failurePolicy(3, remaining: 0), 2)
        XCTAssertEqual(try AutomationRun.failurePolicy(3, remaining: 1), 3)
        XCTAssertEqual(try AutomationRun.parallelEnd(mode: 1, prefill: true, count: 32), 31)
    }

    @MainActor func testDeliveryRequiresSuccessAndNoFailures() async throws {
        let source = LocalStep(failure: 1)
        let successOnly = site(LocalStep(parent: source.id, condition: 1))
        let failureOnly = site(LocalStep(parent: source.id, condition: 2))
        let disabled = site(LocalStep(disabled: true))
        for mode in 0...2 {
            for (steps, shouldFail, expectedOpens, copies) in [
                ([site(source), successOnly], true, 1, 0),
                ([site(source), failureOnly], true, 2, 0),
                ([site(source), failureOnly], false, 1, 1),
                ([disabled, site()], false, 1, 1),
                ([site(LocalStep(id: source.id, disabled: true)), successOnly], false, 0, 0)
            ] {
                var scene = SavedScene(recipe: SceneRecipe(name: "条件", steps: steps, text: "sample"), runMode: mode)
                scene.delivery = .clipboard
                let lib = PluginLibrary(defaults: nil)
                var opened = 0, copied = 0
                let task = lib.startScene(scene, checkOnly: false, terminalID: TerminalApp.systemID, open: { _ in
                    opened += 1
                    if opened == 1 && shouldFail { throw CocoaError(.fileNoSuchFile) }
                }, copy: { _ in copied += 1; return true }, showIssues: { XCTFail() }, onError: { XCTFail($0) })
                await task?.value
                XCTAssertEqual(opened, expectedOpens)
                XCTAssertEqual(copied, copies)
                if shouldFail { XCTAssertTrue(lib.sceneStatus?.message.contains("第 1 步失败") == true) }
            }
        }
    }

    @MainActor func testFailureBlocksPrefillEvenWhenFollowingLaunchSucceeds() async {
        let steps = [site(LocalStep(failure: 1)), Step(kind: .application, value: "editor")]
        var scene = SavedScene(recipe: SceneRecipe(name: "预填", steps: steps, text: "sample"))
        scene.bindApplication("/System/Applications/Utilities/Terminal.app", to: "editor")
        scene.delivery = .prefill
        let prefill = ScenePrefill(problem: { _ in nil }, launch: { _, _ in XCTFail(); return .filled })
        let lib = PluginLibrary(defaults: nil)
        var opens = 0
        let task = lib.startScene(scene, checkOnly: false, terminalID: TerminalApp.systemID, prefill: prefill,
            open: { action in
                opens += 1
                if action.kind == .website { throw CocoaError(.fileNoSuchFile) }
            }, copy: { _ in XCTFail(); return false }, showIssues: { XCTFail() }, onError: { XCTFail($0) })
        await task?.value
        XCTAssertEqual(opens, 2)
        XCTAssertTrue(lib.sceneStatus?.message.contains("未预填") == true)
    }

    @MainActor func testLegacyStorageIsolationAndPreviewRollback() async throws {
        let old = "orbit.configuration.v12"
        for preview in [false, true] {
            let suite = "Migration-\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            var original = Configuration()
            let normal = SavedScene(recipe: SceneRecipe(name: "普通", steps: [site()], text: ""))
            let guarded = SavedScene(recipe: SceneRecipe(name: "本机", steps: [site(), site(LocalStep(disabled: true))], text: ""))
            original.scenes = preview ? [normal, guarded] : [normal]
            if preview { original.actions[0] = RingAction(kind: .scene, target: guarded.id.uuidString) }
            let bytes = try JSONEncoder().encode(original)
            defaults.set(bytes, forKey: old)
            defaults.set(bytes, forKey: old + ".backup")
            let store = ConfigurationStore(defaults: defaults)
            var value = try XCTUnwrap(store.open { _ in XCTFail(); return false })
            XCTAssertEqual(value, original)
            XCTAssertEqual(defaults.data(forKey: ConfigurationStore.current), bytes)
            if !preview { value.scenes.append(guarded) }
            value.sound.toggle()
            XCTAssertTrue(value.save(to: defaults))
            for key in [old, old + ".backup"] {
                let data = try XCTUnwrap(defaults.data(forKey: key))
                let fallback = try XCTUnwrap(Configuration.decodeStored(data, version: 12))
                XCTAssertEqual(fallback.scenes, [normal])
                if preview {
                    XCTAssertEqual(fallback.actions[0].kind, .unassigned)
                    XCTAssertTrue(defaults.dictionaryRepresentation().contains {
                        $0.key.hasPrefix(key + ".preAutomation.") && ($0.value as? Data) == bytes
                    })
                } else { XCTAssertEqual(data, bytes) }
            }
            defaults.set(try JSONEncoder().encode(Configuration()), forKey: old)
            XCTAssertEqual(store.read().configuration, value)
            var draft = WorkflowDraft()
            if preview { draft.current.steps = guarded.recipe.steps }
            let entry = draft.entry
            let plugins = try JSONEncoder().encode([entry])
            defaults.set(plugins, forKey: "orbit.plugins.v1")
            defaults.set(try JSONEncoder().encode(entry), forKey: "orbit.workflowDraft")
            let library = PluginLibrary(defaults: defaults)
            XCTAssertEqual(library.installed, [entry])
            XCTAssertEqual(library.savedDraft, entry)
            library.remove(entry.id)
            library.deleteDraft()
            let reload = PluginLibrary(defaults: defaults)
            XCTAssertNil(reload.savedDraft)
            XCTAssertTrue(reload.installed.isEmpty)
            XCTAssertEqual(defaults.data(forKey: preview ? "orbit.plugins.v1.preAutomation" : "orbit.plugins.v1"), plugins)
        }
    }

    func testEightActionUpgradePreservesBindingsAndColorSettings() throws {
        let suite = "WheelMigration-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var original = Configuration.fresh
        original.boundaryDegrees = 4
        original.actions[2].browserID = "org.example.browser"
        original.rules = [AppRule(id: "org.example.editor", name: "Editor", profileID: original.defaultID)]
        let data = try JSONEncoder().encode(original)
        defaults.set(data, forKey: "orbit.configuration.v12")
        defaults.set("HSL", forKey: "orbit.color.format")
        let store = ConfigurationStore(defaults: defaults)
        var value = try XCTUnwrap(store.open { _ in XCTFail(); return false })
        try store.upgradeWheel(&value)
        XCTAssertEqual(value, original)
        XCTAssertEqual(defaults.string(forKey: "orbit.color.format"), "HSL")
        XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v12"), data)
        XCTAssertEqual(store.read().configuration, original)
    }

    @MainActor func testScriptChangesAndRemovalDiscardLateResults() async throws {
        let suite = "ScriptOutput-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shelf = ScriptShelf(defaults: defaults)
        let original = LibraryScript(name: "Sample")
        var updated = original
        updated.name = "New"
        try shelf.save(original)
        shelf.setOutput("private", for: original)
        XCTAssertEqual(shelf.output[original.id], "private")
        XCTAssertTrue(ScriptShelf(defaults: defaults).output.isEmpty)
        try shelf.save(updated)
        shelf.setOutput("stale", for: original)
        XCTAssertTrue(shelf.output.isEmpty)
        shelf.setOutput("new", for: updated)
        shelf.clear()
        XCTAssertTrue(shelf.output.isEmpty)
        shelf.setOutput("private", for: updated)
        try shelf.save(updated, remove: true)
        shelf.setOutput("late", for: updated)
        XCTAssertTrue(shelf.output.isEmpty)
    }

    @MainActor func testScreenRefreshAndTimeoutOnlyLaunchOneCapture() async throws {
        var launches = 0
        CaptureDisplayFence.afterDismissal { launches += 1 }
        XCTAssertEqual(launches, 0)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(launches, 1)
    }

    @MainActor func testCaptureCancellationAndLateCompletionPreserveClipboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let png = try Data(contentsOf: file)
        board.clearContents()
        XCTAssertTrue(board.setString("initial", forType: .string))
        let start = board.changeCount
        let requests = PendingCapture()
        func finish(_ status: Int32, _ path: URL, _ command: CaptureCommand?, _ change: Int) async -> CaptureFeedback? {
            var result: CaptureFeedback?
            await requests.complete(requests.begin(), status: status, destination: path, command: command,
                                    previousChange: change, board: board) { result = $0 }
            return result
        }
        guard case .notice = await finish(1, file, .copy, start),
              case .notice = await finish(0, missing, .copy, start),
              case .process(_, .pin) = await finish(0, file, .pin, start) else {
            return XCTFail("Unexpected capture state")
        }
        for command in [CaptureCommand.recognize, .translate] {
            guard case .process(let pixels, let action) = await finish(0, file, command, start) else {
                return XCTFail("Expected pixels for OCR without a clipboard write")
            }
            XCTAssertEqual(action, command)
            XCTAssertEqual(pixels.width, 18)
            XCTAssertEqual(pixels.height, 18)
        }
        XCTAssertEqual(board.changeCount, start)
        board.clearContents()
        XCTAssertTrue(board.setString("newer", forType: .string))
        guard case .preview(_, _, .some(let pending)) = await finish(0, file, .copy, start) else {
            return XCTFail("Late result should stay in preview")
        }
        XCTAssertEqual(pending, png)
        XCTAssertEqual(board.string(forType: .string), "newer")
        let previous = board.changeCount
        guard case .preview(_, _, nil) = await finish(0, file, .copy, previous) else {
            return XCTFail("Expected direct PNG copy")
        }
        XCTAssertEqual(board.data(forType: .png), png)
        let copied = board.changeCount
        guard case .notice(let text) = await finish(0, missing, .copy, previous) else { return XCTFail() }
        XCTAssertTrue(text.contains("已复制"))
        XCTAssertEqual(board.changeCount, copied)
    }

    @MainActor func testExplicitRetryUsesOriginalPNGAfterCaptureCleanup() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let bytes = try Data(contentsOf: url)
        let requests = PendingCapture()
        defer { requests.cancel() }
        let process = requests.begin()
        let file = try requests.temporaryPNG(for: process)
        try bytes.write(to: file)
        let before = board.changeCount
        board.clearContents()
        XCTAssertTrue(board.setString("copied while selecting", forType: .string))
        let updated = board.changeCount
        var result: CaptureFeedback?
        await requests.complete(process, status: 0, destination: file, command: .copy,
                                previousChange: before, board: board) { result = $0 }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
        guard case .preview(_, _, .some(let retry)) = result else { return XCTFail("Missing retry") }
        XCTAssertEqual(board.changeCount, updated)
        XCTAssertEqual(board.string(forType: .string), "copied while selecting")
        XCTAssertTrue(CaptureFeedback.copyPNG(retry, board: board))
        XCTAssertEqual(board.data(forType: .png), bytes)
    }

    @MainActor func testPNGCopyRoundTripOnPrivatePasteboard() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let image = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
        let copies = ScreenshotCopies()
        let copied = await copies.prepare(image, board: board)()
        XCTAssertTrue(copied)
        let output = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(board.data(forType: .png))))
        XCTAssertEqual(output.pixelsWide, image.width)
        XCTAssertEqual(output.pixelsHigh, image.height)
    }
}
