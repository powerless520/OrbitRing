import AppKit

struct SceneCheck {
    enum Problem: Equatable {
        case application(String), directory, terminal, browser, permission, excluded

        var message: String {
            switch self {
            case .application(let slot): return "请为「\(slot)」选择有效的本机应用。"
            case .directory: return "无法访问这个普通文件夹，请编辑场景更换目录。"
            case .terminal: return "找不到默认终端，请在偏好设置中重新选择。"
            case .browser: return "请在系统设置中选择可用的默认浏览器。"
            case .permission: return "预填需要辅助功能权限。授权后请重新检查，或编辑场景改用手动复制。"
            case .excluded: return "此应用已排除，无法预填。请编辑场景改用手动复制。"
            }
        }
    }

    // Numbers are one-based, including waits and repeated application slots.
    let issues: [Int: Problem]
    let plan: [InstalledPlugin.Operation]?

    var summary: String {
        guard !issues.isEmpty else { return "本机检查通过，未运行任何步骤。网址仅检查格式。" }
        let numbers = issues.keys.sorted().map(String.init).joined(separator: "、")
        return "第 \(numbers) 步需要处理，未运行任何步骤。"
    }

    static func isApplication(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.hasSuffix(".app"),
              let bundle = Bundle(url: URL(fileURLWithPath: path)), bundle.bundleIdentifier != nil,
              let executable = bundle.executableURL else { return false }
        return FileManager.default.isExecutableFile(atPath: executable.path)
    }

    @MainActor
    static func inspect(_ scene: SavedScene, terminalID: String, prefill: ScenePrefill = .live) async throws -> SceneCheck {
        try Task.checkCancellation()
        try scene.recipe.checkLocal()
        guard scene.validPrefill else { throw SceneRecipe.Issue.prefill }
        let paths = Set(scene.recipe.slots.compactMap { scene.bindings[$0] })
        let installed = await Task.detached(priority: .userInitiated) { paths.filter(isApplication) }.value
        var issues: [Int: Problem] = [:]
        var operations: [InstalledPlugin.Operation] = []
        for (index, step) in scene.recipe.steps.enumerated() {
            if !step.enabled { continue }
            try Task.checkCancellation()
            let operation: InstalledPlugin.Operation
            do {
                operation = try InstalledPlugin.resolve(step, bindings: scene.bindings, exists: installed.contains)
            } catch PluginManifest.Issue.unbound(let slot) {
                issues[index + 1] = .application(slot)
                continue
            }
            switch operation {
            case .local:
                guard step.kind == .script else { throw PluginManifest.Issue.localOnly }
                guard let item = ScriptShelf.shared.find(step.value), item.enabled else {
                    throw WorkflowFailure("第 \(index+1) 步的脚本已停用或不存在。")
                }
                _ = try item.prepared()
            case .open(.folder, let path), .open(.terminal, let path):
                let terminal = step.kind == .terminal
                let action = RingAction(kind: terminal ? .terminal : .folder, target: path,
                                        terminalID: terminal ? terminalID : nil)
                do { _ = try await action.workingDirectory() }
                catch { issues[index + 1] = .directory }
                if terminal, issues[index + 1] == nil, (try? TerminalApp.resolve(action)) == nil {
                    issues[index + 1] = .terminal
                }
            case .open(.browser, _):
                do { _ = try await BrowserCatalog.resolve(RingAction(kind: .browser)) }
                catch { issues[index + 1] = .browser }
            case .open(.application, let path):
                if scene.delivery == .prefill, index == scene.recipe.steps.lastIndex(where: \.enabled) {
                    issues[index + 1] = prefill.problem(path)
                }
            case .open(.website, _), .delay:
                // URLs are validated by the recipe. Do not probe a website or wait during inspection.
                break
            }
            operations.append(operation)
        }
        try Task.checkCancellation()
        return SceneCheck(issues: issues, plan: issues.isEmpty ? operations : nil)
    }
}

struct SceneStatus {
    let scene: SavedScene
    let terminalID: String
    var message: String
    var issues: [Int: SceneCheck.Problem] = [:]
    var step: Int?
}
