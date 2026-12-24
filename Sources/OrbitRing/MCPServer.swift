import Foundation
import CoreFoundation

enum MCPTool: String, Codable, CaseIterable {
    case capabilities = "get_capabilities"
    case scenes = "list_scenes"
    case preview = "preview_config"
    case apply = "apply_config"

    var argument: String? {
        switch self {
        case .preview: return "json"
        case .apply: return "draft_id"
        default: return nil
        }
    }

    var schema: [String: Any] {
        let description: String
        switch self {
        case .capabilities: description = "查询平台、支持的配置格式、限制和示例。"
        case .scenes: description = "列出场景名称、步数和待绑定数量，需要单独授权。"
        case .preview: description = "传入场景或跨平台轮盘 JSON 字符串，或 orbitring:// 导入链接。用户在桌面批准后返回 draft_id，不保存。"
        case .apply: description = "使用已批准的 draft_id 保存一个副本。五分钟内有效一次，不运行任何动作。"
        }
        var properties: [String: Any] = [:]
        if let argument { properties[argument] = ["type": "string", "minLength": 1] as [String: Any] }
        let input: [String: Any] = ["type": "object", "properties": properties,
                                    "required": Array(properties.keys), "additionalProperties": false]
        return ["name": rawValue, "description": description, "inputSchema": input]
    }
}

struct MCPRequest: Codable {
    let tool: MCPTool
    let value: String

    var valid: Bool {
        switch tool {
        case .capabilities, .scenes: return value.isEmpty
        case .preview: return !value.isEmpty && value.utf8.count <= ProfileArchive.limit
        case .apply: return UUID(uuidString: value) != nil
        }
    }
}

struct MCPReply: Codable {
    let text: String
    let isError: Bool
    static func error(_ text: String) -> Self { Self(text: text, isError: true) }
    static func success(_ text: String) -> Self { Self(text: text, isError: false) }
    static func json(_ value: Any) throws -> Self {
        .success(String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }
}

/// Stdio mode is a transport only. It never initializes AppKit or reads the user's settings.
struct MCPServer {
    typealias Object = [String: Any]
    private var initialized = false
    private static let maxLine = 4 * 1024 * 1024
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.1-dev" }

    private static func error(_ id: Any?, _ code: Int, _ message: String) -> Object {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message] as Object]
    }

    mutating func handle(_ data: Data, call: (MCPRequest) throws -> MCPReply = MCPTransport.call) -> Object? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return Self.error(nil, -32700, "Parse error")
        }
        guard let request = object as? Object, request["jsonrpc"] as? String == "2.0",
              let method = request["method"] as? String else { return Self.error(nil, -32600, "Invalid request") }
        guard let id = request["id"] else { return nil }
        guard id is String || (id is Int && CFGetTypeID(id as CFTypeRef) != CFBooleanGetTypeID()) else {
            return Self.error(nil, -32600, "Invalid id")
        }
        let params = request["params"] as? Object
        let result: Object
        switch method {
        case "initialize":
            guard params?["protocolVersion"] is String else { return Self.error(id, -32602, "Missing protocolVersion") }
            initialized = true
            result = ["protocolVersion": "2025-06-18", "capabilities": ["tools": Object()],
                      "serverInfo": ["name": "OrbitRing", "version": Self.version]]
        case "ping": result = [:]
        case "tools/list" where initialized: result = ["tools": MCPTool.allCases.map(\.schema)]
        case "tools/call" where initialized:
            guard let params, let name = params["name"] as? String, let tool = MCPTool(rawValue: name),
                  let args = (params["arguments"] ?? Object()) as? Object,
                  Set(args.keys) == Set(tool.argument.map { [$0] } ?? [])
            else { return Self.error(id, -32602, "Invalid tool or arguments") }
            let value = tool.argument.flatMap { args[$0] as? String } ?? ""
            let operation = MCPRequest(tool: tool, value: value)
            guard operation.valid else { return Self.error(id, -32602, "Invalid argument or size") }
            let reply: MCPReply
            do { reply = try call(operation) }
            catch { reply = .error("无法连接。请打开 OrbitRing 并在偏好设置中启用本机 MCP。") }
            result = ["content": [["type": "text", "text": reply.text]], "isError": reply.isError]
        default: return Self.error(id, -32601, "Method unavailable")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func run() {
        var server = Self()
        var line = Data()
        while true {
            let bytes = FileHandle.standardInput.availableData
            if bytes.isEmpty { return }
            for byte in bytes {
                if byte != 10 {
                    if line.count <= maxLine { line.append(byte) }
                    continue
                }
                let reply = line.count > maxLine ? error(nil, -32600, "Message too large") : server.handle(line)
                line.removeAll(keepingCapacity: true)
                guard let reply, var response = try? JSONSerialization.data(withJSONObject: reply) else { continue }
                response.append(10)
                do { try FileHandle.standardOutput.write(contentsOf: response) } catch { return }
            }
        }
    }
}
