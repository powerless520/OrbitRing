import Foundation

/// Keep editing and trigger changes immediate. Write value snapshots away from the event tap.
@MainActor
final class ConfigurationSaver {
    private let queue = DispatchQueue(label: "Vekori.settings", qos: .utility)
    private let save: @Sendable (Configuration) -> Bool
    var didSave: ((Bool) -> Void)?
    private var revision: UInt = 0
    private var pending: Configuration?
    private var timer: Timer?
    private var firstEdit: TimeInterval = 0

    init(save: @escaping @Sendable (Configuration) -> Bool = { $0.save() }) {
        self.save = save
    }

    static func delay(sinceFirstEdit elapsed: TimeInterval) -> TimeInterval {
        max(0, min(0.25, 1 - elapsed))
    }

    func schedule(_ value: Configuration) {
        revision &+= 1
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
        let submitted = revision
        queue.async { [weak self, save] in
            let success = save(value)
            DispatchQueue.main.async { [weak self] in
                guard let self, revision == submitted else { return }
                didSave?(success)
            }
        }
    }

    func finish() {
        submit()
        queue.sync {}
    }
}
