import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum SelectionReader {
    static func eligible(enabled: Bool, preview: Bool, secure: Bool, ownApp: Bool,
                         trusted: Bool, excluded: Bool) -> Bool {
        enabled && !preview && !secure && !ownApp && trusted && !excluded
    }

    static func accepted(_ text: String?, protected: Bool, rangeLength: Int?) -> String? {
        guard !protected, let text, rangeLength.map({ (1...TextProcessor.maxBytes).contains($0) }) ?? true,
              (try? TextProcessor.validate(text)) != nil else { return nil }
        return text
    }

    /// Only called when a wheel is actually invoked, after resolving app exclusions.
    /// Never request the element's whole value or simulate a Copy command.
    @MainActor static func read(front: NSRunningApplication?, enabled: Bool, preview: Bool) -> String? {
        guard enabled, !preview, let front, !front.isTerminated else { return nil }
        let pid = front.processIdentifier
        guard pid > 0, eligible(enabled: enabled, preview: preview, secure: IsSecureEventInputEnabled(),
                                ownApp: pid == ProcessInfo.processInfo.processIdentifier,
                                trusted: AXIsProcessTrusted(), excluded: false) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.04)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.04)
        var subrole: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        guard [.success, .attributeUnsupported, .noValue].contains(status),
              subrole as? String != kAXSecureTextFieldSubrole as String else { return nil }
        var rangeValue: CFTypeRef?
        var length: Int?
        let rangeStatus = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue)
        if rangeStatus == .success, let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() {
            var range = CFRange()
            guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range),
                  (1...TextProcessor.maxBytes).contains(range.length) else { return nil }
            length = range.length
        } else if rangeStatus == .cannotComplete { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return accepted(selected as? String, protected: IsSecureEventInputEnabled(), rangeLength: length)
    }

    @MainActor static func requestPermission() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
