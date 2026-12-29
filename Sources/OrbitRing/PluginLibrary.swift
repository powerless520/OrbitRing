import AppKit
#if canImport(OrbitCore)
import OrbitCore
#endif

/// One execution, including a one-step trial. Acknowledgements carry the
/// original step index, so stale completions cannot advance another step.
private struct WorkflowCursor {
    enum Event: UInt32 { case begin, success, failure, cancel }
    private(set) var index = 0
    #if canImport(OrbitCore)
    private var state: OrbitWorkflow
    #endif

    init(count: Int) throws {
        guard (1...32).contains(count) else { throw PluginManifest.Issue.command }
        #if canImport(OrbitCore)
        state = OrbitWorkflow(count: UInt32(count), index: 0, phase: 0, waited_ms: 0)
        #endif
    }

    mutating func advance(_ event: Event, at step: Int, delay: Int = 0) throws {
        #if canImport(OrbitCore)
        if GestureEngine.rust {
            state = orbit_v1_workflow(state, event.rawValue, UInt32(step), UInt32(delay))
            let expected: UInt32
            switch event {
            case .begin: expected = delay == 0 ? 1 : 2
            case .success: expected = state.index == state.count ? 3 : 0
            case .failure: expected = 4
            case .cancel: expected = 5
            }
            guard state.phase == expected, Int(state.index) == step + (event == .success ? 1 : 0)
            else { throw PluginManifest.Issue.step }
            index = Int(state.index)
            return
        }
        #endif
        if event == .success { index += 1 }
    }
}

@MainActor
final class PluginLibrary: ObservableObject {
    private static let key = "orbit.plugins.v2"
    private let defaults: UserDefaults?
    private static let draftKey = "orbit.workflowDraft.v2"
    @Published private(set) var savedDraft: InstalledPlugin?

    func saveDraft(_ draft: WorkflowDraft) throws {
        if let problem = draft.problem { throw WorkflowFailure(problem) }
        let entry = draft.entry
        defaults?.set(try JSONEncoder().encode(entry), forKey: Self.draftKey)
        savedDraft = entry
    }

