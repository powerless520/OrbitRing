import Foundation

/// A plugin describes a bounded list of existing operations, never a program to evaluate.
struct PluginManifest: Codable, Identifiable, Equatable {
    let format: String
    let version: Int
    let id: String
    var name: String
    let revision: Int
    var commands: [Command]

    struct Command: Codable, Identifiable, Equatable {
        let id: String
        var name: String
        var steps: [Step]
    }

    struct Step: Codable, Equatable {
        enum Kind: String, Codable, CaseIterable { case folder, terminal, browser, website, application, wait }
        let kind: Kind
        var value: String

        var title: String {
            switch kind {
            case .folder: return "打开文件夹"
            case .terminal: return "打开终端"
            case .browser: return "打开默认浏览器"
            case .website: return "打开网址"
            case .application: return "本机应用"
            case .wait: return "等待"
            }
        }
        var icon: String {
            switch kind {
            case .folder: return "folder"
            case .terminal: return "terminal"
            case .browser: return "safari"
            case .website: return "globe"
            case .application: return "app"
            case .wait: return "clock"
            }
        }

        func validate() throws -> Int {
            guard value.utf8.count <= 2048, !PluginManifest.unsafe(value) else { throw Issue.step }
            switch kind {
            case .folder, .terminal:
                guard ["~", "~/Downloads", "~/Desktop", "~/Documents"].contains(value) else { throw Issue.step }
            case .browser:
                guard value.isEmpty else { throw Issue.step }
            case .website:
                guard value.lowercased().hasPrefix("https://"), !value.contains("\\"),
                      !value.contains(where: \.isWhitespace),
                      RingAction(kind: .website, target: value).websiteURL != nil else { throw Issue.step }
            case .application:
                guard PluginManifest.token(value) else { throw Issue.step }
            case .wait:
                guard let n = Int(value), (1...3000).contains(n), String(n) == value else { throw Issue.duration }
                return n
            }
            return 0
        }
    }

    enum Issue: LocalizedError, Equatable {
        case size, malformed, metadata, command, duration, step, unavailable, busy, unbound(String), failed(Int, String)
        var errorDescription: String? {
            switch self {
            case .size: return "插件 JSON 文件大小须在 1 字节至 64 KB 之间。"
            case .malformed: return "无法识别插件，请检查 JSON 格式、步骤类型和字段名称。"
            case .metadata: return "请检查插件标识、版本、名称与修订号。"
            case .command: return "每个插件支持 1–12 个动作，每个动作需有唯一标识和 1–8 个步骤。"
            case .duration: return "每次等待 1–3000 毫秒，总计最多 5 秒，最后一步不能是等待。"
            case .step: return "步骤参数无效。请使用 HTTPS 网址、常用目录或本机应用代号。"
            case .unavailable: return "插件未安装、已停用或动作不存在。请检查插件管理。"
            case .busy: return "已有工作流正在运行，请从菜单栏停止或等待执行结束。"
            case .unbound(let slot): return "请先在插件管理中绑定本机应用「\(slot)」。"
            case .failed(let i, let reason): return "第 \(i) 步失败。\(reason)"
            }
        }
    }

    static let limit = 65_536
    static let template = """
    {
      "format": "OrbitRingPlugin",
      "version": 1,
      "id": "local.workspace",
      "name": "我的工作台",
      "revision": 1,
      "commands": [{
        "id": "start",
        "name": "进入工作",
        "steps": [
          {"kind":"folder","value":"~/Downloads"},
          {"kind":"wait","value":"350"},
          {"kind":"terminal","value":"~/Downloads"}
        ]
      }]
    }
    """

    var slots: [String] {
        Set(commands.flatMap(\.steps).filter { $0.kind == .application }.map(\.value)).sorted()
    }

    private static func unsafe(_ value: String) -> Bool {
        value.unicodeScalars.contains {
            [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }
    }

    static func token(_ value: String) -> Bool {
        guard let first = value.utf8.first, (97...122).contains(first), value.utf8.count <= 32 else { return false }
        return value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }
    }

