import Foundation

/// Local editor steps are never accepted by the portable plugin codec.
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
        enum Kind: String, Codable {
            case folder, terminal, browser, website, application, wait
            case projectFolder, projectTerminal, projectApp, script, scriptFile

            static let portable: [Kind] = [.folder, .terminal, .browser, .website, .application, .wait]
            static let editor = portable + [.script]
            var base: Kind {
                switch self {
                case .projectApp: return .application
                case .projectFolder: return .folder
                case .projectTerminal: return .terminal
                case .scriptFile: return .script
                default: return self
                }
            }
        }
        var isApp: Bool { kind.base == .application }
        var isScript: Bool { kind.base == .script }
        var usesProject: Bool { kind == .projectApp || kind == .projectTerminal || kind == .projectFolder }
        var kind: Kind
        var value: String
        var rule: LocalStep?
        var enabled: Bool { rule?.disabled != true }

        var title: String {
            switch kind {
            case .folder, .projectFolder: return "打开文件夹"
            case .terminal, .projectTerminal: return "打开终端"
            case .browser: return "打开默认浏览器"
            case .website: return "打开网址"
            case .application, .projectApp: return "本机应用"
            case .script, .scriptFile: return "运行脚本"
            case .wait: return "等待"
            }
        }
        var icon: String {
            switch kind {
            case .folder, .projectFolder: return "folder"
            case .terminal, .projectTerminal: return "terminal"
            case .browser: return "safari"
            case .website: return "globe"
            case .application, .projectApp: return "app"
            case .script, .scriptFile: return "chevron.left.forwardslash.chevron.right"
            case .wait: return "clock"
            }
        }

        func validate(local: Bool = false) throws -> Int {
            if !local && (!Kind.portable.contains(kind) || rule != nil) { throw Issue.localOnly }
            if kind == .script {
                let text = value.components(separatedBy: CharacterSet(charactersIn: "\n\r\t")).joined()
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty, value.utf8.count <= 16384,
                      !PluginManifest.unsafe(text) else { throw Issue.script }
                return 0
            }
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
            case .script: throw Issue.script
            case .scriptFile:
                guard value.hasPrefix("/"), rule?.setup?.python == true ? value.hasSuffix(".py") :
                    (value.hasSuffix(".sh") || value.hasSuffix(".zsh")) else { throw Issue.script }
            case .projectFolder, .projectTerminal:
                guard value.isEmpty else { throw Issue.step }
            case .projectApp, .application:
                guard PluginManifest.token(value) else { throw Issue.step }
            case .wait:
                guard let n = Int(value), (1...30000).contains(n), String(n) == value else { throw Issue.duration }
                return n
            }
            return 0
        }
    }

    enum Issue: LocalizedError, Equatable {
        case localOnly, script, size, malformed, metadata, command, duration, step, unavailable, busy, unbound(String), failed(Int, String)
        var errorDescription: String? {
            switch self {
            case .localOnly: return "项目和脚本仅限本机，插件 v1 不支持导入或导出这些步骤。"
            case .script: return "请选择 .sh 文件或填写 16 KB 以内的 UTF-8 脚本，不能包含隐藏控制字符。"
            case .size: return "插件 JSON 文件大小须在 1 字节至 64 KB 之间。"
            case .malformed: return "无法识别插件，请检查 JSON 格式、步骤类型和字段名称。"
            case .metadata: return "请检查插件标识、版本、名称与修订号。"
            case .command: return "每个插件支持 1–12 个动作，每个动作需有唯一标识和 1–32 个步骤。"
            case .duration: return "每次等待 1–30000 毫秒，总计最多 120 秒，最后一步不能是等待。"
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

    var localOnly: Bool { commands.flatMap(\.steps).contains { !Step.Kind.portable.contains($0.kind) || $0.rule != nil } }

    var slots: [String] {
        Set(commands.flatMap(\.steps).filter { $0.isApp }.map(\.value)).sorted()
    }

    static func unsafe(_ value: String) -> Bool {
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
        if GestureEngine.rust && !localOnly {
            let request = PlanRequest(manifest: self, command: id)
            let bytes = try CoreConfig.transform(.planCommand, JSONEncoder().encode(request))
            return try JSONDecoder().decode([Step].self, from: bytes)
        }
        #endif
        try validate(local: true)
        guard let command = commands.first(where: { $0.id == id }) else { throw Issue.unavailable }
        return command.steps.filter(\.enabled)
    }

    func validate(local: Bool = false) throws {
        if localOnly && !local { throw Issue.localOnly }
        #if canImport(OrbitCore)
        if GestureEngine.rust && !localOnly {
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
            guard Self.token(command.id), caption(command.name), (1...32).contains(command.steps.count) else { throw Issue.command }
            try LocalStep.validate(command.steps)
            let active = command.steps.filter(\.enabled)
            guard !active.isEmpty else { throw Issue.command }
            let wait = try active.reduce(0) { try $0 + $1.validate(local: local) }
            guard wait <= 120000, active.last?.kind != .wait else { throw Issue.duration }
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
    var project: String?
    var id: String { manifest.id }

    enum Operation: Equatable {
        case delay(Int)
        case local(PluginManifest.Step)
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
        let delay = try step.validate(local: true)
        switch step.kind {
        case .wait: return .delay(delay)
        case .browser: return .open(.browser, "")
        case .website: return .open(.website, step.value)
        case .terminal: return .open(.terminal, step.value)
        case .folder: return .open(.folder, step.value)
        case .script, .scriptFile, .projectFolder, .projectTerminal: return .local(step)
        case .application, .projectApp:
            guard let app = bindings[step.value], app.hasPrefix("/"), app.hasSuffix(".app"), exists(app)
            else { throw PluginManifest.Issue.unbound(step.value) }
            if step.kind == .projectApp { return .local(.init(kind: .projectApp, value: app)) }
            return .open(.application, app)
        }
    }
}
