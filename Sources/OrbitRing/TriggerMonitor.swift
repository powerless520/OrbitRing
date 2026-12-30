import AppKit
import CoreGraphics

enum TriggerKey: String, CaseIterable, Codable, Identifiable {
    case option, control, shift, optionCommand
    case optionControl, optionShift, controlShift, controlCommand, shiftCommand
    case optionControlShift, optionControlCommand, optionShiftCommand, controlShiftCommand
    case middle, side1, side2

    var id: String { rawValue }
    var button: Int? {
        switch self {
        case .middle: return 2
        case .side1: return 3
        case .side2: return 4
        default: return nil
        }
    }
    var title: String {
        switch self {
        case .middle: return "鼠标中键"
        case .side1: return "鼠标侧键 1"
        case .side2: return "鼠标侧键 2"
        default: return glyph + " " + label
        }
    }
    var flags: CGEventFlags {
        switch self {
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .shift: return .maskShift
        case .optionCommand: return [.maskAlternate, .maskCommand]
        case .optionControl: return [.maskAlternate, .maskControl]
        case .optionShift: return [.maskAlternate, .maskShift]
        case .controlShift: return [.maskControl, .maskShift]
        case .controlCommand: return [.maskControl, .maskCommand]
        case .shiftCommand: return [.maskShift, .maskCommand]
        case .optionControlShift: return [.maskAlternate, .maskControl, .maskShift]
        case .optionControlCommand: return [.maskAlternate, .maskControl, .maskCommand]
        case .optionShiftCommand: return [.maskAlternate, .maskShift, .maskCommand]
        case .controlShiftCommand: return [.maskControl, .maskShift, .maskCommand]
        case .middle, .side1, .side2: return []
        }
    }
}

private extension CGEventFlags {
    var modifiers: CGEventFlags {
        intersection([.maskAlternate, .maskControl, .maskCommand, .maskShift, .maskSecondaryFn])
    }
}

enum TriggerPermission {
    case ready, inputMonitoring, accessibility

    static func check(_ trigger: TriggerKey, input: Bool, accessibility: @autoclosure () -> Bool) -> Self {
        guard input else { return .inputMonitoring }
        if trigger.button != nil && !accessibility() { return .accessibility }
        return .ready
    }
}

/// A cancelled shortcut must return to neutral before another hold can start.
struct HoldGesture {
    enum Effect { case none, arm, show, disarm, cancel, release }
    private enum Phase { case idle, pending, visible, blocked }
    private var phase = Phase.idle
    private(set) var captured = false

    func stillHeld(trigger: TriggerKey, flags: CGEventFlags, buttons: Int,
                   physicalButton: (Int) -> Bool) -> Bool {
        if let button = trigger.button {
            // The session tap consumes our down event. Check the physical button independently.
            return captured && flags.isEmpty && buttons & ~(1 << button) == 0 && physicalButton(button)
        }
        return flags == trigger.flags && buttons == 0
    }

    mutating func flagsChanged(_ flags: CGEventFlags, trigger: TriggerKey) -> Effect {
        guard trigger.button == nil else { return .none }
        let held = flags.modifiers
        if phase == .blocked {
            if held.isEmpty { phase = .idle }
            return .none
        }
        guard held.isSubset(of: trigger.flags) else { return interrupt(block: true) }
        if held == trigger.flags {
            guard phase == .idle else { return .none }
            phase = .pending
            return .arm
        }
        // A partial chord can be the beginning of a hold or its first release.
        if phase == .idle { return .none }
        let effect: Effect = phase == .visible ? .release : .disarm
        phase = held.isEmpty ? .idle : .blocked
        return effect
    }

    mutating func buttonChanged(down: Bool) -> Effect {
        if down {
            guard phase == .idle else { return .none }
            captured = true
            phase = .pending
            return .arm
        }
        defer { phase = .idle; captured = false }
        switch phase {
        case .pending: return .disarm
        case .visible: return .release
        case .idle, .blocked: return .none
        }
    }

    mutating func delayElapsed() -> Effect {
        guard phase == .pending else { return .none }
        phase = .visible
        return .show
    }

