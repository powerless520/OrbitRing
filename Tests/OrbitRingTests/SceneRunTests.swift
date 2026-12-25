import Foundation
import XCTest
@testable import OrbitRing

final class SceneRunTests: XCTestCase {
    private let unavailable = "example.OrbitRing.MissingTerminal"

    private var sample: SavedScene {
        var scene = SavedScene(recipe: SceneRecipe(name: "开发", steps: [
            .init(kind: .website, value: "https://example.org/"),
            .init(kind: .terminal, value: "~")
        ], text: "请检查修改"))
        scene.copyText = true
        return scene
    }

    @MainActor
    func testCollectsEveryFailureWithoutPartialPlan() async throws {
        var scene = sample
        scene.recipe.steps += [.init(kind: .application, value: "editor"), .init(kind: .wait, value: "3000"),
                               .init(kind: .application, value: "editor")]
        let report = try await SceneCheck.inspect(scene, terminalID: unavailable)
        XCTAssertNil(report.plan)
        XCTAssertEqual(report.issues, [2: .terminal, 3: .application("editor"), 5: .application("editor")])
        XCTAssertTrue(report.summary.contains("2、3、5"))
    }

    @MainActor
    func testRecheckBeforeOpeningAndCopyOnlyAfterSuccess() async throws {
        let library = PluginLibrary(defaults: nil)
        var opened: [RingAction] = []
        var copies: [String] = []
        var shown = 0
        func run(_ dry: Bool, terminal: String) async {
            let task = library.startScene(sample, checkOnly: dry, terminalID: terminal, open: { opened.append($0) },
                                          copy: { copies.append($0); return true }, showIssues: { shown += 1 },
                                          onError: { XCTFail($0) })
            await task?.value
            XCTAssertNil(library.running)
        }
        await run(true, terminal: TerminalApp.systemID)
        XCTAssertEqual(library.sceneStatus?.issues, [:])
        await run(false, terminal: unavailable)
        XCTAssertEqual(shown, 1)
        XCTAssertEqual(library.sceneStatus?.issues, [2: .terminal])
        XCTAssertTrue(opened.isEmpty)
        XCTAssertTrue(copies.isEmpty)
        await run(false, terminal: TerminalApp.systemID)
        XCTAssertEqual(opened.map(\.kind), [.website, .terminal])
        XCTAssertEqual(opened.last?.terminalID, TerminalApp.systemID)
        XCTAssertEqual(copies, [sample.recipe.text])
    }

    @MainActor
    func testCancellationAndSecondTriggerCannotAdvanceOrCopy() async {
        let library = PluginLibrary(defaults: nil)
        var steps: [Int] = []
        var busy = false
        let task = library.startScene(sample, checkOnly: false, terminalID: TerminalApp.systemID, open: { _ in
            steps.append(library.sceneStatus?.step ?? 0)
            library.cancel()
        }, copy: { _ in XCTFail("Cancelled scene copied"); return false },
        showIssues: { XCTFail() }, onError: { XCTFail($0) })
        let overlapping = library.startScene(sample, checkOnly: true, terminalID: TerminalApp.systemID,
                                             open: { _ in XCTFail() }, copy: { _ in false },
                                             showIssues: { XCTFail() }, onError: { _ in busy = true })
        XCTAssertNil(overlapping)
        XCTAssertTrue(busy)
        await task?.value
        XCTAssertEqual(steps, [1])
        XCTAssertNil(library.running)
        XCTAssertTrue(library.sceneStatus?.message.contains("停止") == true)
    }
}
