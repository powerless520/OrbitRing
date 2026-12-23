import AppKit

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
        for (index, operation) in plan.enumerated() {
            try Task.checkCancellation()
            switch operation {
            case .delay(let ms): try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            case .open(let kind, let target):
                do { try await open(RingAction(kind: kind, target: target)) }
                catch is CancellationError { throw CancellationError() }
                catch { throw PluginManifest.Issue.failed(startingAt + index + 1, error.localizedDescription) }
            }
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
}
