import AppKit

// The field editor keeps its own UndoManager and keyboard shortcuts.
final class StudioWindow: NSWindow {
    let layoutID = UUID()
    weak var wheelModel: AppModel?

    override func sendEvent(_ event: NSEvent) {
        // Only the frontmost welcome window sees this local event. Never install an extra event tap.
        if event.type == .flagsChanged, isKeyWindow, attachedSheet == nil,
           let model = wheelModel, model.canPracticeLocally(with: event.modifierFlags) {
            model.preview(holdingTrigger: true)
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isKeyWindow, attachedSheet == nil, !(firstResponder is NSTextView),
              let editor = wheelModel, editor.acceptsWheelShortcuts, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "z", modifiers == .command || modifiers == [.command, .shift] {
            editor.restoreEdit(redo: modifiers.contains(.shift))
            return true
        }
        if key == "d", modifiers == .command {
            if !event.isARepeat { editor.duplicateAction() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
