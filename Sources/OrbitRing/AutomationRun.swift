import SwiftUI

private struct AutomationDiagnostics: View {
    let message: String
    var body: some View {
        DisclosureGroup("查看详细错误信息") {
            ScrollView {
                Text(verbatim: message).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 95)
        }.frame(maxHeight: .infinity, alignment: .topLeading)
    }
}

@MainActor
final class AutomationRun {
    typealias Step = PluginManifest.Step
    private var results: [UUID: (ok: Bool, output: String)] = [:]
    private(set) var skipped = [Int]()
    private(set) var failed = [Int]()
    private(set) var succeeded = 0

    func canDeliver() throws -> Bool {
        #if canImport(OrbitCore)
        if CoreConfig.supportsAutomation { return try CoreConfig.decision(.deliver, [succeeded, failed.count]) == 1 }
        #endif
        return succeeded > 0 && failed.isEmpty
    }

    static func failurePolicy(_ policy: Int, remaining: Int) throws -> Int {
        #if canImport(OrbitCore)
        if CoreConfig.supportsAutomation { return try CoreConfig.decision(.failurePolicy, [policy, remaining]) }
        #endif
        return policy == 3 && remaining == 0 ? 2 : policy
    }

    static func parallelEnd(mode: Int, prefill: Bool, count: Int) throws -> Int {
        guard (0...2).contains(mode), (1...32).contains(count) else { throw SceneRecipe.Issue.steps }
        #if canImport(OrbitCore)
        if CoreConfig.supportsAutomation { return try CoreConfig.decision(.parallelEnd, [mode, prefill, count]) }
        #endif
        return mode == 0 ? 0 : count - (mode == 2 || prefill ? 1 : 0)
    }

    static func describe(_ step: Step) -> String {
        guard let rule = step.rule else { return "失败时停止" }
        var text = LocalStep.policies[rule.failure]
        if rule.failure == 3 { text += " \(rule.retries) 次，可能重复产生修改" }
        if rule.pass { text += " · 读取上游输出 ORBIT_INPUT" }
        return text
    }

    static func matches(_ rule: LocalStep, ok: Bool, output: String) throws -> Bool {
        #if canImport(OrbitCore)
        if CoreConfig.supportsAutomation {
            return try CoreConfig.decision(.matches, [rule.condition, ok, output, rule.match]) == 1
        }
        #endif
        switch rule.condition {
        case 0: return true
        case 1: return ok
        case 2: return !ok
        case 3 where !rule.match.isEmpty: return ok && output.range(of: rule.match, options: .literal) != nil
        case 4 where !rule.match.isEmpty: return ok && output.utf8.elementsEqual(rule.match.utf8)
        case 5: return ok && !output.isEmpty
        default: throw PluginManifest.Issue.step
        }
    }

