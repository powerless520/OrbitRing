import XCTest
@testable import OrbitRing

final class WorkspaceTests: XCTestCase {
    func testLegacySettingsMigrateWithoutChangingUserData() throws {
        let suite = "migration-\(UUID())"
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        var oldActions = RingAction.defaults
        oldActions[0] = RingAction(kind: .website, name: "文档", target: "https://example.org")
        let old: [String: Any] = [
            "actions": try JSONSerialization.jsonObject(with: JSONEncoder().encode(oldActions)),
            "trigger": "control", "delay": 0.34, "size": 380, "tint": "blue",
            "sound": false, "theme": "tactile", "volume": 0.33, "enabled": false
        ]
        let original = try JSONSerialization.data(withJSONObject: old)
        storage.set(original, forKey: "orbit.configuration.v1")
        var migrated = Configuration.load(from: storage)
        XCTAssertEqual(migrated.actions, oldActions)
        XCTAssertFalse(migrated.enabled)
        XCTAssertFalse(migrated.sound)
        XCTAssertEqual(migrated.trigger, .control)
        XCTAssertFalse(migrated.quickFlick)
        migrated.profiles.append(WheelProfile(name: "开发", actions: Preset.developer.items(copying: .original())))
        migrated.rules = [AppRule(id: "dev.test", name: "测试", profileID: migrated.profiles[1].id)]
        migrated.quickFlick = true
        migrated.haptics = true
        migrated.save(to: storage)
        XCTAssertEqual(Configuration.load(from: storage), migrated)
        XCTAssertEqual(storage.data(forKey: "orbit.configuration.v1"), original)
    }

    func testRoutingExclusionAndRemovingProfiles() {
        var config = Configuration()
        let profile = WheelProfile(name: "开发", actions: Preset.developer.items(copying: .original()))
        config.profiles.append(profile)
        config.rules = [AppRule(id: "dev", name: "IDE", profileID: profile.id),
                        AppRule(id: "disabled", name: "游戏", profileID: nil)]
        XCTAssertEqual(config.profile(for: "dev"), profile)
        XCTAssertNil(config.profile(for: "disabled"))
        XCTAssertEqual(config.profile(for: "other")?.id, config.defaultID)
        config.removeProfile(config.defaultID)
        XCTAssertEqual(config.profiles.count, 2)
        config.removeProfile(profile.id)
        XCTAssertEqual(config.profile(for: "dev")?.id, config.defaultID)
        XCTAssertEqual(config.rules.count, 1)
        XCTAssertNil(config.profile(for: "disabled"))
    }

    func testInvalidDepthAndIndependentCopies() {
        var profile = WheelProfile(name: "开发", actions: Preset.developer.items(copying: .original()))
        let copy = Preset.copy.items(copying: profile)
        XCTAssertTrue(profile.isValid)
        XCTAssertNotEqual(copy[1].id, profile.actions[1].id)
        XCTAssertNotEqual(copy[1].children?[0].id, profile.actions[1].children?[0].id)
        profile.actions[1].children?[0] = RingAction(kind: .group)
        XCTAssertFalse(profile.isValid)
        profile.actions[1].children = []
        XCTAssertFalse(profile.isValid)
    }

