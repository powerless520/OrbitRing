import AppKit

struct WorkflowIssue: LocalizedError {
    let message: String
    let steps: [Int]
    let canRetry: Bool
    var errorDescription: String? { message }
}

@MainActor
enum WorkflowExecution {
    nonisolated static func supportsProject(_ app: String) -> Bool {
        guard let id = Bundle(url: URL(fileURLWithPath: app))?.bundleIdentifier?.lowercased() else { return false }
        return ["com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92"].contains(id)
    }

    static func run(_ draft: WorkflowDraft, only: Int?, app: URL?, check: Bool,
                    open: (RingAction) async throws -> Void,
                    onCompleted: () -> Void = {}, progress: (String) -> Void) async throws -> String {
        let steps = draft.current.steps
        let indices = only.map { [$0] } ?? steps.indices.filter { steps[$0].enabled }
        guard !indices.isEmpty else { throw PluginManifest.Issue.command }
        try LocalStep.validate(steps)
        if only == nil {
            guard (1...32).contains(steps.count) else { throw PluginManifest.Issue.command }
        }
        var plan: [InstalledPlugin.Operation] = []
        var scripts: [Int: WorkflowScript] = [:]
        var directories: [Int: URL] = [:]
        var errors: [String] = []
        var targets: [String] = []
        var broken: [Int] = []
        func problem(_ i: Int, _ message: String) {
            if !broken.contains(i) { broken.append(i) }
            errors.append("第 \(i + 1) 步 · " + message)
        }
        if only == nil {
            if let last = indices.last, steps[last].kind == .wait { problem(last, "最后一步不能等待。") }
            if draft.total > 120000, let i = steps.lastIndex(where: { $0.kind == .wait }) {
                problem(i, "累计等待不能超过 120 秒。")
            }
        }
        for i in indices {
            try Task.checkCancellation()
            guard steps.indices.contains(i) else { throw PluginManifest.Issue.step }
            let original = steps[i]
            if !original.enabled { throw WorkflowFailure("该步骤已停用。") }
            if original.usesProject || original.isScript {
                let path = draft.project ?? (original.isScript ? NSHomeDirectory() : "")
                if path.hasPrefix("/"), path == path.trimmingCharacters(in: .whitespacesAndNewlines),
                   !PluginManifest.unsafe(path),
                   let url = try? await RingAction(kind: .folder, target: path).workingDirectory() {
                    directories[i] = url
                } else { problem(i, "请选择有效的项目目录。") }
            }
            do {
                var operation = try draft.trialStep(i, app: app, exists: SceneCheck.isApplication)
                if case .local(let step) = operation {
                    if step.isApp && !supportsProject(step.value) {
                        throw WorkflowFailure("打开项目仅支持 VS Code 和 Cursor，请更换应用或改为仅启动。")
                    }
                    guard let url = directories[i] else { continue }
                    if step.isScript {
                        scripts[i] = try WorkflowScript(step, directory: url, name: draft.current.name)
                    } else if !step.isApp {
                        operation = .open(step.kind == .projectFolder ? .folder : .terminal, url.path)
                    }
                }
                var target = steps[i].title
                switch operation {
                case .open(let destination, let value):
                    guard let kind = ActionKind(rawValue: destination.rawValue) else { throw PluginManifest.Issue.step }
                    let action = RingAction(kind: kind, target: value)
                    if let problem = action.validationMessage { throw WorkflowFailure(problem) }
                    if kind == .terminal || kind == .folder {
                        let url = try await action.workingDirectory()
                        target += " · " + (url?.path ?? value)
                        if kind == .terminal { _ = try TerminalApp.resolve(action) }
                    } else {
                        target += " · " + value
                        if kind == .browser || kind == .website { _ = try await BrowserCatalog.resolve(action) }
                    }
                case .local(let step):
                    target += " · " + (step.isApp ? step.value : scripts[i]?.executable ?? "zsh") + " · " + (directories[i]?.path ?? "")
                case .delay(let ms): target += " \(ms) 毫秒"
                }
                plan.append(operation)
                targets.append("第 \(i + 1) 步 · " + target)
            } catch { problem(i, error.localizedDescription) }
        }
        try Task.checkCancellation()
        guard errors.isEmpty else { throw WorkflowIssue(message: "未执行任何步骤。\n" + errors.joined(separator: "\n"), steps: broken, canRetry: false) }
        if check { return "本机检查通过，未执行任何步骤。\n" + targets.joined(separator: "\n") }
        for index in scripts.keys.sorted() {
            scripts[index]?.policy = only == nil ? AutomationRun.describe(steps[index]) : "单步试运行"
            try scripts[index]?.collect()
        }
        try WorkflowScript.confirm(scripts)
        let flow = AutomationRun()
        var states = Array(repeating: "待执行", count: plan.count)
        var outputs: [String] = []
        func summary() -> String {
            targets.indices.map { states[$0] + " · " + targets[$0] }.joined(separator: "\n")
        }
        var current = 0
        do {
            for offset in plan.indices {
                current = offset
                let index = indices[offset]
                states[offset] = "执行中"
                progress(summary())
                var step = steps[index]
                if only != nil { step.rule = nil }
                let done = try await flow.perform(step, at: index, name: step.title) { input in
                    var value = ""
                    try await PluginLibrary.execute([plan[offset]], startingAt: index, local: { _ in
                        if let script = scripts[index] {
                            let result = try await script.execute(upstream: input)
                            value = result.output
                            outputs.append("第 \(index + 1) 步 · " + result.report)
                            states[offset] = "已完成"
                        } else if case .local(let step) = plan[offset], step.isApp, let url = directories[index] {
                            try await NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: step.value),
                                                              configuration: NSWorkspace.OpenConfiguration())
                            states[offset] = "已发送"
                        } else { throw PluginManifest.Issue.step }
                    }) { action in
                        try await open(action)
                        states[offset] = "已发送"
                    }
                    return value
                }
                if !done { states[offset] = flow.failed.contains(index + 1) ? "失败，已跳过" : "条件未满足" }
                else if case .delay = plan[offset] { states[offset] = "已完成" }
            }
        } catch {
            if states[current] == "执行中" { states[current] = error is CancellationError ? "已取消" : "失败" }
            for i in states.indices where states[i] == "待执行" { states[i] = "已跳过" }
            progress(summary())
            if error is CancellationError { throw error }
            throw WorkflowIssue(message: summary() + "\n\n" + error.localizedDescription,
                                steps: [indices[current]], canRetry: true)
        }
        if case .delay = plan[current] { states[current] = "已完成" }
        try Task.checkCancellation()
        // Linked layouts require a full successful run, including every conditional branch.
        if only == nil && flow.failed.isEmpty && flow.skipped.isEmpty { onCompleted() }
        return ([summary()] + outputs).joined(separator: "\n\n")
    }
}
