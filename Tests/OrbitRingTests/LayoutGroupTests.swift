import AppKit
import XCTest
@testable import OrbitRing

final class LayoutGroupTests: XCTestCase {
    @MainActor func testOnlyAutomaticLayoutsObserveLaunchesAndNeverRegisterTwice() throws {
        let suite = "Vekori.LayoutWatcher.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = NotificationCenter()
        let layouts = LayoutLibrary(defaults: defaults, center: center)
        var checks = 0
        func start() {
            layouts.start(enabled: { checks += 1; return false }, notice: { _ in XCTFail() })
        }
        func launch() { center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil) }
        var group = LayoutGroup(name: "测试", slots: [LayoutSlot(path: "/Demo.app")])
        start()
        launch()
        try layouts.save(group)
        launch()
        XCTAssertEqual(checks, 0)
        group.automatic = true
        try layouts.save(group)
        try layouts.save(group)
        launch()
        XCTAssertEqual(checks, 1)
        layouts.stop()
        launch()
        XCTAssertEqual(checks, 1)
        start()
        start()
        launch()
        XCTAssertEqual(checks, 2)
        group.automatic = false
        try layouts.save(group)
        launch()
        XCTAssertEqual(checks, 2)
        layouts.stop()
    }

    func testReturnAndFillDecisions() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/ProjectWindows.json")
        let rows = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        for command in ProjectCommand.allCases {
            for row in rows {
                let state = try XCTUnwrap(ProjectCommand.State(rawValue: row[0]))
                XCTAssertEqual(command.decision(state).rawValue, row[command.fill ? 2 : 1])
            }
        }
        XCTAssertEqual(ProjectCommand.observed(alive: true, verified: true, unchangedOthers: false), .ready)
        XCTAssertEqual(ProjectCommand.observed(alive: true, verified: false, unchangedOthers: true), .uncertain)
        XCTAssertEqual(ProjectCommand.observed(alive: false, verified: false, unchangedOthers: false), .uncertain)
        XCTAssertEqual(ProjectCommand.observed(alive: false, verified: false, unchangedOthers: true), .closed)
    }

    func testSessionActionsAreLocalAndRoundTrip() throws {
        let id = UUID()
        let items = try ProjectCommand.allCases.map { command in
            let target = command.target(id)
            let parsed = try XCTUnwrap(ProjectCommand.parse(target))
            XCTAssertEqual(parsed.0, command)
            XCTAssertEqual(parsed.1, id)
            let item = RingAction(kind: .layoutRef, name: command.title, target: target)
            XCTAssertNil(item.validationMessage)
            return item
        }
        for bad in ["backEditor", "fillTerminal:invalid", "launch:" + id.uuidString, items[0].target + ":x"] {
            XCTAssertNotNil(RingAction(kind: .layoutRef, target: bad).validationMessage)
        }
        let profile = WheelProfile(name: "项目窗口", actions: items)
        XCTAssertTrue(profile.isValid)
        let local = try JSONDecoder().decode(WheelProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(local.actions.map(\.target), items.map(\.target))
        for portable in [true, false] {
            let data = try ProfileArchive.encode(profile, crossPlatform: portable)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(id.uuidString))
            let copy = try ProfileArchive.decode(data, existing: [])
            XCTAssertTrue(copy.actions.allSatisfy { $0.kind == .unassigned })
        }
    }

    func testSharedTitleRules() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/LayoutTitles.json")
        let rows = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        for row in rows { XCTAssertEqual(LayoutTitle.matches(row[0], row[1]), row[2] == "1", row[0]) }
        XCTAssertTrue(LayoutTitle.matches("任意窗口", nil))
    }

    func testWorkspaceLinkPinsDirectoryAndEditor() throws {
        var draft = WorkflowDraft.workspace(directory: URL(fileURLWithPath: "/tmp/demo-b"), app: "/Applications/Code.app")
        let link = try XCTUnwrap(LayoutWorkspace(draft))
        let slot = LayoutSlot(path: link.editor, titleRule: link.projectName)
        var group = LayoutGroup(name: "开发", slots: [slot], workspace: link)
        try group.validate()
        XCTAssertEqual(try JSONDecoder().decode(LayoutGroup.self, from: JSONEncoder().encode(group)), group)
        XCTAssertTrue(group.linked(to: draft))
        group.slots[0].titleRule = nil
        XCTAssertThrowsError(try group.validate())
        group.slots[0].titleRule = " "
        XCTAssertThrowsError(try group.validate())
        draft.select(1)
        XCTAssertFalse(group.linked(to: draft))
        draft.select(0)
        draft.project = "/tmp/demo-a"
        XCTAssertFalse(group.linked(to: draft))
        draft.project = link.directory
        draft.bindings["editor"] = "/Applications/Cursor.app"
        XCTAssertFalse(group.linked(to: draft))
    }

    @MainActor
    func testWorkspaceCompletionRequiresFullExecution() async throws {
        var draft = WorkflowDraft()
        draft.current.steps = [.init(kind: .folder, value: "~")]
        var count = 0, opens = 0
        for (only, check) in [(nil as Int?, true), (0, false), (nil, false)] {
            _ = try await WorkflowExecution.run(draft, only: only, app: nil, check: check, open: { _ in opens += 1 },
                onCompleted: { count += 1 }, progress: { _ in })
            XCTAssertEqual(count, only == nil && !check ? 1 : 0)
        }
        XCTAssertEqual(opens, 2)
        var rule = LocalStep()
        rule.failure = 1
        draft.current.steps[0].rule = rule
        _ = try await WorkflowExecution.run(draft, only: nil, app: nil, check: false,
            open: { _ in throw LayoutFailure("模拟失败") }, onCompleted: { count += 1 }, progress: { _ in })
        XCTAssertEqual(count, 1, "跳过失败步骤时不能联动布局")
    }

    func testSharedLayoutRegionsAndCapture() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared/Fixtures/LayoutRegions.json")
        let cases = try JSONDecoder().decode([[Int]].self, from: Data(contentsOf: file))
        for row in cases {
            let area = CGRect(x: row[0], y: row[1], width: row[2], height: row[3])
            let item = LayoutSlot(path: "/Applications/Example.app", screen: "A", placement: nil,
                                  x: row[4], y: row[5], width: row[6], height: row[7])
            let frame = CGRect(x: row[8], y: row[9], width: row[10], height: row[11])
            XCTAssertTrue(item.valid)
            XCTAssertEqual(item.rect(in: area), frame)
            var saved = item
            saved.placement = .maximize
            try saved.record(frame, in: area, screenID: "A")
            XCTAssertEqual(saved.rect(in: area), frame)
            XCTAssertEqual([saved.x, saved.y, saved.width, saved.height], [item.x, item.y, item.width, item.height])
            XCTAssertNil(saved.placement)
            XCTAssertEqual(saved.screen, item.screen)
            for (left, right) in [(WindowPlacement.leftThird, WindowPlacement.rightTwoThirds), (.leftTwoThirds, .rightThird)] {
                let a = WindowDesktop.tile(left, window: area, in: area)
                let b = WindowDesktop.tile(right, window: area, in: area)
                XCTAssertEqual(a.maxX, b.minX)
                XCTAssertEqual(a.union(b), area)
            }
        }
    }

    func testRecordedLayoutPreservesEdgesUntilEdited() throws {
        let area = CGRect(x: -1470, y: 25, width: 1470, height: 900)
        let frame = CGRect(x: -490, y: 25, width: 490, height: 900)
        var slot = LayoutSlot(path: "/Applications/Example.app")
        try slot.record(frame, in: area, screenID: "A")
        var copy = try JSONDecoder().decode(LayoutSlot.self, from: JSONEncoder().encode(slot))
        XCTAssertEqual(copy.rect(in: area), frame)
        XCTAssertEqual(copy.rect(in: CGRect(x: 10, y: -800, width: 1000, height: 800)),
                       CGRect(x: 677, y: -800, width: 333, height: 800))
        copy.width = 30
        XCTAssertNil(copy.recorded)
        XCTAssertEqual(copy.rect(in: area).width, 441)
        slot.placement = .left
        XCTAssertNil(slot.recorded)
        XCTAssertThrowsError(try slot.record(.zero, in: .zero, screenID: "A"))
    }

    func testLocalRulesRejectOverflowsAndAmbiguity() throws {
        let slot = LayoutSlot(path: "/Applications/App.app", placement: nil)
        var group = LayoutGroup(name: "开发", slots: [slot], launch: true, automatic: true)
        try group.validate()
        XCTAssertEqual(try JSONDecoder().decode(LayoutGroup.self, from: JSONEncoder().encode(group)), group)
        group.slots.append(slot)
        XCTAssertThrowsError(try group.validate())
        group.slots = [slot]
        group.slots[0].x = 51
        XCTAssertThrowsError(try group.validate())
        group.slots[0].x = Int.max
        XCTAssertThrowsError(try group.validate())
        group.slots[0] = slot
        group.slots[0].height = 0
        XCTAssertThrowsError(try group.validate())
        group.slots[0].placement = .minimize
        XCTAssertThrowsError(try group.validate())
        group.slots[0] = slot
        group.timeout = 0
        XCTAssertThrowsError(try group.validate())
    }

    func testRatioSharingDoesNotCarryLocalLayoutCommands() throws {
        let id = UUID().uuidString
        let thirds = WindowPlacement.allCases.filter(\.isThird)
        var items = thirds.map { RingAction(kind: .window, placement: $0) }
        items.append(RingAction(kind: .layoutRef, name: "开发", target: id))
        items.append(RingAction(kind: .layoutRef, target: "undo"))
        let profile = WheelProfile(name: "桌面", actions: items)
        XCTAssertTrue(profile.isValid)
        for portable in [true, false] {
            let data = try ProfileArchive.encode(profile, crossPlatform: portable)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(id))
            let copy = try ProfileArchive.decode(data, existing: [])
            XCTAssertEqual(copy.actions.compactMap(\.placement), thirds)
            XCTAssertEqual(copy.actions.suffix(2).map(\.kind), [.unassigned, .unassigned])
        }
    }
}
