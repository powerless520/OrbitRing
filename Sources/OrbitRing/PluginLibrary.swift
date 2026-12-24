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

    static func execute(_ plan: [InstalledPlugin.Operation], startingAt: Int = 0, open: (RingAction) async throws -> Void) async throws {
        var cursor = try WorkflowCursor(count: plan.count)
        while cursor.index < plan.count {
            let index = cursor.index
            let operation = plan[index]
            do {
                try Task.checkCancellation()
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
        start(steps, reference: reference, runner: runner, onError: onError)
    }

    func start(_ steps: [InstalledPlugin.Operation], reference: String, runner: ActionRunner,
               onError: @escaping (String) -> Void) {
        guard running == nil else { onError(PluginManifest.Issue.busy.localizedDescription); return }
        running = reference
        task = Task {
            defer { running = nil; task = nil }
            do { try await Self.execute(steps) { try await runner.open($0) } }
            catch is CancellationError { return }
            catch { onError(error.localizedDescription) }
        }
    }
}
