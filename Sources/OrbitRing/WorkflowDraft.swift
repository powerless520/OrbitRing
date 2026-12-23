import Foundation

/// The editor owns a value copy. Installed bindings and the enabled flag stay outside the draft.
struct WorkflowDraft {
    typealias Step = PluginManifest.Step
    typealias Command = PluginManifest.Command
    var file: PluginManifest
    private(set) var selected = 0

    static func key() -> String {
        "a" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
    }

    init(_ original: PluginManifest? = nil) {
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
        case .application: return Step(kind: kind, value: "editor")
        case .wait: return Step(kind: kind, value: "350")
        case .website: return Step(kind: kind, value: "https://")
        case .browser: return Step(kind: kind, value: "")
        }
    }

    mutating func addStep(_ kind: Step.Kind) {
        guard current.steps.count < 8 else { return }
        current.steps.append(Self.make(kind))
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

    var total: Int { current.steps.reduce(0) { $0 + ((try? $1.validate()) ?? 0) } }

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
                let at = prefix + "第 \(i+1) 步 · "
                do { total += try step.validate() }
                catch {
                    switch step.kind {
                    case .website: return at + "请输入完整的 HTTPS 网址"
                    case .application: return at + "应用代号需以小写字母开头，最多 32 位"
                    case .wait: return at + "等待时长需为 1–3000 的整数"
                    default: return at + "请检查参数"
                    }
                }
                if total > 5000 { return at + "累计等待超过 5 秒" }
            }
            if command.steps.last?.kind == .wait { return prefix + "最后一步不能是等待" }
        }
        do { _ = try file.encoded(); return nil }
        catch { return error.localizedDescription }
    }

    func trialStep(_ index: Int, app: URL?, exists: (String) -> Bool) throws -> InstalledPlugin.Operation {
        _ = try file.encoded()
        guard current.steps.indices.contains(index) else { throw PluginManifest.Issue.step }
        let step = current.steps[index]
        let bindings = app.flatMap { $0.isFileURL ? [step.value: $0.path] : nil } ?? [:]
        return try InstalledPlugin.resolve(step, bindings: bindings, exists: exists)
    }
}