    func perform(_ step: Step, at index: Int, name: String, run: (String?) async throws -> String) async throws -> Bool {
        let rule = step.rule ?? LocalStep()
        guard !rule.missingParent else { throw WorkflowFailure("第 \(index+1) 步缺少上游步骤。") }
        var input: String?
        if let parent = rule.parent {
            guard let result = results[parent], try Self.matches(rule, ok: result.ok, output: result.output)
            else { skipped.append(index + 1); return false }
            if rule.pass { input = result.output }
        }
        var retries = rule.failure == 3 ? rule.retries : 0
        while true {
            try Task.checkCancellation()
            let started = Date()
            do {
                let text = try await run(input)
                try Task.checkCancellation()
                if step.kind != .wait { succeeded += 1 }
                results[rule.id] = (true, text)
                return true
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                let policy = try Self.failurePolicy(rule.failure, remaining: retries)
                if policy == 3 {
                    retries -= 1
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                if policy == 0 { throw error }
                if policy != 1 {
                    let alert = NSAlert()
                    alert.messageText = "第 \(index + 1) 步失败 · \(name)"
                    let reason = error.localizedDescription.split(separator: "\n").prefix(2).joined(separator: "\n")
                    alert.informativeText = String(reason.prefix(180)) + String(format: "\n本次耗时 %.2f 秒。重试只执行当前步骤。", Date().timeIntervalSince(started))
                    let details = NSHostingView(rootView: AutomationDiagnostics(message: error.localizedDescription))
                    details.frame = NSRect(x: 0, y: 0, width: 460, height: 125)
                    alert.accessoryView = details
                    alert.addButton(withTitle: "终止")
                    alert.addButton(withTitle: "重新执行")
                    alert.addButton(withTitle: "跳过并继续")
                    let choice = alert.runModal()
                    if choice == .alertSecondButtonReturn { continue }
                    guard choice == .alertThirdButtonReturn else { throw CancellationError() }
                }
                results[rule.id] = (false, "")
                failed.append(index + 1)
                return false
            }
        }
    }

    func runScene(_ scene: SavedScene, plan: [InstalledPlugin.Operation], terminalID: String,
                  prefill: ScenePrefill, open: @escaping (RingAction) async throws -> Void,
                  progress: (Int) -> Void) async throws -> ScenePrefill.Outcome? {
        let steps = scene.recipe.steps
        let indices = steps.indices.filter { steps[$0].enabled }
        guard plan.count == indices.count else { throw SceneRecipe.Issue.steps }
        var prepared = [Int: WorkflowScript]()
        var entries = [Int: LibraryScript]()
        for index in indices where steps[index].isScript {
            guard let entry = ScriptShelf.shared.find(steps[index].value), entry.enabled
            else { throw WorkflowFailure("第 \(index+1) 步脚本不可用。") }
            var script = try entry.prepared()
            script.policy = Self.describe(steps[index])
            try script.collect()
            prepared[index] = script
            entries[index] = entry
        }
        try Task.checkCancellation()
        try WorkflowScript.confirm(prepared)
        var filled: ScenePrefill.Outcome?
        let limit = try Self.parallelEnd(mode: scene.runMode ?? 0, prefill: scene.delivery == .prefill,
                                         count: plan.count)
        func canGroup(_ offset: Int) -> Bool {
            guard offset < limit, case .open = plan[offset] else { return false }
            return steps[indices[offset]].rule == nil
        }
        func launch(_ action: RingAction) async throws {
            var item = action
            if item.kind == .terminal { item.terminalID = terminalID }
            try await open(item)
        }
        var offset = 0
        while offset < plan.count {
            try Task.checkCancellation()
            let index = indices[offset]
            let step = steps[index]
            progress(index)
            if canGroup(offset) {
                let first = offset
                while offset - first < 4 && canGroup(offset) { offset += 1 }
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for next in first..<offset {
                        group.addTask { @MainActor in
                            try await PluginLibrary.execute([plan[next]], startingAt: indices[next], open: launch)
                        }
                    }
                    try await group.waitForAll()
                }
                succeeded += offset - first
                continue
            }
            let script = prepared[index]
            _ = try await perform(step, at: index, name: script?.name ?? step.title) { input in
                var result = ""
                try await PluginLibrary.execute([plan[offset]], startingAt: index, local: { _ in
                    guard let script, let entry = entries[index] else { throw PluginManifest.Issue.localOnly }
                    guard ScriptShelf.shared.find(step.value) == entry else {
                        throw WorkflowFailure("脚本已修改或删除，请重新检查后运行。")
                    }
                    do {
                        let run = try await script.execute(upstream: input)
                        result = run.output
                        ScriptShelf.shared.setOutput(run.report, for: entry)
                    } catch {
                        ScriptShelf.shared.setOutput(error.localizedDescription, for: entry)
                        throw error
                    }
                }) { action in
                    if scene.delivery == .prefill && offset == plan.count - 1 && action.kind == .application && self.failed.isEmpty {
                        filled = try await prefill.launch(action.target, scene.recipe.text)
                    } else { try await launch(action) }
                }
                return result
            }
            offset += 1
        }
        return filled
    }
}
