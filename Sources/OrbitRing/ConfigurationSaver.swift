import Foundation

/// Keep editing and trigger changes immediate. Write value snapshots away from the event tap.
@MainActor
final class ConfigurationSaver {
    private let queue = DispatchQueue(label: "OrbitRing.settings", qos: .utility)
    private let save: @Sendable (Configuration, Set<UUID>) -> Void
    private var priorIcons = Set<UUID>()
    private var pending: Configuration?
    private var timer: Timer?
    private var firstEdit: TimeInterval = 0

    init() {
        self.save = { value, prior in value.save(retiring: prior) }
    }

    init(save: @escaping @Sendable (Configuration) -> Void) {
        self.save = { value, _ in save(value) }
    }

    static func delay(sinceFirstEdit elapsed: TimeInterval) -> TimeInterval {
        max(0, min(0.25, 1 - elapsed))
    }

    func schedule(_ value: Configuration, replacing previous: Configuration? = nil) {
        if let previous, previous.profiles != value.profiles {
            priorIcons.formUnion(previous.customIconIDs)
        }
        pending = value
        let now = ProcessInfo.processInfo.systemUptime
        if let timer {
            let delay = Self.delay(sinceFirstEdit: now - firstEdit)
            if delay == 0 { submit() }
            else { timer.fireDate = Date(timeIntervalSinceNow: delay) }
            return
        }
        firstEdit = now
        let next = Timer(fire: Date(timeIntervalSinceNow: Self.delay(sinceFirstEdit: 0)), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.submit() }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    func submit() {
        timer?.invalidate()
        timer = nil
        guard let value = pending else { return }
        pending = nil
        let prior = priorIcons
        priorIcons = []
        queue.async { [save] in save(value, prior) }
    }

    func finish() {
        submit()
        queue.sync {}
    }
}