    mutating func interrupt(block: Bool) -> Effect {
        if !block { captured = false }
        defer { phase = block ? .blocked : .idle }
        switch phase {
        case .visible: return .cancel
        case .pending: return .disarm
        case .idle, .blocked: return .none
        }
    }
}

/// System sleep, display sleep and an inactive login session can overlap.
/// Each matching wake only releases its own reason for suspending input.
struct WorkspaceSuspension {
    static let wakeForSleep: [Notification.Name: Notification.Name] = [
        NSWorkspace.willSleepNotification: NSWorkspace.didWakeNotification,
        NSWorkspace.screensDidSleepNotification: NSWorkspace.screensDidWakeNotification,
        NSWorkspace.sessionDidResignActiveNotification: NSWorkspace.sessionDidBecomeActiveNotification
    ]
    private var waitingFor = Set<Notification.Name>()
    var active: Bool { !waitingFor.isEmpty }

    mutating func changed(_ name: Notification.Name) -> Bool {
        let before = active
        if let wake = Self.wakeForSleep[name] { waitingFor.insert(wake) }
        else { waitingFor.remove(name) }
        return active != before
    }

    static func observe(_ observer: NSObject, selector: Selector, in center: NotificationCenter) {
        for (sleep, wake) in wakeForSleep {
            center.addObserver(observer, selector: selector, name: sleep, object: nil)
            center.addObserver(observer, selector: selector, name: wake, object: nil)
        }
    }
}

struct ConnectionRetry {
    private var seconds: TimeInterval = 2

    mutating func next() -> TimeInterval {
        defer { seconds = min(30, seconds * 2) }
        return seconds
    }

    mutating func reset() { seconds = 2 }
}

@MainActor
final class TriggerMonitor: NSObject {
    var trigger: TriggerKey = .option {
        didSet {
            guard oldValue != trigger else { return }
            disconnect()
            recheck()
        }
    }
    var delay: Double = 0.2
    var quickFlick = false
    var interruptDelivery: () -> Void = {}
    var fileDragRequested: () -> Void = {}
    var onConnection: (TriggerPermission) -> Void = { _ in }
    private var probeTimer: Timer?
    private var probeStart: TimeInterval?
    private var probePID: pid_t?
    private var probeProblem: String?
    private var probeResult: ((String) -> Void)?
    var diagnosing: Bool { probeResult != nil }

    func diagnose(_ result: @escaping (String) -> Void) {
        if diagnosing { finishProbe("已取消试按。"); return }
        guard isEnabled, !suspended else { result("监听已暂停，请先恢复监听。"); return }
        switch permission {
        case .inputMonitoring: result("请先在系统设置中允许输入监控。"); return
        case .accessibility: result("鼠标触发需要辅助功能权限。"); return
        case .ready: break
        }
        guard isListening else { result("正在重新连接监听，请稍后再试。"); return }
        guard !gesture.captured else { result("请松开鼠标按键后再试。"); return }
        cancel()
        probeResult = result
        probeTimer = timer(after: 12) { monitor in
            monitor.finishProbe(monitor.probeStart == nil ? "未检测到触发，请核对当前触发键。" : "试按超时，请松开触发键。")
        }
        contextChanged()
    }

    private func finishProbe(_ text: String) {
        guard let result = probeResult else { return }
        probeTimer?.invalidate()
        probeTimer = nil
        probeResult = nil
        probeStart = nil
        probePID = nil
        probeProblem = nil
        cancel()
        contextChanged()
        DispatchQueue.main.async { result(text) }
    }

