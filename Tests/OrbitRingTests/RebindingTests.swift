import XCTest
@testable import OrbitRing

final class RebindingTests: XCTestCase {
    func testLocateSearchesPrimaryAndNestedSectorsInOrder() async {
        await MainActor.run {
            var config = Configuration()
            config.actions[1] = RingAction(kind: .unassigned, name: "浏览器")
            config.actions[4] = RingAction(kind: .group)
            config.actions[4].children?[3] = RingAction(kind: .unassigned, name: "编辑器", symbol: "pencil")
            let model = AppModel(config: config, persists: false)
            XCTAssertEqual(model.editingProfile.pending.count, 2)
            model.page = .profiles
            model.locatePending()
            XCTAssertEqual(model.page, .wheel)
            XCTAssertNil(model.parentID)
            XCTAssertEqual(model.selected, 1)
            model.locatePending()
            XCTAssertEqual(model.parentID, config.actions[4].id)
            XCTAssertEqual(model.selected, 3)
            XCTAssertEqual(model.items[model.selected].name, "编辑器")
            model.locatePending()
            XCTAssertNil(model.parentID)
            XCTAssertEqual(model.selected, 1)
            XCTAssertEqual(model.config, config)
        }
    }

    func testRepairPreservesPositionAndCustomPresentationOnly() async {
        await MainActor.run {
            var config = Configuration()
            config.actions[2] = RingAction(kind: .group)
            let missing = RingAction(kind: .unassigned, name: "项目", symbol: "star")
            config.actions[2].children?[2] = missing
            let model = AppModel(config: config, persists: false)
            model.locatePending()
            let path = RingAction(kind: .folder, target: "~/Documents")
            model.applyDrop(AppModel.PendingDrop(old: missing, new: path))
            let repaired = model.items[model.selected]
            XCTAssertEqual(repaired.id, missing.id)
            XCTAssertEqual(repaired.name, "项目")
            XCTAssertEqual(repaired.symbol, "star")
            XCTAssertEqual(repaired.target, "~/Documents")
            XCTAssertEqual(repaired.kind, .folder)
            XCTAssertTrue(model.editingProfile.pending.isEmpty)
            model.locatePending()
            XCTAssertEqual(model.selected, 2)
            XCTAssertEqual(model.parentID, config.actions[2].id)
            let stock = RingAction(kind: .unassigned, name: "待配置").rebound(to: RingAction(kind: .browser))
            XCTAssertEqual(stock.displayName, "浏览器")
        }
    }

    func testMenuCanInheritDisableAndPinIndependentOfDefault() async {
        await MainActor.run {
            let model = AppModel(config: Configuration(), persists: false)
            let first = model.config.defaultID
            model.addProfile(name: "Development", preset: .developer)
            let second = model.editingID
            let bundle = "example.target"
            XCTAssertEqual(model.config.ruleMode(for: bundle), .inherit)
            model.updateRule(for: bundle, name: "Example", mode: .bound(first))
            model.config.defaultID = second
            XCTAssertEqual(model.config.profile(for: bundle)?.id, first)
            XCTAssertEqual(model.config.ruleMode(for: bundle), .bound(first))
            model.updateRule(for: bundle, name: "Example", mode: .disabled)
            XCTAssertNil(model.config.profile(for: bundle))
            XCTAssertEqual(model.config.ruleMode(for: bundle), .disabled)
            XCTAssertEqual(model.config.rules.count, 1)
            model.updateRule(for: bundle, name: "Example", mode: .bound(UUID()))
            XCTAssertNil(model.config.profile(for: bundle))
            model.updateRule(for: bundle, name: "Example", mode: .inherit)
            XCTAssertEqual(model.config.profile(for: bundle)?.id, second)
            XCTAssertTrue(model.config.rules.isEmpty)
        }
    }

    func testAppBindingsNeverLeavePortableProfiles() throws {
        var config = Configuration()
        config.rules = [AppRule(id: "com.private.app", name: "private app", profileID: .none)]
        config.actions[2] = RingAction(kind: .application, name: "Editor", symbol: "pencil",
                                       target: "/Applications/Internal.app")
        let bytes = try ProfileArchive.encode(config.profiles[0], crossPlatform: true)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(text.contains("Internal.app"))
        XCTAssertFalse(text.contains("com.private.app"))
        let restored = try ProfileArchive.decode(bytes, existing: [])
        XCTAssertEqual(restored.pending.filter { $0.parent == nil }.map(\.position), [2, 3])
        XCTAssertEqual(restored.pending.filter { $0.parent == restored.actions[4].id }.map(\.position), [3, 4])
        XCTAssertEqual(restored.pending.count, 4)
        let action = restored.actions[2].rebound(to: RingAction(kind: .website))
        XCTAssertEqual(action.name, "Editor")
        XCTAssertEqual(action.symbol, "pencil")
        XCTAssertTrue(action.target.isEmpty)
        XCTAssertNotNil(action.validationMessage)
    }
}
