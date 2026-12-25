import Foundation
import XCTest
@testable import OrbitRing

final class SharedSceneTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private var rust: Bool {
        #if canImport(OrbitCore)
        return CoreConfig.supportsScenes
        #else
        return false
        #endif
    }

    private func samples(_ key: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: root.appendingPathComponent("Shared/Fixtures/scenes.json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(file[key] as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        return rows
    }

    func testEngineAndSharedScenes() throws {
        let env = ProcessInfo.processInfo.environment
        if let expected = env["ORBITRING_EXPECT_SCENES"] ?? env["ORBITRING_EXPECT_ENGINE"] {
            XCTAssertEqual(rust ? "rust" : "native", expected)
        }
        for row in try samples("cases") {
            let label = try XCTUnwrap(row["id"] as? String)
            let error = try XCTUnwrap(row["error"] as? Int)
            let bytes = try JSONSerialization.data(withJSONObject: XCTUnwrap(row["scene"]))
            if error != 0 {
                XCTAssertThrowsError(try SceneRecipe.decode(bytes), label) { actual in
                    guard self.rust else { return }
                    guard let issue = actual as? SceneRecipe.Issue else { return XCTFail(label) }
                    let code: Int
                    switch issue {
                    case .format: code = -1
                    case .name: code = -20
                    case .text: code = -21
                    case .steps: code = -22
                    case .wait: code = -23
                    case .step(let index): code = -30 - index
                    default: return XCTFail(label)
                    }
                    XCTAssertEqual(code, error, label)
                }
                continue
            }
            let recipe = try SceneRecipe.decode(bytes)
            XCTAssertEqual(recipe.slots, row["slots"] as? [String], label)
            XCTAssertEqual(try SceneRecipe.decode(recipe.encoded()), recipe, label)
            let link = try PortableImport.link(for: recipe)
            guard case .scene(let draft) = try PortableImport.preview(link, config: Configuration()) else {
                return XCTFail(label)
            }
            XCTAssertEqual(draft.recipe, recipe, label)
            XCTAssertTrue(draft.bindings.isEmpty)
            XCTAssertNil(draft.shortcut)
            XCTAssertEqual(draft.delivery, .manual)
        }
    }

    func testSharedNameBoundaries() throws {
        for row in try samples("names") {
            if row["rustOnly"] as? Bool == true && !rust { continue }
            var recipe = SceneRecipe.templates[0]
            recipe.name = try XCTUnwrap(row["requested"] as? String)
            let names = try XCTUnwrap(row["existing"] as? [String])
            let existing = names.map { name -> SavedScene in
                var copy = recipe
                copy.name = name
                return SavedScene(recipe: copy)
            }
            let draft = try recipe.copy(existing: existing)
            let expected = try XCTUnwrap(row["expected"] as? String)
            XCTAssertEqual(Array(draft.recipe.name.utf8), Array(expected.utf8))
            XCTAssertNoThrow(try draft.prepared(existing: existing))
        }
    }

    func testSceneExchange() throws {
        let env = ProcessInfo.processInfo.environment
        let sample = root.appendingPathComponent("Windows/Examples/Scenes/08-learn.json")
        let input = env["ORBIT_SCENE_INPUT"].map { URL(fileURLWithPath: $0) } ?? sample
        let recipe = try SceneRecipe.decode(Data(contentsOf: input))
        XCTAssertEqual(recipe, try SceneRecipe.decode(Data(contentsOf: sample)))
        if let output = env["ORBIT_SCENE_OUTPUT"] {
            try recipe.encoded().write(to: URL(fileURLWithPath: output))
        }
    }
}
