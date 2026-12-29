import AppKit
import Carbon.HIToolbox

/// Register only the local chords that were explicitly assigned. No keyboard event stream.
@MainActor
final class SceneShortcuts {
    static let searchID = 10 // scene slots are 1...9
    private static let signature: OSType = 0x4F525343 // ORSC
    private static let keys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                               kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    private var handler: EventHandlerRef?
    private var registrations: [Int: EventHotKeyRef] = [:]
    var fire: (Int) -> Void = { _ in }

    private func register(_ number: Int) -> EventHotKeyRef? {
        let key: Int
        let modifiers: Int
        switch number {
        case 1...9: key = Self.keys[number - 1]; modifiers = controlKey | optionKey
        case Self.searchID: key = kVK_Space; modifiers = controlKey | shiftKey
        default: return nil
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(number))
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers),
                                         id, GetApplicationEventTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }

    func available(_ number: Int) -> Bool {
        guard (1...9).contains(number) else { return false }
        if registrations[number] != nil { return true }
        guard let ref = register(number) else { return false }
        UnregisterEventHotKey(ref)
        return true
    }

    func update(_ requested: Set<Int>) -> Set<Int> {
        for key in Set(registrations.keys).subtracting(requested) {
            if let ref = registrations.removeValue(forKey: key) { UnregisterEventHotKey(ref) }
        }
        guard !requested.isEmpty else { return [] }
        if handler == nil {
            // A release produces one action even if the digit was held down.
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID(signature: 0, id: 0)
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               numericCast(MemoryLayout<EventHotKeyID>.size), nil, &id)
                guard status == noErr else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    let registry = Unmanaged<SceneShortcuts>.fromOpaque(context).takeUnretainedValue()
                    guard id.signature == SceneShortcuts.signature, registry.registrations[Int(id.id)] != nil
                    else { return OSStatus(eventNotHandledErr) }
                    registry.fire(Int(id.id))
                    return OSStatus(noErr)
                }
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard result == noErr else { return requested }
        }
        for key in requested where registrations[key] == nil { registrations[key] = register(key) }
        return requested.subtracting(registrations.keys)
    }

    func stop() {
        _ = update([])
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
