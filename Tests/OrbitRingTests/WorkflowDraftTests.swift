import Foundation
import XCTest
@testable import OrbitRing

final class WorkflowDraftTests: XCTestCase {
    @MainActor
    func testWorkspacePreflightCollectsAllMissingTargets() async throws {
        var draft = WorkflowDraft.workspace(directory: URL(fileURLWithPath: "/tmp/项目 A"), app: "/Applications/Code.app")
        XCTAssertEqual(draft.file.commands.count, 3)
        XCTAssertEqual(draft.current.steps.map(\.kind), [.projectApp, .projectTerminal])
        XCTAssertEqual(draft.file.commands[1].steps.first?.value, draft.current.steps.first?.value)
        draft.project = nil
        draft.bindings.removeAll()
        do {
            _ = try await WorkflowExecution.run(draft, only: nil, app: nil, check: true,
                                                open: { _ in XCTFail("Unexpected action") }, progress: { _ in XCTFail("Unexpected execution") })
            XCTFail("Expected missing bindings")
        } catch let error as WorkflowIssue {
            XCTAssertEqual(error.steps, [0, 1])
            XCTAssertEqual(error.message.components(separatedBy: "第 1 步").count, 3)
            XCTAssertFalse(error.canRetry)
        }
    }

    func testDirectionReviewUsesOldBearings() {
        let five = WheelProfile(name: "旧", actions: (0..<5).map { RingAction(kind: .folder, name: "目录\($0)", target: "/\($0)") })
        var eight = WheelProfile(name: "新", actions: (0..<8).map { RingAction(kind: .folder, name: "新\($0)", target: "/\($0)") })
        eight.actions[2].name = "目录1"
        eight.actions[3] = RingAction(kind: .unassigned)
        eight.actions[5] = RingAction(kind: .browser)
        let review = DirectionReview.compare(five, eight)
        let rows = review.map(\.text)
        XCTAssertEqual(review.compactMap(\.target).count, 3)
        XCTAssertTrue(review[1].matches(eight.actions[2]))
        XCTAssertFalse(review[1].matches(eight.actions[1]))
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows[0].contains("仅外观"))
        XCTAssertTrue(rows[1].contains("目标改变") && rows[1].contains("/2"))
        XCTAssertTrue(rows[2].contains("待配置"))
        XCTAssertTrue(rows[3].contains("动作改变"))
        XCTAssertTrue(rows[4].contains("新6"))
        XCTAssertTrue(DirectionReview.compare(five, five).isEmpty)
    }

    func testLocalWorkflowIsSeparateFromPortableManifest() throws {
        var draft = WorkflowDraft()
        draft.current.steps.removeAll()
        draft.addStep(.application)
        draft.addStep(.application)
        let key = draft.current.steps[0].value
        XCTAssertNotEqual(key, draft.current.steps[1].value)
        draft.bindings[key] = "/Applications/Code.app"
        draft.current.steps[1] = WorkflowDraft.make(.script)
        XCTAssertNotNil(draft.problem)
        XCTAssertEqual(try draft.trialStep(0, app: nil, exists: { _ in true }), .open(.application, "/Applications/Code.app"))
        let temp = URL(fileURLWithPath: "/Applications/Other.app")
        XCTAssertEqual(try draft.trialStep(0, app: temp, exists: { _ in true }), .open(.application, temp.path))
        XCTAssertEqual(draft.bindings[key], "/Applications/Code.app")
        draft.current.steps[0].kind = .projectApp
        draft.project = "/Users/me/项目 Demo"
        draft.current.steps[1].value = "print 'ok'"
        draft.addStep(.projectTerminal)
        XCTAssertNil(draft.problem)
        XCTAssertThrowsError(try draft.file.encoded())
        XCTAssertThrowsError(try PluginManifest.decode(JSONEncoder().encode(draft.file)))
        for step in draft.current.steps { XCTAssertThrowsError(try step.validate()) }
        let saved = try JSONDecoder().decode(InstalledPlugin.self, from: JSONEncoder().encode(draft.entry))
        XCTAssertFalse(saved.enabled)
        XCTAssertEqual(WorkflowDraft(saved: saved).entry, draft.entry)
        XCTAssertEqual(saved.project, draft.project)
        XCTAssertEqual(saved.bindings, draft.bindings)
        XCTAssertThrowsError(try WorkflowDraft.Step(kind: .script, value: "a\u{202e}").validate(local: true))
        XCTAssertThrowsError(try WorkflowDraft.Step(kind: .scriptFile, value: "a.sh").validate(local: true))
    }

    private func original(_ name: String = "Desk") throws -> PluginManifest {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try PluginManifest.read(from: root.appendingPathComponent("Shared/Plugins/\(name).plugin.json"))
    }

    func testUniqueReadyToInstallTemplates() throws {
        let draft = WorkflowDraft()
        XCTAssertNil(draft.problem)
        XCTAssertNotEqual(draft.file.id, WorkflowDraft().file.id)
        XCTAssertEqual(draft.current.steps.map(\.kind), [.folder, .wait, .terminal])
        XCTAssertEqual(draft.total, 350)
        XCTAssertEqual(try PluginManifest.decode(draft.file.encoded()), draft.file)
    }

    func testMoveDoesNotModifyOriginalAndKeepsReferences() throws {
        let desk = try original()
        var draft = WorkflowDraft(desk)
        XCTAssertEqual(draft.file.id, desk.id)
        XCTAssertEqual(draft.file.revision, desk.revision + 1)
        XCTAssertTrue(draft.move(0, to: 2))
        XCTAssertEqual(draft.current.steps.map(\.kind), [.wait, .terminal, .folder])
        XCTAssertEqual(desk.commands[0].steps[0].kind, .folder)
        XCTAssertEqual(draft.current.id, desk.commands[0].id)
        XCTAssertFalse(draft.move(-1, to: 0))
        XCTAssertFalse(draft.move(3, to: 1))
        XCTAssertFalse(draft.move(1, to: 1))
        XCTAssertTrue(draft.move(2, to: 0))
        XCTAssertEqual(draft.file.commands, desk.commands)
    }

    func testLimitsAndSelectionWhenRemovingLastCommand() {
        var draft = WorkflowDraft()
        for _ in 0..<15 { draft.addCommand() }
        XCTAssertEqual(draft.file.commands.count, 12)
        XCTAssertEqual(draft.selected, 11)
        XCTAssertEqual(Set(draft.file.commands.map(\.id)).count, 12)
        for _ in 0..<34 { draft.addStep(.browser) }
        XCTAssertEqual(draft.current.steps.count, 32)
        XCTAssertNil(draft.problem)
        for _ in 0..<34 { draft.removeStep(0) }
        XCTAssertEqual(draft.current.steps.count, 1)
        for _ in 0..<15 { draft.removeCommand() }
        XCTAssertEqual(draft.file.commands.count, 1)
        XCTAssertEqual(draft.selected, 0)
        draft.select(9)
        XCTAssertEqual(draft.selected, 0)
    }

    func testSourceSwitchPreservesSelectionAndBadInputLeavesDraftUntouched() throws {
        var draft = WorkflowDraft(try original("Developer"))
        draft.select(1)
        draft.current.name = "工作入口"
        let before = draft.file
        XCTAssertThrowsError(try draft.apply(source: "{}"))
        XCTAssertEqual(before, draft.file)
        try draft.apply(source: String(decoding: before.encoded(), as: UTF8.self))
        XCTAssertEqual(draft.selected, 1)
        XCTAssertEqual(draft.current.name, "工作入口")
        try draft.apply(source: PluginManifest.template)
        XCTAssertEqual(draft.selected, 0)
        XCTAssertNil(draft.problem)
    }

    func testInlineValidationIncludesActionAndStep() throws {
        var draft = WorkflowDraft()
        draft.addCommand()
        draft.addStep(.website)
        XCTAssertTrue(draft.problem?.contains("动作 2 · 第 2 步") == true)
        draft.current.steps[1].value = "https://example.org"
        XCTAssertNil(draft.problem)
        draft.addStep(.wait)
        XCTAssertTrue(draft.problem?.contains("最后一步") == true)
        draft.current.steps[2].value = "30000"
        draft.addStep(.wait)
        draft.current.steps[3].value = "30000"
        for _ in 0..<3 { draft.current.steps.append(.init(kind: .wait, value: "20001")) }
        draft.addStep(.browser)
        XCTAssertTrue(draft.problem?.contains("累计等待") == true)
        draft.current.steps[3].value = "29997"
        XCTAssertEqual(draft.total, 120000)
        XCTAssertNil(draft.problem)
        draft.current.steps[3].value = "030"
        XCTAssertTrue(draft.problem?.contains("第 4 步") == true)
        draft.current.name = "  "
        XCTAssertTrue(draft.problem?.contains("动作名称") == true)
    }

    func testParameterResetAndFolderPreservation() {
        XCTAssertEqual(WorkflowDraft.make(.terminal, previous: "~/Desktop").value, "~/Desktop")
        XCTAssertEqual(WorkflowDraft.make(.folder, previous: "https://example.org").value, "~/Downloads")
        XCTAssertEqual(WorkflowDraft.make(.browser, previous: "editor").value, "")
        XCTAssertEqual(WorkflowDraft.make(.application, previous: "https://example.org").value, "editor")
    }

    func testTemporaryApplicationRequiresSelectionAndNeverExportsPath() throws {
        let draft = WorkflowDraft(try original("Developer"))
        let app = URL(fileURLWithPath: "/Applications/Sample.app")
        XCTAssertThrowsError(try draft.trialStep(0, app: nil, exists: { _ in true }))
        XCTAssertThrowsError(try draft.trialStep(0, app: app, exists: { _ in false }))
        XCTAssertEqual(try draft.trialStep(0, app: app, exists: { _ in true }), .open(.application, app.path))
        XCTAssertFalse(try String(decoding: draft.file.encoded(), as: UTF8.self).contains(app.path))
        XCTAssertEqual(try draft.trialStep(1, app: nil, exists: { _ in false }), .delay(500))
        XCTAssertThrowsError(try draft.trialStep(8, app: nil, exists: { _ in true }))
    }

    @MainActor
    func testTrialExecutesOnlyConfirmedStepAndKeepsErrorPosition() async throws {
        let draft = WorkflowDraft()
        let operation = try draft.trialStep(2, app: nil, exists: { _ in false })
        let library = PluginLibrary(defaults: nil)
        var opened: [ActionKind] = []
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            library.trial(operation, index: 2, open: { action in
                opened.append(action.kind)
                throw CocoaError(.fileReadUnknown)
            }, completion: { continuation.resume(returning: $0) })
        }
        XCTAssertEqual(opened, [.terminal])
        XCTAssertNil(library.running)
        guard case .failure(let error) = result, case .failed(let number, _) = error as? PluginManifest.Issue else {
            return XCTFail("Expected the step's original index")
        }
        XCTAssertEqual(number, 3)
    }

    @MainActor
    func testTrialCannotOverlapAndCanBeCancelled() async {
        let library = PluginLibrary(defaults: nil)
        let result: Result<Void, Error> = await withCheckedContinuation { continuation in
            library.trial(.delay(3000), index: 0, open: { _ in XCTFail() }) { continuation.resume(returning: $0) }
            library.trial(.open(.browser, ""), index: 0, open: { _ in XCTFail() }) { response in
                guard case .failure(let error) = response else { return XCTFail() }
                XCTAssertEqual(error as? PluginManifest.Issue, .busy)
            }
            library.cancel()
        }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(library.running)
    }
}
