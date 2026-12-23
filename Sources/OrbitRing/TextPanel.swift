import SwiftUI

@MainActor
final class TextPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private var callback: (() -> Void)?
    private var showingTranslation = false

    init(store: Toolbox, request: TextRequest, point: CGPoint, closed: @escaping () -> Void) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let frame = ToolPanel.bounds(near: point, in: screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 980, height: 700),
                                     size: CGSize(width: 625, height: 516))
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        callback = closed
        title = "OrbitRing · 划词工具"
        appearance = NSAppearance(named: .aqua)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let workbench = TextWorkbench(store: store, request: request, close: { [weak self] in
            self?.dismissPanel()
        }, changedTranslation: { [weak self] active in
            self?.showingTranslation = active
        })
        let view = NSHostingView(rootView: workbench
            .padding(21).frame(width: frame.width, height: frame.height)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 18))
            .foregroundStyle(Color.ink).font(.system(size: 13))
            .tint(Color.accent).environment(\.colorScheme, .light)
            .environment(\.locale, Locale(identifier: "zh_CN")))
        view.sizingOptions = []
        contentView = view
        setFrame(frame, display: false)
    }

    override func cancelOperation(_ sender: Any?) { dismissPanel() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, !showingTranslation,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            dismissPanel()
            return
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, !isKeyWindow, attachedSheet == nil, !showingTranslation,
                  childWindows?.contains(where: { $0.isKeyWindow }) != true else { return }
            dismissPanel()
        }
    }

    func dismissPanel() {
        guard let callback else { return }
        self.callback = nil
        orderOut(nil)
        contentView = nil
        callback()
    }
}