    private static func identifier(_ value: String) -> Bool {
        value.utf8.count <= 100 && value.contains(".") &&
            value.components(separatedBy: ".").allSatisfy(token)
    }

    static func reference(_ value: String) -> (plugin: String, command: String)? {
        let parts = value.components(separatedBy: "/")
        guard parts.count == 2, identifier(parts[0]), token(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    private struct PlanRequest: Encodable {
        let manifest: PluginManifest
        let command: String
    }

    func steps(for id: String) throws -> [Step] {
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            let request = PlanRequest(manifest: self, command: id)
            let bytes = try CoreConfig.transform(.planCommand, JSONEncoder().encode(request))
            return try JSONDecoder().decode([Step].self, from: bytes)
        }
        #endif
        try validate()
        guard let command = commands.first(where: { $0.id == id }) else { throw Issue.unavailable }
        return command.steps
    }

    func validate() throws {
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            _ = try CoreConfig.transform(.encodePlugin, JSONEncoder().encode(self))
            return
        }
        #endif
        func caption(_ value: String) -> Bool {
            value.utf16.count <= 48 && !Self.unsafe(value) && !value.trimmingCharacters(in: .whitespaces).isEmpty
        }
        guard format == "OrbitRingPlugin", version == 1, Self.identifier(id),
              (1...999999).contains(revision), caption(name) else { throw Issue.metadata }
        guard (1...12).contains(commands.count), Set(commands.map(\.id)).count == commands.count else { throw Issue.command }
        for command in commands {
            guard Self.token(command.id), caption(command.name), (1...8).contains(command.steps.count) else { throw Issue.command }
            let wait = try command.steps.reduce(0) { try $0 + $1.validate() }
            guard wait <= 5000, command.steps.last?.kind != .wait else { throw Issue.duration }
        }
    }

    static func read(from url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) <= limit else { throw Issue.size }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: limit + 1) ?? Data())
    }

    static func decode(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= limit else { throw Issue.size }
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            let bytes = try CoreConfig.transform(.readPlugin, data)
            return try JSONDecoder().decode(Self.self, from: bytes)
        }
        #endif
        typealias Object = [String: Any]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              Set(root.keys) == ["format", "version", "id", "revision", "name", "commands"],
              let commands = root["commands"] as? [Object], commands.allSatisfy({ command in
                  guard Set(command.keys) == ["id", "name", "steps"], let steps = command["steps"] as? [Object]
                  else { return false }
                  return steps.allSatisfy { Set($0.keys) == ["kind", "value"] }
              }), let file = try? JSONDecoder().decode(Self.self, from: data) else { throw Issue.malformed }
        try file.validate()
        return file
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        if data.count > Self.limit {
            encoder.outputFormatting = [.withoutEscapingSlashes]
            data = try encoder.encode(self)
        }
        guard data.count <= Self.limit else { throw Issue.size }
        return data
    }
}

struct InstalledPlugin: Codable, Equatable, Identifiable {
    let manifest: PluginManifest
    var enabled = false
    var bindings: [String: String] = [:]
    var id: String { manifest.id }

    enum Operation: Equatable {
        case delay(Int)
        enum Destination: String { case folder, terminal, browser, website, application }
        case open(Destination, String)
    }

    func plan(_ id: String, exists: (String) -> Bool) throws -> [Operation] {
        guard enabled else { throw PluginManifest.Issue.unavailable }
        // Resolve every local slot before dispatching the first action.
        return try manifest.steps(for: id).map { try Self.resolve($0, bindings: bindings, exists: exists) }
    }

    static func resolve(_ step: PluginManifest.Step, bindings: [String: String],
                        exists: (String) -> Bool) throws -> Operation {
        let delay = try step.validate()
        switch step.kind {
        case .wait: return .delay(delay)
        case .browser: return .open(.browser, "")
        case .website: return .open(.website, step.value)
        case .terminal: return .open(.terminal, step.value)
        case .folder: return .open(.folder, step.value)
        case .application:
            guard let app = bindings[step.value], app.hasPrefix("/"), app.hasSuffix(".app"), exists(app)
            else { throw PluginManifest.Issue.unbound(step.value) }
            return .open(.application, app)
        }
    }
}
