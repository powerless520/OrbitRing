import AppKit
import ApplicationServices

/// Only a single, validated chord can be delivered to the app that opened the wheel.
struct DeliveryGate {
    enum Decision: Equatable { case wait, send, cancel }
    let pid: pid_t
    let deadline: TimeInterval
    let allowed: CGEventFlags

    func decision(now: TimeInterval, front: pid_t?, flags: CGEventFlags, buttons: Int,
                  sameWindow: Bool) -> Decision {
        let held = flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn])
        guard pid > 0, front == pid, sameWindow, now < deadline, buttons == 0,
              held.isSubset(of: allowed) else { return .cancel }
        return held.isEmpty ? .send : .wait
    }
}

@MainActor
final class KeySender {
    enum Destination {
        case permission, editor, unavailable
        case application(pid_t, AXUIElement)
    }

    enum Issue {
        case permission, editor, unavailable
        var message: String {
            switch self {
            case .permission: return "发送快捷键需要辅助功能权限。请在系统设置中允许 OrbitRing，再重新打开应用。"
            case .editor: return "请切回要操作的应用，再按住触发键选择此分区。"
            case .unavailable: return "无法确认目标窗口，未发送快捷键。请在目标应用的普通窗口中重试。"
            }
        }
    }

    private var pending: Task<Void, Never>?
    static var hasAccess: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    static func openPrivacySettings() {
        if !hasAccess { _ = CGRequestPostEventAccess() }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    static func capture(_ app: NSRunningApplication?) -> Destination {
        guard let app, !app.isTerminated, app.processIdentifier > 0 else { return .unavailable }
        let pid = app.processIdentifier
        if pid == ProcessInfo.processInfo.processIdentifier { return .editor }
        guard hasAccess else { return .permission }
        guard let window = focusedWindow(pid) else { return .unavailable }
        return .application(pid, window)
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    func send(_ chord: KeyChord, to target: Destination, trigger: TriggerKey,
              prepare: @escaping () -> Bool = { true }, onIssue: @escaping (Issue) -> Void) {
        cancel()
        guard chord.isValid else { return }
        pending = Task { @MainActor in
            guard !Task.isCancelled else { return }
            switch target {
            case .permission: onIssue(.permission)
            case .editor: onIssue(.editor)
            case .unavailable: onIssue(.unavailable)
            case let .application(pid, original):
                let gate = DeliveryGate(pid: pid, deadline: ProcessInfo.processInfo.systemUptime + 0.5,
                                        allowed: trigger.flags)
                // Leave the global event callback first. A two-key trigger may still be half-held.
                while !Task.isCancelled {
                    let decision = gate.decision(now: ProcessInfo.processInfo.systemUptime,
                                                 front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                                 flags: CGEventSource.flagsState(.combinedSessionState),
                                                 buttons: NSEvent.pressedMouseButtons, sameWindow: true)
                    switch decision {
                    case .cancel: return
                    case .wait:
                        try? await Task.sleep(nanoseconds: 12_000_000)
                    case .send:
                        guard Self.hasAccess else { onIssue(.permission); return }
                        guard let current = Self.focusedWindow(pid),
                              gate.decision(now: ProcessInfo.processInfo.systemUptime,
                                            front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                            flags: CGEventSource.flagsState(.combinedSessionState),
                                            buttons: NSEvent.pressedMouseButtons,
                                            sameWindow: CFEqual(original, current)) == .send else { return }
                        guard let pair = Self.events(for: chord) else { onIssue(.unavailable); return }
                        guard prepare() else { return }
                        pair.down.postToPid(pid)
                        pair.up.postToPid(pid)
                        return
                    }
                }
            }
        }
    }

    static func events(for chord: KeyChord) -> (down: CGEvent, up: CGEvent)? {
        guard chord.isValid, let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: chord.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: chord.code, keyDown: false)
        else { return nil }
        // Apply the modifiers to this pair only. Never press or release the user's own modifiers.
        down.flags = chord.eventFlags
        up.flags = chord.eventFlags
        return (down, up)
    }
}
