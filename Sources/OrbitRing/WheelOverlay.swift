import AppKit
import SwiftUI

private final class OrbitPanel: NSPanel {
    var testing = false
    override var canBecomeKey: Bool { testing }
    override var canBecomeMain: Bool { false }
    var handleEvent: ((NSEvent) -> Bool)?
    override func sendEvent(_ event: NSEvent) {
        if handleEvent?(event) != true { super.sendEvent(event) }
    }
}

@MainActor
final class WheelOverlay: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var aim = WheelGesture.Aim()
    let highlight = WheelHighlight()
    @Published private(set) var held = false
    private var panel: OrbitPanel?
    private let recentPanel = WindowReuse<OrbitPanel>(lifetime: 2)
    private weak var liveHost: NSView?
    private var finish: ((RingAction?) -> Void)?
    private var gesture: WheelGesture?
    private(set) var previewMargin = 0.0
    let timing = GestureTiming()
    private var tracksHighlight = false
    private var config: Configuration?
    private var dwell: DispatchWorkItem?
    private let audio: RingAudio
    private let guide = WindowGuide()
    private var plan: WindowPlan?
    private(set) var isPreview = false

    init(audio: RingAudio) {
        self.audio = audio
        super.init()
    }

    private func makePanel(frame: NSRect, preview: Bool) -> OrbitPanel {
        let window = timing.creatingPanel {
            OrbitPanel(contentRect: frame, styleMask: preview ? [.borderless] : [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
        }
        window.testing = preview
        window.ignoresMouseEvents = !preview
        window.acceptsMouseMovedEvents = preview
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.level = .popUpMenu
        return window
    }

    func present(at point: NSPoint, config: Configuration, items: [RingAction], preview: Bool, plan: WindowPlan? = nil,
                 quick: Bool = false, releasedAt: NSPoint? = nil, holdingTrigger: Bool = false, projectName: String? = nil,
                 completion: @escaping (RingAction?) -> Void) {
        dismiss()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else {
            completion(nil)
            return
        }
        let frame = screen.frame
        let state = WheelGesture(items: items, size: config.size, origin: point, frame: screen.visibleFrame, preview: preview, settings: config.gestures)
        if let releasedAt {
            // A completed flick needs no window, animation, hover sound or dwell timer.
            let blocked = config.boundaryDegrees.map { threshold in
                GesturePractice.blocks(threshold, margin: GesturePractice.margin(
                    dx: releasedAt.x - state.center.x, dy: state.center.y - releasedAt.y, count: items.count))
            } ?? false
            let choice = blocked ? nil : state.directSelection(at: releasedAt)
            if choice == nil { audio.cancel() } else { audio.confirm() }
            if choice != nil { timing.dispatch() }
            completion(choice)
            return
        }
        var active = config
        active.size = state.size
        if state.center != point { active.gestures.continuous = false }
        self.config = active
        tracksHighlight = config.look.theme != .graphite && config.look.motion != .off &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        self.plan = plan
        guide.hide()
        isPreview = preview
        finish = completion
        aim = .init()
        highlight.clear()
        held = preview && holdingTrigger
        gesture = state
        let center = state.center
        let half = state.span / 2 + 36
        let rect = preview ? frame : NSRect(x: center.x - half, y: center.y - half,
                                            width: half * 2, height: half * 2)
        if preview { recentPanel.discard() }
        let window = recentPanel.take() ?? makePanel(frame: rect, preview: preview)
        if window.frame != rect { window.setFrame(rect, display: false) }
        window.delegate = self
        let ringPosition = CGPoint(x: center.x - rect.minX, y: rect.maxY - center.y)
        let stage = Stage(overlay: self, config: active, items: items,
                          preview: preview, quick: quick, point: ringPosition, bounds: rect.size, projectName: projectName)
        let host: NSHostingView<Stage>
        if timing.enabled && !preview {
            let timed = TimedStageHost(rootView: stage)
            timed.onFirstDraw = { [weak self, weak window, weak timed] in
                guard let self, let window, window === self.panel, let timed, timed === self.liveHost else { return }
                self.timing.firstDraw()
            }
            host = timed
        } else {
            host = NSHostingView(rootView: stage)
        }
        panel = window
        if preview {
            window.contentView = host
            window.setFrame(rect, display: false)
            window.handleEvent = { [weak self] event in self?.handlePreview(event) ?? false }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            // The panel keeps only an empty AppKit container between gestures.
            // Its size and the entire SwiftUI tree belong to this invocation.
            host.sizingOptions = []
            host.frame = NSRect(origin: .zero, size: rect.size)
            liveHost = host
            if window.contentView == nil { window.contentView = NSView(frame: host.frame) }
            window.contentView?.addSubview(host)
            timing.orderingPanel { window.orderFrontRegardless() }
        }
        audio.open()
    }

    private func handlePreview(_ event: NSEvent) -> Bool {
        guard let config else { return false }
        switch event.type {
        case .keyDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            dismiss()
        case .mouseMoved, .leftMouseDragged:
            move(to: NSEvent.mouseLocation)
        case .leftMouseDown: break
        case .leftMouseUp:
            release(at: NSEvent.mouseLocation, previewClick: true)
        case .flagsChanged:
            let modifiers = event.modifierFlags.intersection([.option, .control, .shift, .command])
            guard config.trigger.button == nil else { dismiss(); return true }
            let wanted = NSEvent.ModifierFlags(rawValue: UInt(config.trigger.flags.rawValue))
            if !modifiers.isSubset(of: wanted) { dismiss() }
            else if modifiers == wanted { held = true }
            else if held { release(at: NSEvent.mouseLocation) }
        default: return false
        }
        return true
    }

    func move(to point: NSPoint) {
        guard panel != nil, let config, var state = gesture else { return }
        let previous = aim
        let now = ProcessInfo.processInfo.systemUptime
        state.trackOnScreen(point, time: now)
        gesture = state
        if previous != state.aim {
            aim = state.aim
            if let item = state.selection, item.kind == .window, let placement = item.placement, let plan {
                guide.show(placement, plan: plan, config: config, demo: isPreview)
            } else { guide.hide() }
            dwell?.cancel()
            dwell = nil
            if let index = aim.feedbackIndex(after: previous, in: state.items) {
                audio.hover(index)
                if config.haptics {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
        }
        if dwell == nil, let delay = state.nextWakeDelay(at: now) {
            let item = DispatchWorkItem { [weak self] in
                self?.dwell = nil
                self?.move(to: NSEvent.mouseLocation)
            }
            dwell = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.01, execute: item)
        }
        if tracksHighlight && aim.root != nil {
            highlight.update(point, center: state.center, size: state.size)
        } else { highlight.clear() }
    }

    func release(at point: NSPoint, previewClick: Bool = false) {
        // Resolve the final pointer position without drawing a frame or playing a second hover cue.
        guard var released = gesture else { return }
        released.trackOnScreen(point, time: ProcessInfo.processInfo.systemUptime, releasing: true)
        if previewClick, released.selection == nil, released.aim.target(in: released.items)?.kind == .group {
            move(to: point)
            return
        }
        guard isPreview || config?.boundaryDegrees != nil else { close(with: released.selection); return }
        let margin = GesturePractice.margin(dx: point.x - released.center.x, dy: released.center.y - point.y, count: released.items.count)
        if isPreview { previewMargin = margin }
        let blocked = !isPreview && released.aim.leaf == nil &&
            GesturePractice.blocks(config?.boundaryDegrees ?? 0, margin: margin)
        close(with: blocked ? nil : released.selection)
    }

    func dismiss() { close(with: nil) }
    func discardRecentPanel() { recentPanel.discard() }

    func notice(_ message: String) { guide.notice(message) }
    func hideNotice() { guide.hide() }

    func windowDidResignKey(_ notification: Notification) {
        if isPreview { dismiss() }
    }

    private func close(with action: RingAction?) {
        guard let window = panel, let completion = finish else { return }
        panel = nil
        guide.hide()
        plan = nil
        finish = nil
        dwell?.cancel()
        dwell = nil
        gesture = nil
        config = nil
        isPreview = false
        window.handleEvent = nil
        window.delegate = nil
        window.orderOut(nil)
        if window.testing {
            window.contentView = nil
        } else {
            liveHost?.removeFromSuperview()
            liveHost = nil
            recentPanel.store(window)
        }
        if action != nil { audio.confirm() } else { audio.cancel() }
        if action != nil && !window.testing { timing.dispatch() }
        completion(action)
    }
}

// AppKit may wait for another event before sending windowDidUpdate. Observe
// the first drawing pass directly, without forcing a layout or display.
private final class TimedStageHost: NSHostingView<Stage> {
    var onFirstDraw: (() -> Void)?
    override func viewWillDraw() {
        if let callback = onFirstDraw, window?.isVisible == true {
            onFirstDraw = nil
            callback()
        }
        super.viewWillDraw()
    }
}

private struct Stage: View {
    @ObservedObject var overlay: WheelOverlay
    let config: Configuration
    let items: [RingAction]
    let preview: Bool
    let quick: Bool
    let point: CGPoint
    let bounds: CGSize
    let projectName: String?

    private var instruction: String {
        if overlay.held { return "试用中   ·   移动选择，松键体验   ·   Esc 退出" }
        if config.trigger.button != nil { return "试用中   ·   移动选择，左键体验   ·   Esc 退出" }
        return "试用中   ·   按住 \(config.trigger.title) 或点击选择   ·   Esc 退出"
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if preview {
                Color.ink.opacity(0.31)
                let span = WheelGesture.diameter(config.size, items: items)
                let below = point.y + span/2 + 40
                let above = point.y - span/2 - 40
                Text(instruction)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Color.ink.opacity(0.93), in: Capsule())
                    .position(x: min(bounds.width - 215, max(215, point.x)),
                              y: below < bounds.height - 28 ? below : max(25, above))
            }
            RingView(config: config, items: items, size: config.size,
                     active: overlay.aim.outsideFan ? nil : overlay.aim.root,
                     mode: preview ? .preview : .live, branch: overlay.aim.branch,
                     leaf: overlay.aim.leaf, crossing: overlay.aim.crossing, previewHeld: overlay.held, highlight: overlay.highlight, projectName: projectName)
                .modifier(RingEntrance(look: config.look, live: !preview, instant: quick))
                .position(point)
        }
        .frame(width: bounds.width, height: bounds.height)
    }
}
