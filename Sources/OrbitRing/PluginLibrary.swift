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
        guard (1...8).contains(count) else { throw PluginManifest.Issue.command }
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
    private static let key = "orbit.plugins.v1"
    private let defaults: UserDefaults?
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
        if let data = defaults?.data(forKey: Self.key), let entries = try? JSONDecoder().decode([InstalledPlugin].self, from: data) {
            var ids = Set<String>()
            installed = entries.filter { (try? $0.manifest.validate()) != nil && ids.insert($0.id).inserted }
        }
    }

    func plugin(_ id: String) -> InstalledPlugin? { installed.first { $0.id == id } }

    func install(_ manifest: PluginManifest) throws {
        try manifest.validate()
        cancel()
        let clean = InstalledPlugin(manifest: manifest)
        if let index = installed.firstIndex(where: { $0.id == manifest.id }) { installed[index] = clean }
        else { installed.append(clean) }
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
                        onStep: (Int) -> Void = { _ in }, open: (RingAction) async throws -> Void) async throws {
        var cursor = try WorkflowCursor(count: plan.count)
        while cursor.index < plan.count {
            let index = cursor.index
            let operation = plan[index]
            do {
                try Task.checkCancellation()
                onStep(index)
                switch operation {
                case .delay(let ms):
                    guard (1...3000).contains(ms) else { throw PluginManifest.Issue.duration }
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
        let steps: [InstalledPlugin.Operation]
        do { steps = try plan(for: reference) }
        catch { onError(error.localizedDescription); return }
        running = reference
        task = Task {
            defer { running = nil; task = nil }
            do { try await Self.execute(steps) { try await runner.open($0) } }
            catch is CancellationError { return }
            catch { onError(error.localizedDescription) }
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
                try Task.checkCancellation()
                let text = scene.recipe.text
                var message = "场景已完成。"
                if let result {
                    message = result.message
                } else if scene.delivery == .clipboard && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    message = copy(text) ? "文本已复制，请确认输入位置后按 ⌘V 粘贴。" : "剪贴板写入失败，请手动复制。"
                }
                sceneStatus = SceneStatus(scene: scene, terminalID: terminalID, message: message)
                if let result, result != .filled { onSkipped(message) }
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