    private func observeProbe(_ type: CGEventType, event: CGEvent) {
        let down: Bool
        let up: Bool
        let flags = event.flags.modifiers
        if let button = trigger.button {
            let matches = (type == .otherMouseDown || type == .otherMouseUp) &&
                event.getIntegerValueField(.mouseEventButtonNumber) == Int64(button)
            down = matches && type == .otherMouseDown
            up = matches && type == .otherMouseUp
        } else {
            down = type == .flagsChanged && flags.isSuperset(of: trigger.flags)
            up = type == .flagsChanged && !down
        }
        let app = NSWorkspace.shared.frontmostApplication
        let now = ProcessInfo.processInfo.systemUptime
        if down && probeStart == nil {
            probeStart = now
            probePID = app?.processIdentifier
            if app?.bundleIdentifier == nil { probeProblem = "无法识别当前应用。" }
            else if layoutDiameter(app?.bundleIdentifier) == nil { probeProblem = "当前应用已停用轮盘，请检查应用规则。" }
        }
        guard let start = probeStart else { return }
        if app?.processIdentifier != probePID { probeProblem = "试按期间前台应用发生变化。" }
        if type == .keyDown || type == .leftMouseDown || type == .rightMouseDown || type == .scrollWheel ||
            (type == .otherMouseDown && !down) || !flags.isSubset(of: trigger.flags) {
            probeProblem = "其他按键或鼠标操作打断了长按。"
        }
        if up {
            let ms = Int((now - start) * 1000)
            finishProbe(probeProblem ?? (now - start < delay ?
                "仅按住 \(ms) 毫秒，长按需 \(Int(delay * 1000)) 毫秒。" :
                "已检测到长按 \(ms) 毫秒。可用「试用轮盘」练习方向。"))
        }
    }

