import AppKit

@MainActor
enum WorkflowExecution {
    nonisolated static func supportsProject(_ app: String) -> Bool {
        guard let id = Bundle(url: URL(fileURLWithPath: app))?.bundleIdentifier?.lowercased() else { return false }
        return ["com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92"].contains(id)
    }

    static func run(_ draft: WorkflowDraft, only: Int?, app: URL?, check: Bool, runner: ActionRunner,
                    progress: (String) -> Void) async throws -> String {
        let steps = draft.current.steps
        let indices = only.map { [$0] } ?? Array(steps.indices)
        if only == nil {
            guard (1...8).contains(steps.count) else { throw PluginManifest.Issue.command }
            guard steps.last?.kind != .wait, draft.total <= 5000 else { throw PluginManifest.Issue.duration }
        }
        var plan: [InstalledPlugin.Operation] = []
        var scripts: [Int: WorkflowScript] = [:]
        var directories: [Int: URL] = [:]
        var errors: [String] = []
        var targets: [String] = []
        for i in indices {
            try Task.checkCancellation()
            do {
                var operation = try draft.trialStep(i, app: app, exists: SceneCheck.isApplication)
                if case .local(let step) = operation {
                    let path = draft.project ?? (step.isScript ? NSHomeDirectory() : "")
                    guard path.hasPrefix("/"), path == path.trimmingCharacters(in: .whitespacesAndNewlines),
                          !PluginManifest.unsafe(path),
                          let url = try await RingAction(kind: .folder, target: path).workingDirectory()
                    else { throw WorkflowFailure("请选择有效的项目目录。") }
                    directories[i] = url
                    if step.isScript {
                        scripts[i] = try WorkflowScript(step, directory: url)
                    } else if step.isApp {
                        guard supportsProject(step.value) else {
                            throw WorkflowFailure("打开项目仅支持 VS Code 和 Cursor，请更换应用或改为仅启动。")
                        }
                    } else {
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
                    target += " · " + (step.isApp ? step.value : "zsh") + " · " + (directories[i]?.path ?? "")
                case .delay(let ms): target += " \(ms) 毫秒"
                }
                plan.append(operation)
                targets.append("第 \(i + 1) 步 · " + target)
            } catch { errors.append("第 \(i + 1) 步 · " + error.localizedDescription) }
        }
        try Task.checkCancellation()
        guard errors.isEmpty else { throw WorkflowFailure("未执行任何步骤。\n" + errors.joined(separator: "\n")) }
        if check { return "本机检查通过，未执行任何步骤。\n" + targets.joined(separator: "\n") }
        try WorkflowScript.confirm(scripts)
        var log: [String] = []
        var current = 0
        try await PluginLibrary.execute(plan, startingAt: only ?? 0, local: { offset in
            let index = indices[offset]
            if let script = scripts[index] {
                let result = try await script.run()
                log.append(targets[offset] + " · 已完成\n" + result)
            } else if case .local(let step) = plan[offset], step.isApp, let url = directories[index] {
                try await NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: step.value),
                                                  configuration: NSWorkspace.OpenConfiguration())
                log.append(targets[offset] + " · 已发送")
            } else { throw PluginManifest.Issue.step }
        }, onStep: { offset in
            current = offset
            if offset > 0, case .delay = plan[offset - 1] { log.append(targets[offset - 1] + " · 已完成") }
            progress("执行中 · " + targets[offset])
        }) { action in
            try await runner.open(action)
            log.append(targets[current] + " · 已发送")
        }
        if case .delay = plan[current] { log.append(targets[current] + " · 已完成") }
        return log.joined(separator: "\n")
    }
}
