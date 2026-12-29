import Foundation
import XCTest
@testable import OrbitRing

final class ScenePackTests: XCTestCase {
    private func sample() throws -> (Configuration, Data) {
        var config = Configuration()
        config.tint = .blue
        let scene = SavedScene(recipe: SceneRecipe(name: "开发 🛠️", steps: [
            .init(kind: .application, value: "editor"),
            .init(kind: .website, value: "https://example.org/")
        ], text: "secret-template"), bindings: ["editor": "/private/secret-app.app"])
        config.scenes = [scene]
        let child = RingAction(kind: .scene, name: "启动", target: scene.id.uuidString)
        var group = RingAction(kind: .group, name: "工具")
        group.children = [RingAction(kind: .terminal, name: "终端"), child, RingAction(kind: .browser, name: "浏览器")]
        group.primaryID = child.id
        config.actions = [
            RingAction(kind: .scene, name: "工程 👩‍💻", target: scene.id.uuidString), group,
            RingAction(kind: .website, name: "隐私", target: "https://example.org/?secret-token"),
            RingAction(kind: .folder, name: "目录", target: "/private/secret-path"),
            RingAction(kind: .browser, name: "网页")
        ]
        return (config, try ScenePack.export(config.profiles[0], config: config, plugins: []))
    }

    private func verify(_ draft: ScenePack.Draft) throws {
        XCTAssertEqual(draft.scenes.count, 1)
        let scene = try XCTUnwrap(draft.scenes.first)
        XCTAssertTrue(scene.bindings.isEmpty)
        XCTAssertEqual(scene.recipe.slots, ["editor"])
        XCTAssertEqual(scene.recipe.steps.map(\.value), ["editor", "https://example.org/"])
        XCTAssertEqual(scene.recipe.text, "")
        let items = draft.wheel.actions
        XCTAssertEqual(items.map(\.kind), [.scene, .group, .unassigned, .unassigned, .browser])
        XCTAssertEqual(items[0].name, "工程 👩‍💻")
        XCTAssertEqual(items[0].target, scene.id.uuidString)
        let children = try XCTUnwrap(items[1].children)
        XCTAssertEqual(children.map(\.name), ["终端", "启动", "浏览器"])
        XCTAssertEqual(children[1].target, scene.id.uuidString)
        XCTAssertEqual(items[1].primaryID, children[1].id)
        XCTAssertEqual(draft.theme.tint, .blue)
    }

    func testPortableCopyAndExchange() throws {
        let (source, bytes) = try sample()
        let json = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(json.contains("secret-"))
        XCTAssertFalse(json.contains(source.scenes[0].id.uuidString))
        let draft = try ScenePack.preview(bytes, config: source)
        try verify(draft)
        XCTAssertNotEqual(draft.scenes.first?.recipe.name, source.scenes[0].recipe.name)
        XCTAssertNotEqual(draft.wheel.name, source.profiles[0].name)
        XCTAssertNotEqual(draft.wheel.id, source.profiles[0].id)
        if let path = ProcessInfo.processInfo.environment["ORBITRING_PACK_TEST_DIR"] {
            let dir = URL(fileURLWithPath: path)
            try bytes.write(to: dir.appendingPathComponent("mac.json"))
            for file in ["windows.json", "win-origin.json"] {
                let url = dir.appendingPathComponent(file)
                if FileManager.default.fileExists(atPath: url.path) {
                    try verify(ScenePack.preview(Data(contentsOf: url), config: Configuration()))
                    print("Validated scene pack \(file)")
                }
            }
        }
    }

    func testOnlyPortableWorkflowCommandsBecomeScenes() throws {
        let plugin = PluginManifest(format: "OrbitRingPlugin", version: 1, id: "org.work", name: "工具", revision: 1,
            commands: [
                .init(id: "open", name: "查资料", steps: [.init(kind: .browser, value: "")]),
                .init(id: "local", name: "脚本", steps: [.init(kind: .script, value: "secret-body")]),
                .init(id: "private", name: "内网", steps: [.init(kind: .website, value: "https://example.org/#secret")])
            ])
        let id = UUID().uuidString
        let wheel = WheelProfile(name: "办公", actions: [
            RingAction(kind: .plugin, name: "资料", target: "org.work/open"),
            RingAction(kind: .plugin, name: "本机", target: "org.work/local"),
            RingAction(kind: .plugin, name: "内网", target: "org.work/private"),
            RingAction(kind: .scriptRef, name: "脚本", target: id)
        ])
        for enabled in [false, true] {
            let entry = InstalledPlugin(manifest: plugin, enabled: enabled)
            let bytes = try ScenePack.export(wheel, config: Configuration(), plugins: [entry])
            let json = String(decoding: bytes, as: UTF8.self)
            XCTAssertFalse(json.contains("secret") || json.contains("org.work") || json.contains(id))
            let draft = try ScenePack.preview(bytes, config: Configuration())
            XCTAssertEqual(draft.scenes.map(\.recipe.name), enabled ? ["查资料"] : [])
            XCTAssertEqual(draft.wheel.pending.count, enabled ? 3 : 4)
        }
    }

    func testRejectDamagedPack() throws {
        let (_, bytes) = try sample()
        for (key, value) in [("roles", [["unknown"]] as Any), ("minReader", 2), ("routes", [[0], [-1, -1, 4, -1], [-1], [-1], [-1]]),
                             ("primary", [-1, 3, -1, -1, -1]), ("routes", [[0], [-1, -1, 0, -1], [-1], [-1], [0]])] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            object[key] = value
            let data = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try ScenePack.preview(data, config: Configuration()), key)
        }
        XCTAssertThrowsError(try ScenePack.preview(Data(count: ScenePack.limit + 1), config: Configuration()))
    }

    @MainActor
    func testCommitAndUndoPack() throws {
        let (_, bytes) = try sample()
        let model = AppModel(config: Configuration(), persists: false)
        let before = model.config
        let draft = try ScenePack.preview(bytes, config: before)
        for apply in [false, true] {
            try model.importPack(draft, before: before, applyTheme: apply)
            XCTAssertEqual(model.config.defaultID, before.defaultID)
            XCTAssertEqual(model.config.scenes, draft.scenes)
            XCTAssertEqual(model.config.profiles.last, draft.wheel)
            XCTAssertEqual(model.config.tint, apply ? .blue : before.tint)
            XCTAssertThrowsError(try model.importPack(draft, before: before, applyTheme: true))
            try model.undoImport(XCTUnwrap(model.recentImport))
            XCTAssertEqual(model.config, before)
        }
    }
}
