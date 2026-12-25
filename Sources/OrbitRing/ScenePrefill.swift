import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Only an explicitly authorized, newly launched local application may receive text.
struct ScenePrefill {
    let problem: @MainActor (String) -> SceneCheck.Problem?
    let launch: @MainActor (String, String) async throws -> Outcome

    enum Outcome: Equatable {
        case filled, existingApp, focusChanged, notEmpty, unsupported, unavailable, timedOut, uncertain

        var message: String {
            switch self {
            case .filled: return "已预填，未发送。"
            case .existingApp: return "无法确认新应用实例，已跳过预填。请手动复制。"
            case .focusChanged: return "焦点已改变，已停止预填。请手动复制。"
            case .notEmpty: return "输入框已有内容，已保留原文。请手动复制。"
            case .unsupported: return "未找到可安全填写的输入框。请手动复制。"
            case .unavailable: return "权限或应用设置已改变，已停止预填。"
            case .timedOut: return "等待空白输入框超时。请手动复制。"
            case .uncertain: return "无法确认写入结果，请检查目标输入框。"
            }
        }
    }

    static let live = system { _ in true }

    static func system(allow: @escaping @MainActor (String) -> Bool) -> Self {
        let check: @MainActor (String) -> SceneCheck.Problem? = { path in
            guard let id = Bundle(path: path)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  allow(id) else { return .excluded }
            return AXIsProcessTrusted() ? nil : .permission
        }
        return Self(problem: check, launch: { path, text in
            try Task.checkCancellation()
            guard check(path) == nil else { return .unavailable }
            let workspace = NSWorkspace.shared
            let existing = Set(workspace.runningApplications.map(\.processIdentifier))
            let previous = workspace.frontmostApplication?.processIdentifier
            let url = URL(fileURLWithPath: path)
            let options = NSWorkspace.OpenConfiguration()
            options.createsNewApplicationInstance = true
            let app = try await workspace.openApplication(at: url, configuration: options)
            let pid = app.processIdentifier
            guard pid > 0, !existing.contains(pid), pid != ProcessInfo.processInfo.processIdentifier,
                  app.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path,
                  let id = app.bundleIdentifier, id == Bundle(url: url)?.bundleIdentifier else { return .existingApp }

            let target = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(target, 0.05)
            var activated = false
            @MainActor func safe() -> Bool {
                !app.isTerminated && AXIsProcessTrusted() && !IsSecureEventInputEnabled() && allow(id)
            }
            return try await attempt(text: text, probe: { () -> Probe<Field> in
                guard safe() else { return .reject(.unavailable) }
                let front = workspace.frontmostApplication?.processIdentifier
                guard front == pid else {
                    return !activated && front == previous ? .waiting : .reject(.focusChanged)
                }
                activated = true
                return Field.focused(in: target, pid: pid)
            }, write: { field, value in
                field.insert(value) {
                    safe() && workspace.frontmostApplication?.processIdentifier == pid && app.isActive
                }
            })
        })
    }

    enum Probe<Field> {
        case waiting, ready(Field), reject(Outcome)
    }

    static func supports(role: String, subrole: String?) -> Bool {
        guard role == kAXTextFieldRole as String || role == kAXTextAreaRole as String else { return false }
        // Reject secure, search and other specialized inputs before requesting any text attributes.
        return subrole == nil || subrole == "AXUnknown"
    }

    /// Require two matching observations. Once a field has focus, never switch to another.
    @MainActor
    static func attempt<Field: Equatable>(text: String,
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        sleep: (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) },
        probe: () -> Probe<Field>, write: (Field, String) -> Outcome) async throws -> Outcome {
        guard !PluginManifest.unsafe(text), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return .unsupported }
        let deadline = now() + 5
        var candidate: Field?
        while now() < deadline {
            try Task.checkCancellation()
            switch probe() {
            case .waiting:
                guard candidate == nil else { return .focusChanged }
                try await sleep(100_000_000)
            case .reject(let reason): return reason
            case .ready(let field):
                if let candidate {
                    guard candidate == field else { return .focusChanged }
                    guard now() < deadline else { return .timedOut }
                    try Task.checkCancellation()
                    return write(field, text)
                }
                candidate = field
                try await sleep(150_000_000)
            }
        }
        return .timedOut
    }

    private struct Field: Equatable {
        let window: AXUIElement
        let element: AXUIElement

        static func == (lhs: Self, rhs: Self) -> Bool {
            CFEqual(lhs.window, rhs.window) && CFEqual(lhs.element, rhs.element)
        }

        static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value
        }

        static func child(_ parent: AXUIElement, _ key: String, pid: pid_t) -> AXUIElement? {
            guard let raw = attribute(parent, key), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            let element = raw as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.05)
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return nil }
            return element
        }

        static func focused(in app: AXUIElement, pid: pid_t) -> Probe<Self> {
            guard let window = child(app, kAXFocusedWindowAttribute, pid: pid),
                  let field = child(app, kAXFocusedUIElementAttribute, pid: pid) else { return .waiting }
            guard attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole as String,
                  attribute(window, kAXMinimizedAttribute) as? Bool == false,
                  let owner = child(field, kAXWindowAttribute, pid: pid), CFEqual(window, owner),
                  attribute(field, kAXFocusedAttribute) as? Bool == true,
                  attribute(field, kAXEnabledAttribute) as? Bool == true,
                  let role = attribute(field, kAXRoleAttribute) as? String else { return .reject(.unsupported) }
            var subrole: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
            guard status == .noValue || status == .attributeUnsupported || (status == .success && subrole is String),
                  ScenePrefill.supports(role: role, subrole: subrole as? String) else { return .reject(.unsupported) }
            var writable = DarwinBoolean(false)
            guard AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
                  writable.boolValue, let count = attribute(field, kAXNumberOfCharactersAttribute) as? Int
            else { return .reject(.unsupported) }
            guard count == 0 else { return .reject(.notEmpty) }
            return .ready(Self(window: window, element: field))
        }

        func insert(_ text: String, stillActive: () -> Bool) -> Outcome {
            // Insert at an empty selection. Never replace a field's entire value or send keystrokes.
            guard Self.attribute(element, kAXFocusedAttribute) as? Bool == true,
                  let raw = Self.attribute(element, kAXSelectedTextRangeAttribute),
                  CFGetTypeID(raw) == AXValueGetTypeID() else { return .focusChanged }
            var range = CFRange()
            guard AXValueGetValue(raw as! AXValue, .cfRange, &range), range.location == 0, range.length == 0,
                  Self.attribute(element, kAXNumberOfCharactersAttribute) as? Int == 0 else { return .notEmpty }
            guard !Task.isCancelled, stillActive() else { return .focusChanged }
            let result = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString)
            return result == .success ? .filled : .uncertain
        }
    }
}