    private var retry = ConnectionRetry()
    var contextChanged: () -> Void = {}
    private var suspension = WorkspaceSuspension()
    var suspended: Bool { suspension.active }
    var diameter: CGFloat = 330
    var onArm: (NSRunningApplication?) -> Void = { _ in }
    var layoutDiameter: (String?) -> CGFloat? = { _ in 330 }
    private var wheelSpan: CGFloat = 330
    private var flick: Flick?
    private var frontPID: pid_t?
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { recheck() } else { disconnect() }
            contextChanged()
        }
    }
    private let permissionCheck: @MainActor (TriggerKey) -> TriggerPermission
    var permission: TriggerPermission { permissionCheck(trigger) }
    var isListening: Bool {
        guard let tap, CFMachPortIsValid(tap) else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    private let onShow: (NSPoint, Bool, NSPoint?) -> Void
    private let onMove: (NSPoint) -> Void
    private let onRelease: (NSPoint) -> Void
    private let onCancel: () -> Void
    private var started = false
    private var tap: CFMachPort?
    private var retryTimer: Timer?
    private var gestureTimer: Timer?
    private var gesture = HoldGesture()
    private var stillHeld: Bool {
        gesture.stillHeld(trigger: trigger, flags: currentFlags, buttons: NSEvent.pressedMouseButtons) { number in
            guard let button = CGMouseButton(rawValue: UInt32(number)) else { return false }
            return CGEventSource.buttonState(.hidSystemState, button: button)
        }
    }
    private var lastPoint = NSPoint.zero
    private var mismatchedFrames = 0
    private var currentFlags: CGEventFlags {
        CGEventSource.flagsState(.combinedSessionState).modifiers
    }

    init(onShow: @escaping (NSPoint, Bool, NSPoint?) -> Void, onMove: @escaping (NSPoint) -> Void,
         onRelease: @escaping (NSPoint) -> Void, onCancel: @escaping () -> Void,
         permissionCheck: @escaping @MainActor (TriggerKey) -> TriggerPermission = {
             .check($0, input: CGPreflightListenEventAccess(), accessibility: KeySender.hasAccess)
         }) {
        self.permissionCheck = permissionCheck
        self.onShow = onShow
        self.onMove = onMove
        self.onRelease = onRelease
        self.onCancel = onCancel
        super.init()
    }

    deinit {
        if let tap { CFMachPortInvalidate(tap) }
        retryTimer?.invalidate()
        gestureTimer?.invalidate()
    }

    func start() {
        if !started {
            started = true
            let center = NSWorkspace.shared.notificationCenter
            center.addObserver(self, selector: #selector(frontAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
            WorkspaceSuspension.observe(self, selector: #selector(workspaceChanged(_:)), in: center)
        }
        connect()
    }

    func stop() {
        started = false
        suspension = WorkspaceSuspension()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        disconnect()
    }

    @objc func workspaceChanged(_ notification: Notification) {
        guard suspension.changed(notification.name) else { return }
        if suspended { disconnect() } else { recheck() }
        contextChanged()
    }
    @objc private func frontAppChanged(_ notification: Notification) {
        contextChanged()
        interruptDelivery()
        if probeStart != nil { probeProblem = "试按期间前台应用发生变化。" }
        if gestureTimer != nil, NSWorkspace.shared.frontmostApplication?.processIdentifier != frontPID { cancel() }
    }

    func cancel() {
        apply(gesture.interrupt(block: trigger.button == nil ? !currentFlags.isEmpty : gesture.captured))
    }

    private func lostHold() {
        if trigger.button != nil { apply(gesture.interrupt(block: false)) }
        else { cancel() }
    }

    func recheck() {
        retry.reset()
        // A tap may remain enabled briefly after the user revokes access in Settings.
        if isListening && permission != .ready { disconnect() }
        connect()
    }

    private func retryLater() {
        let interval = retry.next()
        retryTimer = timer(after: interval) { $0.connect() }
        retryTimer?.tolerance = min(1, interval * 0.1)
    }

    private func disconnect() {
        finishProbe("监听状态已改变，请重新试按。")
        interruptDelivery()
        retryTimer?.invalidate()
        retryTimer = nil
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        apply(gesture.interrupt(block: false))
    }

    private func connect() {
        guard started, isEnabled, !suspended, !isListening else { return }
        disconnect()
        let access = permission
        defer { onConnection(access) }
        guard access == .ready else { retryLater(); return }
        var events: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .scrollWheel,
                                     .leftMouseDown, .rightMouseDown, .otherMouseDown]
        if trigger.button != nil { events += [.otherMouseUp, .otherMouseDragged] }
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        // The tap source runs only on the main run loop. Never read key codes or characters.
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                let consume = MainActor.assumeIsolated {
                    let monitor = Unmanaged<TriggerMonitor>.fromOpaque(context).takeUnretainedValue()
                    return monitor.receive(type, event: event)
                }
                if consume { return nil }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: trigger.button == nil ? .listenOnly : .defaultTap,
            eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            retryLater()
            return
        }
        tap = port
        cancel()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        if isListening {
            // A tap can become invalid without macOS delivering a disabled event.
            retry.reset()
            retryTimer = timer(after: 10, repeats: true) { monitor in
                if !monitor.isListening || monitor.permission != .ready {
                    monitor.disconnect()
                    monitor.connect()
                }
            }
            retryTimer?.tolerance = 2
        } else {
            retryLater()
        }
    }

    private func receive(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            disconnect()
            connect()
            return false
        }
        if diagnosing {
            observeProbe(type, event: event)
            return false
        }
        if FrozenCapture.active { return false }
        if type == .flagsChanged, event.flags.modifiers == .maskAlternate, NSEvent.pressedMouseButtons == 1 {
            DispatchQueue.main.async { [weak self] in self?.fileDragRequested() }
        }
        if type != .flagsChanged && type != .keyUp && type != .otherMouseDragged { interruptDelivery() }
        if let button = trigger.button {
            if type == .otherMouseDown || type == .otherMouseUp || type == .otherMouseDragged,
               event.getIntegerValueField(.mouseEventButtonNumber) == Int64(button) {
                if type == .otherMouseDown {
                    // A new down before the previous up also means the previous release was lost.
                    if gesture.captured { lostHold() }
                    guard event.flags.modifiers.isEmpty,
                          NSEvent.pressedMouseButtons & ~(1 << button) == 0 else { return false }
                    apply(gesture.buttonChanged(down: true))
                } else if type == .otherMouseUp && gesture.captured {
                    if !event.flags.modifiers.isEmpty { cancel() }
                    finishInput(gesture.buttonChanged(down: false), event: event)
                    return true
                }
                return gesture.captured
            }
            if gesture.captured { cancel() }
            return false
        }
        if type == .flagsChanged && NSEvent.pressedMouseButtons == 0 {
            let effect = gesture.flagsChanged(event.flags, trigger: trigger)
            if event.flags.modifiers.isSubset(of: trigger.flags) {
                finishInput(effect, event: event)
            } else { apply(effect) }
        } else {
            // Arrow key-up events can carry a synthetic Fn flag.
            let block = type == .keyDown || !event.flags.isDisjoint(with: trigger.flags)
            apply(gesture.interrupt(block: block))
        }
        return false
    }

    private func finishInput(_ effect: HoldGesture.Effect, event: CGEvent) {
        guard effect == .release || effect == .disarm, let screen = NSScreen.screens.first else {
            apply(effect)
            return
        }
        let point = NSPoint(x: event.location.x, y: screen.frame.maxY - event.location.y)
        if effect == .disarm, let flick, canFlick(flick, to: point) {
            apply(.disarm)
            onShow(flick.start, true, point)
        } else { apply(effect, at: point) }
    }

    private func canFlick(_ candidate: Flick, to point: NSPoint) -> Bool {
        guard quickFlick, let screen = NSScreen.screens.first(where: { $0.frame.contains(candidate.start) }),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID else { return false }
        return candidate.qualifies(at: point, time: ProcessInfo.processInfo.systemUptime,
                                    size: diameter, screen: screen.visibleFrame, span: wheelSpan)
    }

    private func apply(_ effect: HoldGesture.Effect, at point: NSPoint? = nil) {
        guard effect != .none else { return }
        gestureTimer?.invalidate()
        gestureTimer = nil
        flick = nil
        switch effect {
        case .arm:
            interruptDelivery()
            let app = NSWorkspace.shared.frontmostApplication
            onArm(app)
            guard let span = layoutDiameter(app?.bundleIdentifier) else { lostHold(); return }
            wheelSpan = span
            frontPID = app?.processIdentifier
            let start = Flick(start: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
            if quickFlick, let screen = NSScreen.screens.first(where: { $0.frame.contains(start.start) }),
               RingGeometry.center(near: start.start, frame: screen.visibleFrame, diameter: wheelSpan) == start.start {
                flick = start
            }
            let inspecting = flick != nil
            gestureTimer = timer(after: inspecting ? 1.0 / 60 : delay, repeats: inspecting) { monitor in
                guard monitor.stillHeld else { return monitor.lostHold() }
                let elapsed = ProcessInfo.processInfo.systemUptime - start.time
                let fast = inspecting && elapsed <= 0.28 && monitor.canFlick(start, to: NSEvent.mouseLocation)
                if inspecting && !fast && elapsed < monitor.delay {
                    if elapsed >= 0.28 {
                        monitor.gestureTimer?.fireDate = Date(timeIntervalSinceNow: monitor.delay - elapsed)
                    }
                    return
                }
                monitor.apply(monitor.gesture.delayElapsed(), at: fast ? start.start : nil)
            }
            if inspecting { gestureTimer?.fireDate = Date(timeIntervalSinceNow: 0.055) }
        case .show:
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID else { cancel(); return }
            mismatchedFrames = 0
            lastPoint = point ?? NSEvent.mouseLocation
            gestureTimer = timer(after: 1.0 / 60, repeats: true) { $0.trackPointer() }
            onShow(lastPoint, point != nil, nil)
            if point != nil { trackPointer() }
        case .release:
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == frontPID {
                onRelease(point ?? NSEvent.mouseLocation)
            } else { onCancel() }
        case .cancel: onCancel()
        case .disarm, .none: break
        }
    }

    private func trackPointer() {
        // Give the flagsChanged callback time to arrive. A lost release must never run an action.
        if !stillHeld || !isListening {
            mismatchedFrames += 1
            if mismatchedFrames >= 5 { lostHold() }
            return
        }
        mismatchedFrames = 0
        let point = NSEvent.mouseLocation
        guard point != lastPoint else { return }
        lastPoint = point
        onMove(point)
    }

    private func timer(after seconds: Double, repeats: Bool = false,
                       _ fire: @escaping @MainActor @Sendable (TriggerMonitor) -> Void) -> Timer {
        let timer = Timer(fire: Date(timeIntervalSinceNow: seconds), interval: seconds,
                          repeats: repeats) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { fire(self) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
