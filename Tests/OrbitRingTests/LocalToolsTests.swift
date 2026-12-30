import XCTest
@testable import OrbitRing

final class LocalToolsTests: XCTestCase {
    func testPreflightOrder() throws {
        XCTAssertEqual(try SceneCheck.order(for: [0,-2,500,0]), [1,3,4])
        XCTAssertEqual(try SceneCheck.order(for: [-1,0,-2,-1]), [-1,-4])
        for bad in [[-2], [-3], [30001], [30000,30000,30000,30000,1,0]] {
            XCTAssertThrowsError(try SceneCheck.order(for: bad))
        }
        #if canImport(OrbitCore)
        print("Shared preflight enabled", CoreConfig.supportsPlan)
        #endif
    }

    func testDraftsAndExamples() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/LocalDrafts.json")
        for row in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url)) {
            if row[1].isEmpty { XCTAssertThrowsError(try SceneTools.draft(row[0])); continue }
            let recipe = try SceneTools.draft(row[0])
            XCTAssertEqual(recipe.steps.map { $0.kind.rawValue + "=" + $0.value }.joined(separator: ","), row[1])
            XCTAssertEqual(recipe.text, "")
        }
        XCTAssertEqual(SceneTools.examples.count, 10)
        for example in SceneRecipe.templates + SceneTools.examples {
            XCTAssertTrue(SceneTools.guidance(example).contains("不会执行"))
            XCTAssertEqual(try SceneRecipe.decode(example.encoded()), example)
        }
    }

    func testTimingIsOptInAndBounded() {
        let timing = GestureTiming()
        timing.add(0, 30)
        XCTAssertTrue(timing.summary.isEmpty)
        timing.enabled = true
        for i in 1...300 { timing.add(0, Double(i)) }
        XCTAssertTrue(timing.summary.contains("256 次 · P50 172.00 / P95 288.00"))
        timing.clear()
        XCTAssertTrue(timing.summary.isEmpty)
    }

    func testWakeLatencyPairsEachPressWithOnlyItsFirstDraw() {
        var ms = 0.0
        var reads = 0
        let timing = GestureTiming { reads += 1; return ms }
        timing.arm()
        timing.trigger(direct: false)
        XCTAssertEqual(timing.creatingPanel { 7 }, 7)
        timing.orderingPanel {}
        timing.firstDraw()
        XCTAssertEqual(reads, 0)

        timing.enabled = true
        // Both visible gestures take 270 ms. The slowest hold and the
        // slowest drawing pass belong to different gestures.
        for hold in [260.0, 240.0] {
            let start = ms
            timing.arm()
            ms = start + hold
            timing.trigger(direct: false)
            ms = start + 270
            timing.firstDraw()
            ms += 120
            timing.firstDraw()
        }
        timing.arm()
        ms += 60
        timing.trigger(direct: true)
        timing.firstDraw()
        XCTAssertTrue(timing.summary.contains("按下至触发 · 3 次"))
        XCTAssertTrue(timing.summary.contains("触发至开始绘制 · 2 次 · P50 10.00 / P95 30.00"))
        XCTAssertTrue(timing.summary.contains("唤起总耗时（含长按） · 2 次 · P50 270.00 / P95 270.00"))

        timing.arm()
        timing.trigger(direct: false)
        timing.clear()
        timing.firstDraw()
        XCTAssertTrue(timing.summary.isEmpty)
        timing.arm()
        timing.enabled = false
        timing.enabled = true
        timing.trigger(direct: false)
        timing.firstDraw()
        XCTAssertTrue(timing.summary.isEmpty)
    }

    func testSlowestWakeUsesOnePresentationAndRollsOffAfter256Draws() {
        var ms = 0.0
        let timing = GestureTiming { ms }
        timing.enabled = true
        func wake(_ hold: Double, create: Double? = nil, order: Double) {
            timing.arm()
            ms += hold
            timing.trigger(direct: false)
            if let create { timing.creatingPanel { ms += create } }
            timing.orderingPanel { ms += order }
            ms += 4
            timing.firstDraw()
            timing.firstDraw()
        }
        wake(262, create: 53, order: 2)
        wake(265, order: 20)
        XCTAssertTrue(timing.summary.contains("最慢唤起 321.00 ms · 触发前 262.00 ms · 建窗 53.00 ms · 显示调用 2.00 ms"))
        for _ in 0..<254 { wake(260, order: 1) }
        XCTAssertTrue(timing.summary.contains("最慢唤起 321.00 ms"))
        wake(260, order: 1)
        XCTAssertTrue(timing.summary.contains("最慢唤起 289.00 ms · 触发前 265.00 ms · 复用空面板 · 显示调用 20.00 ms"))
        timing.clear()
        XCTAssertTrue(timing.summary.isEmpty)
    }

    func testDrawingInsideWindowOrderingAndCancelledAttempt() {
        var ms = 0.0
        let timing = GestureTiming { ms }
        timing.enabled = true
        timing.arm()
        ms = 200
        timing.trigger(direct: false)
        timing.orderingPanel {
            ms += 6
            timing.firstDraw()
            ms += 40
        }
        XCTAssertTrue(timing.summary.contains("最慢唤起 206.00 ms · 触发前 200.00 ms · 复用空面板 · 显示调用 6.00 ms"))
        timing.arm()
        ms += 300
        timing.trigger(direct: false)
        timing.orderingPanel { timing.clear() }
        timing.firstDraw()
        XCTAssertTrue(timing.summary.isEmpty)
    }

    func testBoundaryPractice() throws {
        for n in 3...8 {
            for i in 0..<n {
                let angle = 2 * Double.pi * Double(i) / Double(n)
                let edge = angle + .pi / Double(n)
                XCTAssertEqual(GesturePractice.margin(dx: sin(angle), dy: -cos(angle), count: n), 180 / Double(n), accuracy: 0.00001)
                XCTAssertEqual(GesturePractice.margin(dx: sin(edge), dy: -cos(edge), count: n), 0, accuracy: 0.00001)
            }
        }
        XCTAssertFalse(GesturePractice.blocks(0, margin: 0))
        XCTAssertFalse(GesturePractice.blocks(99, margin: 0))
        var practice = GesturePractice()
        practice.record(hit: true, margin: 3)
        practice.record(hit: false, margin: 1)
        practice.record(hit: false, margin: 5)
        XCTAssertEqual(practice.saved, [0,1,1,2])
        XCTAssertEqual(practice.lost, [0,0,1,1])
        var config = Configuration()
        config.boundaryDegrees = 4
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config)).boundaryDegrees, 4)
        XCTAssertFalse(String(decoding: try ProfileArchive.encode(config.profiles[0], crossPlatform: true), as: UTF8.self).contains("boundaryDegrees"))
    }

    @MainActor
    func testWorkspacePack() throws {
        var plugin = WorkflowDraft.workspace(directory: URL(fileURLWithPath: "/private/secret-path/演示"), app: "/private/secret-editor.app").entry
        plugin.enabled = true
        let actions = plugin.manifest.commands.map { RingAction(kind: .plugin, name: $0.name, target: plugin.id + "/" + $0.id) }
        let source = WheelProfile(name: "项目", actions: actions)
        let data = try ScenePack.export(source, config: Configuration(), plugins: [plugin])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("secret-") || text.contains(plugin.id))
        let model = AppModel(config: Configuration(), persists: false)
        let before = model.config
        func verify(_ bytes: Data) throws {
            let draft = try ScenePack.preview(bytes, config: before)
            let entry = try XCTUnwrap(draft.workflows.first)
            XCTAssertEqual(draft.workflows.count, 1)
            XCTAssertEqual(entry.manifest.commands.map(\.steps), plugin.manifest.commands.map(\.steps))
            XCTAssertFalse(entry.enabled)
            XCTAssertTrue(entry.bindings.isEmpty)
            XCTAssertNil(entry.project)
            XCTAssertEqual(draft.wheel.actions.map(\.target), entry.manifest.commands.map { entry.id + "/" + $0.id })
            try model.importPack(draft, before: before, applyTheme: false)
            XCTAssertEqual(model.plugins.installed, [entry])
            try model.undoImport(XCTUnwrap(model.recentImport))
            XCTAssertEqual(model.config, before)
            XCTAssertTrue(model.plugins.installed.isEmpty)
        }
        try verify(data)
        var pack = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var commands = try XCTUnwrap(pack["projects"] as? [[String: Any]])
        commands[0]["steps"] = [["kind": "projectApp", "value": "editor"], ["kind": "script", "value": "unsafe"]]
        pack["projects"] = commands
        let unsafe = try JSONSerialization.data(withJSONObject: pack)
        XCTAssertThrowsError(try ScenePack.preview(unsafe, config: before))
        if let path = ProcessInfo.processInfo.environment["ORBITRING_PACK_TEST_DIR"] {
            let dir = URL(fileURLWithPath: path)
            try data.write(to: dir.appendingPathComponent("project-mac.json"))
            let returned = dir.appendingPathComponent("project-win.json")
            if FileManager.default.fileExists(atPath: returned.path) {
                try verify(Data(contentsOf: returned))
                print("Validated project-win.json")
            }
        }
    }
}
