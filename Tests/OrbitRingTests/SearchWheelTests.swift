import AppKit
import XCTest
@testable import OrbitRing

final class SearchWheelTests: XCTestCase {
    func testEightSectorReleaseAndFlick() throws {
        let items = RingAction.eightDefaults.map { $0.forPresentation(plan: nil, displays: 1) }
        let center = CGPoint(x: 600, y: 480)
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 960)
        let expected: [ActionKind] = [.terminal, .captureClipboard, .browser, .color, .search, .folder, .clipboardHistory, .window]
        for i in items.indices {
            let angle = Double(i) * .pi / 4
            let point = CGPoint(x: center.x + 120 * sin(angle), y: center.y + 120 * cos(angle))
            var wheel = WheelGesture(items: items, size: 330, origin: center, frame: bounds, preview: false)
            XCTAssertEqual(wheel.directSelection(at: point)?.kind, expected[i])
            wheel.trackOnScreen(point, time: 0)
            XCTAssertEqual(wheel.selection?.kind, expected[i])
        }
    }

    @MainActor
    func testDownwardReleaseFlickAndFiveFanTargets() throws {
        let model = AppModel(config: Configuration(), persists: false)
        var received = [SearchScope]()
        model.showSearch = { received.append($0) }
        let actions = model.items.map { $0.forPresentation(plan: nil, displays: 2) }
        XCTAssertEqual(actions.map(\.kind), [.terminal, .captureClipboard, .browser, .search, .group, .group])
        XCTAssertEqual(actions[3].children?.count, 5)
        let origin = CGPoint(x: 600, y: 480)
        let down = CGPoint(x: 600, y: 370)
        var wheel = WheelGesture(items: actions, size: 330, origin: origin,
                                 frame: CGRect(x: 0, y: 0, width: 1200, height: 960), preview: false)
        let direct = try XCTUnwrap(wheel.directSelection(at: down))
        XCTAssertEqual(direct, model.items[3])
        model.run(direct)
        wheel.trackOnScreen(down, time: 0)
        XCTAssertEqual(wheel.selection, direct)
        wheel.trackOnScreen(down, time: 0.26)
        XCTAssertEqual(wheel.aim.branch, 3)
        XCTAssertEqual(wheel.selection, direct)
        let fan = SubmenuFan(parent: 3, roots: 6, count: 5)
        for i in 0..<5 {
            var path = wheel
            let angle = fan.angle(i)
            let end = CGPoint(x: origin.x + 213 * cos(angle), y: origin.y - 213 * sin(angle))
            for step in 1...20 {
                let t = CGFloat(step) / 20
                let p = CGPoint(x: down.x + (end.x - down.x) * t, y: down.y + (end.y - down.y) * t)
                path.trackOnScreen(p, time: 0.26 + t * 0.4, releasing: step == 20)
            }
            let target = try XCTUnwrap(path.selection)
            XCTAssertFalse(target.hasBuiltInMenu)
            model.run(target)
        }
        XCTAssertEqual(received, [.all, .apps, .actions, .files, .favorites, .clips])
        wheel.trackOnScreen(origin, time: 1)
        XCTAssertNil(wheel.selection)
    }

    func testUpgradeMatchesPreviousPresetOnceAndKeepsOriginalEntries() throws {
        let suite = "SearchWheel." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = ConfigurationStore(defaults: prefs)
        var before = Configuration()
        before.actions.remove(at: 3)
        before.actions[0].useMinimalIcon("terminal")
        // Prior launches used different UUIDs for the children and their release actions.
        for i in [3, 4] {
            var group = before.actions[i].duplicate()
            group.id = before.actions[i].id
            before.actions[i] = group
        }
        before.profiles.append(WheelProfile(name: "自定义", actions: before.actions))
        var current = before
        XCTAssertTrue(store.save(current))
        try store.upgradeWheel(&current)
        XCTAssertEqual(current.actions[3].kind, .search)
        XCTAssertEqual(store.read().configuration, current)
        current.actions.remove(at: 3)
        XCTAssertEqual(current, before)
        XCTAssertTrue(store.save(current))
        try store.upgradeWheel(&current)
        XCTAssertEqual(current, before)
    }

    func testWindowMenuUpgradeKeepsIDsAndRespectsLaterRemoval() throws {
        let suite = "WindowMenu." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let store = ConfigurationStore(defaults: prefs)
        var config = Configuration()
        config.actions[5].children?.removeSubrange(3...4)
        let legacy = config.actions[5]
        var custom = config
        custom.actions[5].children?[1].name = "我的右侧"
        XCTAssertFalse(custom.upgradeWindowMenu())
        var beforeSearch = config
        beforeSearch.actions.remove(at: 3)
        XCTAssertTrue(beforeSearch.upgradeWindowMenu())
        XCTAssertTrue(beforeSearch.upgradeSearchSlot())
        prefs.set(true, forKey: "orbit.search.wheelMigrated")
        try store.upgradeWheel(&config)
        XCTAssertEqual(config.actions[5].children?.compactMap(\.placement), RingAction.dailyWindows)
        XCTAssertEqual(config.actions[5].primaryID, legacy.primaryID)
        XCTAssertEqual(store.read().configuration, config)
        config.actions[5].children?.removeSubrange(3...4)
        try store.upgradeWheel(&config)
        XCTAssertEqual(config.actions[5], legacy)
    }

    func testCustomizedLayoutsStayIntact() {
        var previous = Configuration()
        previous.actions.remove(at: 3)
        let edits: [(inout [RingAction]) -> Void] = [
            { $0.swapAt(0, 2) }, { $0[0].target = "~/Desktop" }, { $0[1].name = "我的截图" },
            { $0[3].children?[0].target = "~" }, { $0[4].primaryID = nil },
            { $0[2].kind = .search }, { $0.removeLast() }
        ]
        for edit in edits {
            var config = previous
            edit(&config.actions)
            let original = config
            XCTAssertFalse(config.upgradeSearchSlot())
            XCTAssertEqual(config, original)
        }
    }

    func testScopeAndEditableSearchMenuRoundTrip() throws {
        var profile = WheelProfile.original()
        let menu = RingAction(kind: .search).addingMenu()
        XCTAssertEqual(menu.primaryAction?.kind, .search)
        XCTAssertEqual(menu.children?.count, 6)
        profile.actions[1] = menu
        profile.actions[0] = try XCTUnwrap(menu.children?.first { $0.searchScope == .files })
        XCTAssertFalse(profile.actions[0].forPresentation(plan: nil, displays: 1).hasSubmenu)
        let native = try ProfileArchive.decode(ProfileArchive.encode(profile), existing: [])
        XCTAssertEqual(native.actions[0].searchScope, .files)
        XCTAssertEqual(native.actions[1].primaryAction?.kind, .search)
        XCTAssertEqual(native.actions[1].children?.compactMap(\.searchScope), [.apps, .actions, .files, .favorites, .clips])
        let catalog = SearchItem.catalog(profile: native, scenes: [], plugins: [], favorites: [])
        XCTAssertFalse(catalog.contains { if case .action(let item) = $0.destination { return item.kind == .search }; return false })
        let shared = try ProfileArchive.decode(ProfileArchive.encode(profile, crossPlatform: true), existing: [])
        XCTAssertEqual(shared.actions[0].kind, .search)
        XCTAssertEqual(shared.actions[0].searchScope, .files)
        XCTAssertEqual(shared.actions[0].displayName, "文件搜索")
        XCTAssertEqual(shared.actions[1].children?.map(\.kind), Array(repeating: .search, count: 6))
    }
}
