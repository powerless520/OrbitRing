import AppKit

// The field editor keeps its own UndoManager and keyboard shortcuts.
final class StudioWindow: NSWindow {
    private(set) var layoutID = UUID()
    weak var wheelModel: AppModel?
    private var interacted = false

    // Only an untouched wheel editor can survive a rapid close/reopen.
    func endSession() -> Bool {
        layoutID = UUID()
        defer { wheelModel = nil }
        guard !interacted, let wheelModel, wheelModel.canReuseStudio,
              attachedSheet == nil, childWindows?.isEmpty != false,
              !styleMask.contains(.fullScreen), !isMiniaturized, !isZoomed,
              level == .normal, !inLiveResize else { return false }
        // Restoring a custom window size can automatically focus a field
        // before any input. Never carry composition or undo state across closes.
        if let text = firstResponder as? NSTextView {
            guard text.isFieldEditor, !text.hasMarkedText(),
                  text.undoManager?.canUndo != true, text.undoManager?.canRedo != true else { return false }
        }
        // Resigning the field editor can itself commit an edit.
        return makeFirstResponder(nil) && !(firstResponder is NSTextView) && wheelModel.canReuseStudio
    }

    override func sendEvent(_ event: NSEvent) {
        if !interacted {
            switch event.type {
            case .leftMouseDown:
                let close = standardWindowButton(.closeButton)
                interacted = close.map { !$0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? true
            case .keyDown:
                interacted = !event.modifierFlags.contains(.command) || event.charactersIgnoringModifiers?.lowercased() != "w"
            case .leftMouseDragged, .rightMouseDown, .otherMouseDown: interacted = true
            default: break
            }
        }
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
