import AppKit
import SwiftUI
import Combine

/// A temporary, non-activating key panel keeps the user's original app in front.
@MainActor
final class ToolPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private var didClose: (() -> Void)?
    private let navigation = PassthroughSubject<Int, Never>()

    convenience init(store: Toolbox, section: ToolSection, point: NSPoint,
                     manage: @escaping (ToolSection) -> Void, closed: @escaping () -> Void) {
        self.init(point: point, title: "效率工具", size: CGSize(width: 514, height: 436), closed: closed) { panel, arrows in
            QuickToolRoot(store: store, section: section, arrows: arrows,
                          dismiss: { [weak panel] in panel?.dismissPanel() },
                          manage: { [weak panel] selected in
                panel?.dismissPanel()
                manage(selected)
            })
        }
    }

    init<Content: View>(point: NSPoint, title: String, size: CGSize, closed: @escaping () -> Void,
                        content: (ToolPanel, AnyPublisher<Int, Never>) -> Content) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let frame = Self.bounds(near: point, in: screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 680), size: size)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        didClose = closed
        self.title = "OrbitRing · " + title
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        isOpaque = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        hasShadow = true
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let root = content(self, navigation.eraseToAnyPublisher())
        let view = NSHostingView(rootView: root.frame(width: frame.width, height: frame.height))
        view.sizingOptions = []
        contentView = view
        setFrame(frame, display: false)
    }

    static func bounds(near point: CGPoint, in visibleFrame: CGRect,
                       size: CGSize = CGSize(width: 514, height: 436)) -> CGRect {
        let area = visibleFrame.insetBy(dx: 12, dy: 12)
        let width = min(size.width, area.width)
        let height = min(size.height, area.height)
        return CGRect(x: max(area.minX, min(area.maxX - width, point.x - width/2)),
                      y: max(area.minY, min(area.maxY - height, point.y - height + 44)),
                      width: width, height: height)
    }

    override func cancelOperation(_ sender: Any?) { dismissPanel() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if event.keyCode == 53 { dismissPanel(); return }
            if event.modifierFlags.intersection([.option, .shift, .control, .command]).isEmpty {
                if event.keyCode == 125 { navigation.send(1); return }
                if event.keyCode == 126 { navigation.send(-1); return }
            }
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, !isKeyWindow, attachedSheet == nil else { return }
            dismissPanel()
        }
    }

    func dismissPanel() {
        guard let callback = didClose else { return }
        didClose = nil
        orderOut(nil)
        contentView = nil
        callback()
    }
}

private struct QuickToolRoot: View {
    let store: Toolbox
    @State var section: ToolSection
    let arrows: AnyPublisher<Int, Never>
    let dismiss: () -> Void
    let manage: (ToolSection) -> Void

    var body: some View {
        ToolBrowser(store: store, section: $section, arrows: arrows, dismissPanel: dismiss, manage: { manage(section) })
            .padding(19)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.line))
            .foregroundStyle(Color.ink)
            .font(.system(size: 13))
            .tint(Color.accent)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.colorScheme, .light)
    }
}
