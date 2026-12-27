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

    static func describe(_ step: Step) -> String {
        guard let rule = step.rule else { return "失败时停止" }
        var text = LocalStep.policies[rule.failure]
        if rule.failure == 3 { text += " \(rule.retries) 次，可能重复产生修改" }
        if rule.pass { text += " · 读取上游输出 ORBIT_INPUT" }
        return text
    }

    static func matches(_ rule: LocalStep, ok: Bool, output: String) -> Bool {
        switch rule.condition {
        case 0: return true
        case 1: return ok
        case 2: return !ok
        case 3: return output.contains(rule.match)
        case 4: return output == rule.match
        case 5: return !output.isEmpty
        default: return false
        }
    }

    func perform(_ step: Step, at index: Int, name: String, run: (String?) async throws -> String) async throws -> Bool {
        let rule = step.rule ?? LocalStep()
        var input: String?
        if let parent = rule.parent {
            guard let result = results[parent], Self.matches(rule, ok: result.ok, output: result.output)
            else { skipped.append(index + 1); return false }
            if rule.pass { input = result.output }
        }
        var retries = rule.failure == 3 ? rule.retries : 0
        while true {
            try Task.checkCancellation()
            let started = Date()
            do {
                let text = try await run(input)
                results[rule.id] = (true, text)
                return true
            } catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                if retries > 0 {
                    retries -= 1
                    try await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                if rule.failure == 0 { throw error }
                if rule.failure != 1 {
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
                skipped.append(index + 1)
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
        for index in indices where steps[index].isScript {
            guard let entry = ScriptShelf.shared.find(steps[index].value), entry.enabled
            else { throw WorkflowFailure("第 \(index+1) 步脚本不可用。") }
            var script = try entry.prepared()
            script.policy = Self.describe(steps[index])
            try script.collect()
            prepared[index] = script
        }
        try Task.checkCancellation()
        try WorkflowScript.confirm(prepared)
        var filled: ScenePrefill.Outcome?
        let parallel = (scene.runMode ?? 0) != 0
        let limit = plan.count - (scene.runMode == 2 || scene.delivery == .prefill ? 1 : 0)
        func canGroup(_ offset: Int) -> Bool {
            guard parallel, offset < limit, case .open = plan[offset] else { return false }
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
                continue
            }
            let script = prepared[index]
            _ = try await perform(step, at: index, name: script?.name ?? step.title) { input in
                var result = ""
                try await PluginLibrary.execute([plan[offset]], startingAt: index, local: { _ in
                    guard let script else { throw PluginManifest.Issue.localOnly }
                    do {
                        let run = try await script.execute(upstream: input)
                        result = run.output
                        if let id = UUID(uuidString: step.value) { ScriptShelf.shared.output[id] = run.report }
                    } catch {
                        if let id = UUID(uuidString: step.value) { ScriptShelf.shared.output[id] = error.localizedDescription }
                        throw error
                    }
                }) { action in
                    if scene.delivery == .prefill && offset == plan.count - 1 && action.kind == .application {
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
