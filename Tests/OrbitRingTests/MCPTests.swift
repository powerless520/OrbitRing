import Foundation
import XCTest
@testable import OrbitRing

final class MCPTests: XCTestCase {
    private var recipe: SceneRecipe {
        SceneRecipe(name: "学习", steps: [.init(kind: .application, value: "editor")], text: "仅供本机复制")
    }

    func testStdioHandshakeAndToolValidation() throws {
        typealias Object = MCPServer.Object
        var server = MCPServer()
        var calls = [MCPRequest]()
        func rpc(_ method: String, _ params: Object = [:], id: Any? = 1) throws -> Object? {
            var message: Object = ["jsonrpc": "2.0", "method": method, "params": params]
            message["id"] = id
            let data = try JSONSerialization.data(withJSONObject: message)
            return server.handle(data) { request in
                calls.append(request)
                return .success("ok")
            }
        }
        XCTAssertNotNil(try rpc("tools/list")?["error"])
        let hello = try rpc("initialize", ["protocolVersion": "2025-06-18"], id: "start")
        XCTAssertEqual(hello?["id"] as? String, "start")
        XCTAssertNil(try rpc("notifications/initialized", id: nil))
        let result = try XCTUnwrap(rpc("tools/list")?["result"] as? Object)
        let tools = try XCTUnwrap(result["tools"] as? [Object])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String },
                       ["get_capabilities", "list_scenes", "preview_config", "apply_config"])
        let invalid: [Object] = [
            ["name": "run_scene"], ["name": "apply_config", "arguments": ["draft_id": "bad"]],
            ["name": "preview_config", "arguments": ["json": "{}", "run": true] as Object]
        ]
        for params in invalid {
            XCTAssertNotNil(try rpc("tools/call", params)?["error"])
        }
        XCTAssertTrue(calls.isEmpty)
        let response = try rpc("tools/call", ["name": "get_capabilities"])
        XCTAssertNotNil(response?["result"])
        XCTAssertEqual(calls.map(\.tool), [.capabilities])
    }

    func testDraftLifetimeAndConfigurationCheck() throws {
        let before = Configuration()
        let ticket = ApprovedImport(draft: .scene(try recipe.copy(existing: [])), before: before)
        XCTAssertFalse(ticket.permits(id: UUID().uuidString, current: before))
        XCTAssertFalse(ticket.permits(id: ticket.id, current: before, now: ticket.expires))
        var changed = before
        changed.sound.toggle()
        XCTAssertFalse(ticket.permits(id: ticket.id, current: changed))
        XCTAssertTrue(ticket.permits(id: ticket.id, current: before))
    }

    @MainActor
    func testApprovalCancellationPrivacySingleUseAndUndo() throws {
        let suite = "OrbitMCP." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var dispatch: MCPTransport.Handler?
        let desktop = MCPDesktop(defaults: defaults) { handler in
            dispatch = handler
            return { dispatch = nil }
        }
        let model = AppModel(config: Configuration(), persists: false, agent: desktop)
        desktop.start(model: model, present: { true })
        XCTAssertNil(dispatch)
        desktop.setEnabled(true)
        let receive = try XCTUnwrap(dispatch)
        let json = String(decoding: try recipe.encoded(), as: UTF8.self)
        var replies: [MCPReply] = []
        @MainActor func request(_ tool: MCPTool, _ value: String = "") {
            receive(MCPRequest(tool: tool, value: value)) { replies.append($0) }
        }
        request(.preview, json)
        XCTAssertNotNil(model.agentReview)
        XCTAssertTrue(replies.isEmpty)
        desktop.cancelReview()
        desktop.reviewDismissed()
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(replies.last?.isError, true)
        XCTAssertTrue(model.config.scenes.isEmpty)

        request(.preview, json)
        desktop.approve()
        desktop.reviewDismissed()
        let stale = try XCTUnwrap(desktop.approved?.id)
        model.config.sound.toggle()
        model.config.sound.toggle()
        request(.apply, stale)
        XCTAssertEqual(replies.last?.isError, true)
        XCTAssertTrue(model.config.scenes.isEmpty)

        request(.preview, json)
        desktop.approve()
        desktop.reviewDismissed()
        XCTAssertTrue(model.config.scenes.isEmpty)
        let id = try XCTUnwrap(desktop.approved?.id)
        XCTAssertTrue(replies.last?.text.contains(id) == true)
        request(.apply, id)
        XCTAssertEqual(replies.last?.isError, false)
        request(.apply, id)
        XCTAssertEqual(replies.last?.isError, true)
        XCTAssertEqual(model.config.scenes.count, 1)
        request(.scenes)
        XCTAssertEqual(replies.last?.isError, true)
        desktop.setSharing(true)
        request(.scenes)
        let summary = try XCTUnwrap(replies.last?.text)
        XCTAssertTrue(summary.contains(recipe.name))
        XCTAssertFalse(summary.contains(recipe.text))
        XCTAssertFalse(summary.contains("editor"))
        try model.undoImport(XCTUnwrap(model.recentImport))
        XCTAssertTrue(model.config.scenes.isEmpty)
        XCTAssertNil(model.selectedScene)
        XCTAssertNil(model.recentImport)

        request(.preview, json)
        desktop.setEnabled(false)
        XCTAssertNil(dispatch)
        XCTAssertFalse(desktop.sharing)
        XCTAssertNil(model.agentReview)
        XCTAssertEqual(replies.last?.isError, true)
    }
}
