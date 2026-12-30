import AppKit

/// One closed window at most. A single expiry timer runs only while a window
/// is parked. Taking it cancels the timer before the next presentation.
@MainActor
final class WindowReuse<Window: NSWindow> {
    private let lifetime: TimeInterval
    private let now: () -> TimeInterval
    private var deadline: TimeInterval?
    private var parked: Window?
    private var expiry: Timer?

    init(lifetime: TimeInterval, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.lifetime = lifetime
        self.now = now
    }

    func store(_ window: Window, onlyIfRepeated: Bool = false) {
        let time = now()
        let repeated = deadline.map { time < $0 } ?? false
        discard()
        deadline = time + lifetime
        guard !onlyIfRepeated || repeated else {
            window.contentView = nil
            return
        }
        parked = window
        let timer = Timer(fire: Date(timeIntervalSinceNow: lifetime), interval: 0, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.expiry === timer else { return }
                self.discard()
            }
        }
        expiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func take() -> Window? {
        guard let window = parked else { return nil }
        guard let deadline, now() < deadline else { discard(); return nil }
        expiry?.invalidate()
        expiry = nil
        parked = nil
        return window
    }

    func discard() {
        expiry?.invalidate()
        expiry = nil
        deadline = nil
        let previous = parked
        parked = nil
        previous?.contentView = nil
    }
}
