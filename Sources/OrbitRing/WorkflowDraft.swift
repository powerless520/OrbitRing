import Foundation

/// The editor owns a value copy. Edits never change installed bindings before review.
struct WorkflowDraft {
    typealias Step = PluginManifest.Step
    typealias Command = PluginManifest.Command
    var file: PluginManifest
    var bindings: [String: String] = [:]
    var project: String?
    var entry: InstalledPlugin {
        InstalledPlugin(manifest: file, bindings: bindings.filter { file.slots.contains($0.key) },
                        project: file.localOnly ? project : nil)
    }
    private(set) var selected = 0

    static func key() -> String {
        "a" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
    }

    init(_ original: PluginManifest? = nil, installed: InstalledPlugin? = nil) {
        if let installed, installed.id == original?.id {
            bindings = installed.bindings
            project = installed.project
        }
        if let original {
            file = PluginManifest(format: original.format, version: original.version, id: original.id,
                                  name: original.name, revision: min(999999, original.revision + 1),
                                  commands: original.commands)
        } else {
            let command = Command(id: Self.key(), name: "进入工作", steps: [
                Self.make(.folder), Self.make(.wait), Self.make(.terminal)
            ])
            file = PluginManifest(format: "OrbitRingPlugin", version: 1, id: "local." + Self.key(),
                                  name: "我的工作台", revision: 1, commands: [command])
        }
    }

    static func workspace(directory: URL, app: String) -> WorkflowDraft {
        var draft = WorkflowDraft()
        let folder = directory.lastPathComponent
        let name = folder.isEmpty || folder.utf16.count > 35 || PluginManifest.unsafe(folder) ? "开发项目" : folder
        draft.file.name = name
        draft.project = directory.path
        draft.bindings["editor"] = app
        let editor = Step(kind: .projectApp, value: "editor")
        let terminal = Step(kind: .projectTerminal, value: "")
        draft.file.commands = [
            Command(id: key(), name: "进入工作区 · " + name, steps: [editor, terminal]),
            Command(id: key(), name: "仅打开项目 · " + name, steps: [editor]),
            Command(id: key(), name: "仅打开终端 · " + name, steps: [terminal])
        ]
        return draft
    }

    init(saved: InstalledPlugin) {
        file = saved.manifest
        bindings = saved.bindings
        project = saved.project
    }

    var current: Command {
        get { file.commands[selected] }
        set { file.commands[selected] = newValue }
    }

    mutating func select(_ index: Int) {
        if file.commands.indices.contains(index) { selected = index }
    }

    mutating func apply(source: String) throws {
        let file = try PluginManifest.decode(Data(source.utf8))
        selected = file.commands.firstIndex(where: { $0.id == current.id }) ?? 0
        bindings = file.id == self.file.id ? bindings.filter { file.slots.contains($0.key) } : [:]
        self.file = file
    }

    mutating func addCommand() {
        guard file.commands.count < 12 else { return }
        file.commands.append(Command(id: Self.key(), name: "新动作 \(file.commands.count + 1)", steps: [Self.make(.folder)]))
        selected = file.commands.count - 1
    }

    mutating func removeCommand() {
        guard file.commands.count > 1 else { return }
        file.commands.remove(at: selected)
        selected = min(selected, file.commands.count - 1)
    }

    static func make(_ kind: Step.Kind, previous: String = "") -> Step {
        switch kind {
        case .folder, .terminal:
            return Step(kind: kind, value: ["~", "~/Desktop", "~/Documents", "~/Downloads"].contains(previous) ?
                        previous : "~/Downloads")
        case .application, .projectApp: return Step(kind: kind, value: "editor")
        case .wait: return Step(kind: kind, value: "350")
        case .website: return Step(kind: kind, value: "https://")
        case .browser, .projectFolder, .projectTerminal, .script, .scriptFile: return Step(kind: kind, value: "")
        }
    }

    func create(_ kind: Step.Kind, previous: String = "") -> Step {
        var step = Self.make(kind, previous: previous)
        var n = 1
        while step.isApp && (file.slots.contains(step.value) || bindings[step.value] != nil) {
            step.value = "app\(n)"
            n += 1
        }
        return step
    }

    mutating func addStep(_ kind: Step.Kind) {
        guard current.steps.count < 32 else { return }
        let next = create(kind)
        current.steps.append(next)
    }

    mutating func removeStep(_ index: Int) {
        guard current.steps.count > 1, current.steps.indices.contains(index) else { return }
        current.steps.remove(at: index)
    }

    @discardableResult
    mutating func move(_ from: Int, to: Int) -> Bool {
        let range = current.steps.indices
        guard from != to, range.contains(from), range.contains(to) else { return false }
        let step = current.steps.remove(at: from)
        current.steps.insert(step, at: to)
        return true
    }

    var total: Int { current.steps.filter(\.enabled).reduce(0) { $0 + ((try? $1.validate(local: true)) ?? 0) } }

    var problem: String? {
        func invalid(_ name: String) -> Bool {
            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.utf16.count > 48
        }
        if invalid(file.name) { return "请填写 1–48 个字符的插件名称" }
        for (n, command) in file.commands.enumerated() {
            let prefix = "动作 \(n+1) · "
            if invalid(command.name) { return prefix + "请填写 1–48 个字符的动作名称" }
            var total = 0
            for (i, step) in command.steps.enumerated() {
                if !step.enabled { continue }
                let at = prefix + "第 \(i+1) 步 · "
                do { total += try step.validate(local: true) }
                catch {
                    switch step.kind {
                    case .script, .scriptFile: return at + error.localizedDescription
                    case .website: return at + "请输入完整的 HTTPS 网址"
                    case .application: return at + "应用代号需以小写字母开头，最多 32 位"
                    case .wait: return at + "等待时长需为 1–30000 的整数"
                    default: return at + "请检查参数"
                    }
                }
                if total > 120000 { return at + "累计等待超过 120 秒" }
            }
            if command.steps.last(where: \.enabled)?.kind == .wait { return prefix + "最后一步不能是等待" }
        }
        do {
            try file.validate(local: true)
            guard try JSONEncoder().encode(file).count <= PluginManifest.limit else { throw PluginManifest.Issue.size }
            return nil
        }
        catch { return error.localizedDescription }
    }

    func trialStep(_ index: Int, app: URL?, exists: (String) -> Bool) throws -> InstalledPlugin.Operation {
        guard current.steps.indices.contains(index), current.steps[index].enabled else { throw PluginManifest.Issue.step }
        let step = current.steps[index]
        let bindings = app.flatMap { $0.isFileURL ? [step.value: $0.path] : nil } ?? self.bindings
        return try InstalledPlugin.resolve(step, bindings: bindings, exists: exists)
    }
}