    func testDropValidation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("notes.txt")
        try Data().write(to: file)
        XCTAssertEqual(RingAction.fromDrop(url)?.kind, .folder)
        XCTAssertEqual(RingAction.fromDrop(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))?.kind, .application)
        XCTAssertNil(RingAction.fromDrop(file))
        XCTAssertNil(RingAction.fromDrop(URL(string: "https://example.org")!))
    }

    @MainActor
    func testWheelEditHistoryAndDeepCopies() async throws {
        var config = Configuration()
        config.sound = false
        let model = AppModel(config: config, persists: false)
        model.addProfile(name: "开发", preset: .developer)
        model.selected = 1
        let original = model.items[1]
        model.swap(0, 0)
        XCTAssertFalse(model.canUndoEdit)
        model.duplicateAction()
        XCTAssertEqual(model.selected, 2)
        let copy = model.items[2]
        XCTAssertNotEqual(original.id, copy.id)
        let children = try XCTUnwrap(copy.children)
        let source = try XCTUnwrap(original.children)
        XCTAssertEqual(children.map(\.target), source.map(\.target))
        XCTAssertTrue(Set(children.map(\.id)).isDisjoint(with: source.map(\.id)))
        model.enterGroup()
        for text in ["A", "AB", "ABC"] { model.items[0].name = text }
        XCTAssertEqual(model.editingProfile.actions[1], original)
        model.swap(0, 3)
        XCTAssertEqual(model.selected, 3)
        model.bind(AppRule(id: "example", name: "编辑", profileID: nil))
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.items[0].name, "ABC")
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.items, children)
        model.restoreEdit(redo: false)
        XCTAssertNil(model.parent)
        XCTAssertEqual(model.selected, 1)
        XCTAssertEqual(model.items.count, 5)
        XCTAssertFalse(model.canUndoEdit)
        model.restoreEdit(redo: true)
        XCTAssertEqual(model.parentID, copy.id)
        XCTAssertEqual(model.items, children)
        XCTAssertEqual(model.config.rules.count, 1)
        model.duplicateAction()
        XCTAssertFalse(model.canRedoEdit)
        for _ in 0..<8 { model.duplicateAction() }
        XCTAssertEqual(model.items.count, 8)
        model.removeAction()
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.items.count, 8)
        XCTAssertEqual(model.selected, 4)
        model.edit(config.defaultID)
        XCTAssertFalse(model.canUndoEdit)
        XCTAssertFalse(model.canRedoEdit)
        XCTAssertEqual(model.items, config.profiles[config.defaultIndex].actions)
    }

    @MainActor
    func testHistoryLimitAndPluginInvalidation() async {
        let model = AppModel(config: Configuration(), persists: false)
        for n in 0..<40 {
            model.endTyping()
            model.items[0].name = String(n)
        }
        for _ in 0..<40 { model.restoreEdit(redo: false) }
        XCTAssertFalse(model.canUndoEdit)
        XCTAssertEqual(model.items[0].name, "7")
        XCTAssertTrue(model.canRedoEdit)
        model.uninstallPlugin("test.sample")
        XCTAssertFalse(model.canRedoEdit)
        model.selected = model.items.count - 1
        let last = model.selected
        model.removeAction()
        XCTAssertEqual(model.selected, last - 1)
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.selected, last)
        model.clearWheelHistory()
        XCTAssertFalse(model.canRedoEdit)
    }

    func testEditingAndSwitchingProfiles() async {
        await MainActor.run {
            var config = Configuration()
            config.sound = false
            let model = AppModel(config: config, persists: false)
            model.addProfile(name: "开发", preset: .developer)
            model.selected = 1
            model.enterGroup()
            XCTAssertEqual(model.items.count, 4)
            model.swap(0, 2)
            XCTAssertEqual(model.items[2].name, "下载")
            model.appendAction()
            XCTAssertEqual(model.items.count, 5)
            model.removeAction()
            XCTAssertEqual(model.items.count, 4)
            model.exitGroup()
            XCTAssertEqual(model.selected, 1)
            XCTAssertEqual(model.items[1].children?[2].name, "下载")
            model.bind(AppRule(id: "dev", name: "编辑", profileID: nil))
            model.bind(AppRule(id: "dev", name: "编辑", profileID: model.editingID))
            XCTAssertEqual(model.config.rules.count, 1)
            model.deleteProfile()
            XCTAssertEqual(model.config, config)
        }
    }
}

final class WheelGestureTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
    private let center = CGPoint(x: 600, y: 450)

    private func point(_ angle: Double, radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y - radius * sin(angle))
    }

    func testFlickThresholds() {
        let flick = Flick(start: center, time: 5)
        let fast = point(1, radius: 115)
        XCTAssertTrue(flick.qualifies(at: fast, time: 5.13, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: fast, time: 5.01, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: fast, time: 5.7, size: 330, screen: screen))
        XCTAssertFalse(flick.qualifies(at: point(2, radius: 60), time: 5.13, size: 330, screen: screen))
        XCTAssertFalse(Flick(start: .zero, time: 5).qualifies(at: fast, time: 5.13, size: 330, screen: screen))
    }

    func testEveryParentAndOuterDirection() {
        for rootCount in Configuration.capacity {
            for parent in 0..<rootCount {
                for childCount in Configuration.capacity {
                    var items = (0..<rootCount).map { _ in RingAction(kind: .terminal) }
                    items[parent] = RingAction(kind: .group)
                    let children = (0..<childCount).map { RingAction(kind: .folder, name: "Folder \($0)", target: "~") }
                    items[parent].children = children
                    var wheel = WheelGesture(items: items, size: 330, origin: center, frame: screen, preview: false)
                    let angle = RingGeometry.angle(parent, count: rootCount)
                    let inner = point(angle, radius: 105)
                    wheel.track(inner, time: 1)
                    XCTAssertNil(wheel.selection)
                    wheel.track(inner, time: 1.20)
                    XCTAssertNil(wheel.aim.branch)
                    wheel.track(inner, time: 1.26)
                    XCTAssertEqual(wheel.aim.branch, parent)
                    XCTAssertNil(wheel.selection)
                    for child in 0..<childCount {
                        let direction = angle + 2 * .pi * Double(child) / Double(childCount)
                        wheel.track(point(direction, radius: 210), time: 2)
                        XCTAssertEqual(wheel.selection, children[child])
                    }
                    wheel.track(center, time: 3)
                    XCTAssertEqual(wheel.aim, .init())
                    XCTAssertNil(wheel.selection)
                }
            }
        }
    }

    func testSwitchingBeforeDwellCancelsBranch() {
        let items = Preset.developer.items(copying: .original())
        var wheel = WheelGesture(items: items, size: 330, origin: center, frame: screen, preview: true)
        wheel.track(point(-.pi/6, radius: 120), time: 0)
        wheel.track(point(-.pi/2, radius: 120), time: 0.1)
        wheel.track(point(-.pi/2, radius: 120), time: 1)
        XCTAssertNil(wheel.aim.branch)
        XCTAssertEqual(wheel.selection?.kind, .captureClipboard)
        wheel.track(point(-.pi/2, radius: 290), time: 2)
        XCTAssertNil(wheel.selection)
    }
}