    func deleteDraft() {
        defaults?.removeObject(forKey: Self.draftKey)
        savedDraft = nil
    }
    @Published private(set) var installed: [InstalledPlugin] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(installed) { defaults?.set(data, forKey: Self.key) }
        }
    }
    @Published private(set) var running: String?
    @Published private(set) var sceneStatus: SceneStatus?
    private var task: Task<Void, Never>?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        // A removed draft must stay removed. Migrate once, independently from wheel saves.
        if let defaults, !defaults.bool(forKey: "orbit.plugins.v2.migrated") {
            for (old, new) in [("orbit.plugins.v1", Self.key), ("orbit.workflowDraft", Self.draftKey)] {
                if defaults.object(forKey: new) == nil, let bytes = defaults.data(forKey: old) {
                    defaults.set(bytes, forKey: new)
                }
            }
            // Early previews used the old keys. Archive only entries unsafe for an old decoder.
            func safe(_ entry: InstalledPlugin) -> Bool {
                !entry.manifest.commands.contains { ConfigurationStore.requiresAutomation($0.steps) }
            }
            if let data = defaults.data(forKey: "orbit.plugins.v1"),
               let entries = try? JSONDecoder().decode([InstalledPlugin].self, from: data),
               !entries.allSatisfy(safe), let fallback = try? JSONEncoder().encode(entries.filter(safe)) {
                defaults.set(data, forKey: "orbit.plugins.v1.preAutomation")
                defaults.set(fallback, forKey: "orbit.plugins.v1")
            }
            if let data = defaults.data(forKey: "orbit.workflowDraft"),
               let draft = try? JSONDecoder().decode(InstalledPlugin.self, from: data), !safe(draft) {
                defaults.set(data, forKey: "orbit.workflowDraft.preAutomation")
                defaults.removeObject(forKey: "orbit.workflowDraft")
            }
            defaults.set(true, forKey: "orbit.plugins.v2.migrated")
        }
        if let data = defaults?.data(forKey: Self.draftKey),
           let entry = try? JSONDecoder().decode(InstalledPlugin.self, from: data),
           (try? entry.manifest.validate(local: true)) != nil { savedDraft = entry }
        if let data = defaults?.data(forKey: Self.key), let entries = try? JSONDecoder().decode([InstalledPlugin].self, from: data) {
            var ids = Set<String>()
            installed = entries.filter { (try? $0.manifest.validate(local: true)) != nil && ids.insert($0.id).inserted }
        }
    }

    func plugin(_ id: String) -> InstalledPlugin? { installed.first { $0.id == id } }

    func install(_ manifest: PluginManifest, editor: InstalledPlugin? = nil) throws {
        guard editor == nil || editor?.manifest == manifest else { throw PluginManifest.Issue.malformed }
        try manifest.validate(local: editor != nil)
        guard try JSONEncoder().encode(manifest).count <= PluginManifest.limit else { throw PluginManifest.Issue.size }
        cancel()
        var clean = editor ?? InstalledPlugin(manifest: manifest)
        clean.enabled = false
        if let index = installed.firstIndex(where: { $0.id == manifest.id }) { installed[index] = clean }
        else { installed.append(clean) }
        if editor != nil && savedDraft?.id == manifest.id { deleteDraft() }
    }

    func appendReviewedProjects(_ entries: [InstalledPlugin]) {
        if !entries.isEmpty { installed.append(contentsOf: entries) }
    }

    func remove(_ id: String) {
        cancel()
        installed.removeAll { $0.id == id }
    }

    func setEnabled(_ enabled: Bool, id: String) {
        guard let index = installed.firstIndex(where: { $0.id == id }) else { return }
        if !enabled { cancel() }
        installed[index].enabled = enabled
    }

    func bind(id: String, slot: String, app: URL) throws {
        guard let index = installed.firstIndex(where: { $0.id == id }), installed[index].manifest.slots.contains(slot),
              app.isFileURL, app.pathExtension == "app", Bundle(url: app)?.bundleIdentifier != nil else {
            throw PluginManifest.Issue.unbound(slot)
        }
        cancel()
        installed[index].bindings[slot] = app.path
    }

    func plan(for reference: String) throws -> [InstalledPlugin.Operation] {
        guard let key = PluginManifest.reference(reference), let entry = plugin(key.plugin) else {
            throw PluginManifest.Issue.unavailable
        }
        return try entry.plan(key.command) { Bundle(url: URL(fileURLWithPath: $0))?.bundleIdentifier != nil }
    }

    func cancel() { task?.cancel() }

    static func execute(_ plan: [InstalledPlugin.Operation], startingAt: Int = 0,
                        local: (Int) async throws -> Void = { _ in throw PluginManifest.Issue.localOnly },
                        onStep: (Int) -> Void = { _ in }, open: (RingAction) async throws -> Void) async throws {
        var cursor = try WorkflowCursor(count: plan.count)
        while cursor.index < plan.count {
            let index = cursor.index
            let operation = plan[index]
            do {
                try Task.checkCancellation()
                onStep(index)
                switch operation {
                case .local:
                    try cursor.advance(.begin, at: index)
                    try await local(index)
                case .delay(let ms):
                    guard (1...30000).contains(ms) else { throw PluginManifest.Issue.duration }
                    try cursor.advance(.begin, at: index, delay: ms)
                    try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                case .open(let destination, let target):
                    guard let kind = ActionKind(rawValue: destination.rawValue) else { throw PluginManifest.Issue.step }
                    try cursor.advance(.begin, at: index)
                    try await open(RingAction(kind: kind, target: target))
                }
                try Task.checkCancellation()
            } catch is CancellationError {
                try cursor.advance(.cancel, at: index)
                throw CancellationError()
            } catch {
                try? cursor.advance(.failure, at: index)
                throw PluginManifest.Issue.failed(startingAt + index + 1, error.localizedDescription)
            }
            try cursor.advance(.success, at: index)
        }
    }

    func trial(_ operation: InstalledPlugin.Operation, index: Int, open: @escaping (RingAction) async throws -> Void,
               completion: @escaping (Result<Void, Error>) -> Void) {
        guard running == nil else { completion(.failure(PluginManifest.Issue.busy)); return }
        running = "trial"
        task = Task {
            let result: Result<Void, Error>
            do {
                try await Self.execute([operation], startingAt: index, open: open)
                result = .success(())
            } catch { result = .failure(error) }
            running = nil
            task = nil
            completion(result)
        }
    }

    func start(_ reference: String, runner: ActionRunner, onError: @escaping (String) -> Void) {
        guard running == nil else { onError(PluginManifest.Issue.busy.localizedDescription); return }
        guard let key = PluginManifest.reference(reference), let item = plugin(key.plugin), item.enabled,
              let index = item.manifest.commands.firstIndex(where: { $0.id == key.command }) else {
            onError(PluginManifest.Issue.unavailable.localizedDescription)
            return
        }
        var draft = WorkflowDraft(item.manifest, installed: item)
        draft.select(index)
        runWorkflow(draft, reference: reference, runner: runner) { result in
            if case .failure(let error) = result, !(error is CancellationError) { onError(error.localizedDescription) }
        }
    }

    func runWorkflow(_ draft: WorkflowDraft, reference: String = "trial", only: Int? = nil,
                     app: URL? = nil, check: Bool = false, runner: ActionRunner,
                     progress: @escaping (String) -> Void = { _ in },
                     completion: @escaping (Result<String, Error>) -> Void) {
        guard running == nil else { completion(.failure(PluginManifest.Issue.busy)); return }
        running = reference
        task = Task {
            let result: Result<String, Error>
            do {
                let report = try await WorkflowExecution.run(draft, only: only, app: app, check: check,
                    open: { try await runner.open($0) }, onCompleted: {
                        guard defaults != nil, reference != "trial" else { return }
                        LayoutLibrary.shared.afterWorkspace(draft, reference: reference)
                    }, progress: progress)
                result = .success(report)
            } catch { result = .failure(error) }
            running = nil
            task = nil
            completion(result)
        }
    }

    // Reserve the same slot as plugins before the first asynchronous check.
    @discardableResult
    func startScene(_ scene: SavedScene, checkOnly: Bool, terminalID: String,
                    prefill: ScenePrefill = .live,
                    open: @escaping (RingAction) async throws -> Void, copy: @escaping (String) -> Bool,
                    showIssues: @escaping () -> Void, onSkipped: @escaping (String) -> Void = { _ in },
                    onError: @escaping (String) -> Void) -> Task<Void, Never>? {
        guard running == nil else { onError(PluginManifest.Issue.busy.localizedDescription); return nil }
        running = scene.id.uuidString
        sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: "正在检查本机配置…")
        task = Task {
            defer { running = nil; task = nil }
            do {
                let report = try await SceneCheck.inspect(scene, terminalID: terminalID, prefill: prefill)
                try Task.checkCancellation()
                guard !checkOnly, let plan = report.plan else {
                    let note = scene.delivery == .prefill && report.issues.isEmpty
                        ? "本机检查通过，未运行。预填还需要新窗口中有空白输入框。" : report.summary
                    sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: note, issues: report.issues)
                    if !checkOnly { showIssues() }
                    return
                }
                var result: ScenePrefill.Outcome?
                var position = 0
                let automation = AutomationRun()
                let automated = scene.recipe.localOnly || (scene.runMode ?? 0) != 0
                if automated {
                    result = try await automation.runScene(scene, plan: plan, terminalID: terminalID, prefill: prefill, open: open) { index in
                        self.sceneStatus = SceneStatus(scene: scene, terminalID: terminalID,
                            message: "正在执行第 \(index + 1) 步 · \(scene.recipe.steps[index].title)", step: index + 1)
                    }
                } else {
                    try await Self.execute(plan, onStep: { index in
                        position = index + 1
                        let title = scene.recipe.steps[index].title
                        sceneStatus = SceneStatus(scene: scene, terminalID: terminalID,
                                                  message: "运行中  ·  \(index + 1) / \(plan.count)  ·  \(title)", step: index + 1)
                    }) { action in
                        if scene.delivery == .prefill, position == plan.count, action.kind == .application {
                            sceneStatus?.message = "正在等待新应用的空白输入框…"
                            result = try await prefill.launch(action.target, scene.recipe.text)
                            return
                        }
                        var item = action
                        if item.kind == .terminal { item.terminalID = terminalID }
                        try await open(item)
                    }
                }
                try Task.checkCancellation()
                let text = scene.recipe.text
                var message = "场景已完成。"
                let allowDelivery = try !automated || automation.canDeliver()
                if !allowDelivery {
                    message = automation.failed.isEmpty ? "没有成功执行的动作。" :
                        "第 " + automation.failed.map(String.init).joined(separator: "、") + " 步失败。"
                    if scene.delivery == .clipboard { message += " 未修改剪贴板。" }
                    if scene.delivery == .prefill { message += " 未预填文本。" }
                } else if let result {
                    message = result.message
                } else if scene.delivery == .clipboard && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    message = copy(text) ? "文本已复制，请确认输入位置后按 ⌘V 粘贴。" : "剪贴板写入失败，请手动复制。"
                }
                if !automation.skipped.isEmpty {
                    message += " 已跳过第 " + automation.skipped.map(String.init).joined(separator: "、") + " 步。"
                }
                sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: message)
                if !allowDelivery || (scene.delivery == .prefill && result != .filled) { onSkipped(message) }
            } catch is CancellationError {
                let message = sceneStatus?.step == nil ? "检查已停止，未运行任何步骤。" : "已停止后续步骤，已打开的项目会保留。"
                sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: message)
            } catch {
                sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: error.localizedDescription)
                onError(error.localizedDescription)
            }
        }
        return task
    }
}
