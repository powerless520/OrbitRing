import AppKit
import ApplicationServices

extension WindowDesktop {
    @MainActor static func current() -> Self {
        let all = NSScreen.screens
        let top = all.first?.frame.maxY ?? 0
        let displays = all.map {
            Screen(frame: flip($0.frame, at: top), visible: flip($0.visibleFrame, at: top))
        }
        return Self(screens: displays, primaryTop: top)
    }
}

@MainActor
protocol LayoutWindow {
    func checkFocus() throws
    func frame() throws -> CGRect
    func permitsResize() -> Bool
    func move(to point: CGPoint) throws
    func resize(to size: CGSize) throws
}

/// All writes go to the original window handle. A focus change never redirects the operation.
@MainActor
enum WindowWriter {
    // Keep the accepted size when switching sides. Some apps enforce a minimum
    // width or round to a character grid, so the last requested rectangle matters.
    private static func translation(from start: CGRect, to target: CGRect, in area: CGRect,
                                    previousHalf: CGRect?) -> CGRect? {
        let horizontal = target.height == area.height
        let first = WindowDesktop.tile(horizontal ? .left : .top, window: start, in: area)
        let second = WindowDesktop.tile(horizontal ? .right : .bottom, window: start, in: area)
        guard target == first || target == second else { return nil }
        let opposite = target == first ? second : first
        if !WindowDesktop.matches(start, opposite) {
            let expected = WindowDesktop.anchored(start.size, target: opposite, in: area)
            guard previousHalf == opposite, (horizontal ? start.width < area.width : start.height < area.height),
                  WindowDesktop.matches(start, CGRect(origin: expected, size: start.size)) else { return nil }
        }
        // An odd desktop dimension can require a real one-point resize.
        guard target.size == opposite.size || start.size == target.size else { return nil }
        let origin = WindowDesktop.anchored(start.size, target: target, in: area)
        return CGRect(origin: origin, size: start.size)
    }

    static func apply(_ target: CGRect, before: CGRect, to window: LayoutWindow,
                      workArea: CGRect, restoring: Bool, previousHalf: CGRect? = nil) throws -> CGRect {
        try window.checkFocus()
        let start = try window.frame()
        guard WindowDesktop.matches(start, before) else { throw LayoutIssue.focusChanged }
        if WindowDesktop.matches(start, target) { return start }
        let direct = restoring ? nil : translation(from: start, to: target, in: workArea, previousHalf: previousHalf)
        let resize = direct == nil && start.size != target.size
        if resize && !window.permitsResize() { throw LayoutIssue.unsupported }
        do {
            if let direct {
                if start.origin != direct.origin { try window.move(to: direct.origin) }
                // AX can return an in-flight frame. Never use it to issue a second move.
                var final = try window.frame()
                if !WindowDesktop.matches(final, direct) { final = try window.frame() }
                guard WindowDesktop.valid(final) else { throw LayoutIssue.failed }
                return final
            }
            // Shrink first to avoid a large source frame blocking a move onto a smaller display.
            let interim = CGSize(width: min(start.width, target.width), height: min(start.height, target.height))
            if interim != start.size { try window.resize(to: interim) }
            if start.origin != target.origin { try window.move(to: target.origin) }
            if resize { try window.resize(to: target.size) }
            let readback = try window.frame()
            let anchor = restoring ? target.origin :
                WindowDesktop.anchored(readback.size, target: target, in: workArea)
            if readback.origin != anchor { try window.move(to: anchor) }
            let final = try window.frame()
            guard WindowDesktop.valid(final) else { throw LayoutIssue.failed }
            return final
        } catch {
            // A partial write should not strand a window at an intermediate size.
            if let partial = try? window.frame(), !WindowDesktop.matches(start, partial) {
                try? window.move(to: start.origin)
                if resize { try? window.resize(to: start.size) }
                try? window.move(to: start.origin)
            }
            throw error
        }
    }
}

// A position write can interrupt an animated resize, leaving part of the window
// off-screen. Only suspend enhanced UI for the duration of synchronous AX writes.
@MainActor
struct WindowAnimationPolicy {
    let read: () -> Bool?
    let writable: () -> Bool
    let set: (Bool) -> Void

    func perform<T>(_ write: () throws -> T) rethrows -> T {
        guard read() == true, writable() else { return try write() }
        // Some apps report attributeUnsupported even after applying the value.
        // Always restore on exit and check the actual value instead of the status.
        defer {
            set(true)
            if read() != true { set(true) }
        }
        set(false)
        return try write()
    }
}

@MainActor
final class FocusedWindow: LayoutWindow {
    struct Identity: Equatable {
        let pid: pid_t
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pid == rhs.pid && CFEqual(lhs.element, rhs.element)
        }
    }

    let key: Identity
    private var element: AXUIElement { key.element }

    private static func focused(_ pid: pid_t) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &result) == .success,
              let result, CFGetTypeID(result) == AXUIElementGetTypeID() else { throw LayoutIssue.noWindow }
        return result as! AXUIElement
    }

    // Recheck uniqueness with the user's explicit title rule before each write.
    private let groupApp: NSRunningApplication?
    private let titleRule: String?
    var currentTitle: String? { attribute(kAXTitleAttribute) as? String }

    static func minimized(_ window: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success else { return nil }
        return value as? Bool
    }

    static func standardWindows(_ pid: pid_t, rule: String? = nil,
                                includingMinimized bound: AXUIElement? = nil) throws -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &result) == .success,
              let windows = result as? [AXUIElement] else { throw LayoutIssue.noWindow }
        let candidates = try windows.filter { window in
            var role: CFTypeRef?
            AXUIElementSetMessagingTimeout(window, 0.08)
            guard AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &role) == .success,
                  let subrole = role as? String else { throw LayoutIssue.noWindow }
            // AppKit can report a minimized standard window as AXDialog. Only a previously
            // bound window may use this exception, never an arbitrary dialog or a new match.
            if subrole == kAXDialogSubrole as String || subrole == kAXSystemDialogSubrole as String {
                guard subrole == kAXDialogSubrole as String, let bound, CFEqual(bound, window),
                      minimized(window) == true else { throw LayoutFailure("请先关闭对话框。") }
            } else if subrole != kAXStandardWindowSubrole as String { return false }
            guard let rule, !rule.isEmpty else { return true }
            var title: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success,
                  let title = title as? String else { throw LayoutIssue.noWindow }
            return LayoutTitle.matches(title, rule)
        }
        return candidates
    }

    private static func single(_ pid: pid_t, rule: String?) throws -> AXUIElement {
        let candidates = try standardWindows(pid, rule: rule)
        if candidates.count > 1 { throw LayoutFailure("匹配到多个窗口，请细化标题或只保留一个。") }
        guard let window = candidates.first else { throw LayoutIssue.noWindow }
        return window
    }

    init(_ app: NSRunningApplication?, forGroup: Bool = false, titleRule: String? = nil) throws {
        guard let app, app.processIdentifier > 0, !app.isTerminated else { throw LayoutIssue.noWindow }
        let pid = app.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier else { throw LayoutIssue.ownWindow }
        guard AXIsProcessTrusted() else { throw LayoutIssue.permission }
        if forGroup && app.isHidden { throw LayoutFailure("请先取消隐藏应用。") }
        self.titleRule = titleRule
        groupApp = forGroup ? app : nil
        let window = try forGroup ? Self.single(pid, rule: titleRule) : Self.focused(pid)
        key = Identity(pid: pid, element: window)
        AXUIElementSetMessagingTimeout(window, 0.08)
        try checkState()
    }

    private func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func checkState() throws {
        if attribute("AXFullScreen") as? Bool == true { throw LayoutIssue.fullScreen }
        if attribute(kAXMinimizedAttribute) as? Bool == true { throw LayoutIssue.noWindow }
        guard attribute(kAXRoleAttribute) as? String == kAXWindowRole as String else {
            throw LayoutIssue.unsupported
        }
        if let role = attribute(kAXSubroleAttribute) as? String,
           [kAXDialogSubrole as String, kAXSystemDialogSubrole as String, kAXFloatingWindowSubrole as String].contains(role) {
            throw LayoutIssue.unsupported
        }
        guard writable(kAXPositionAttribute) else { throw LayoutIssue.unsupported }
    }

    func checkFocus() throws {
        guard AXIsProcessTrusted() else { throw LayoutIssue.permission }
        if let groupApp {
            guard !groupApp.isTerminated, !groupApp.isHidden,
                  CFEqual(try Self.single(key.pid, rule: titleRule), element) else { throw LayoutIssue.focusChanged }
            return try checkState()
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == key.pid,
              let active = try? Self.focused(key.pid), CFEqual(active, element) else { throw LayoutIssue.focusChanged }
        try checkState()
    }

    private func writable(_ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    func withLayoutAnimationPolicy<T>(for placement: WindowPlacement, _ write: () throws -> T) rethrows -> T {
        let workspace = NSWorkspace.shared
        guard placement.isHalf, !workspace.isVoiceOverEnabled,
              workspace.frontmostApplication?.processIdentifier == key.pid else { return try write() }
        let app = AXUIElementCreateApplication(key.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        let attribute = "AXEnhancedUserInterface" as CFString
        let policy = WindowAnimationPolicy(read: {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, attribute, &value) == .success else { return nil }
            return value as? Bool
        }, writable: {
            var flag = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(app, attribute, &flag) == .success && flag.boolValue
        }, set: { enabled in
            AXUIElementSetAttributeValue(app, attribute, enabled ? kCFBooleanTrue : kCFBooleanFalse)
        })
        return try policy.perform(write)
    }

    func minimize() throws {
        try checkFocus()
        guard writable(kAXMinimizedAttribute),
              AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
        else { throw LayoutIssue.failed }
    }

    // Use only the app's explicit window-level command. Raising a window once would not pin it.
    func toggleTopmost() throws {
        try checkFocus()
        let app = AXUIElementCreateApplication(key.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        func read(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
            return value
        }
        func children(_ node: AXUIElement) -> [AXUIElement] {
            read(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard let bar = read(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID()
        else { throw LayoutIssue.noPinCommand }
        let menus = ["Window", "View", "Video", "窗口", "视图", "显示", "视频", "視窗", "檢視", "影片"]
        let commands = ["Always on Top", "Keep on Top", "Float on Top", "Stay on Top", "Always in Front",
                        "始终置顶", "取消置顶", "窗口置顶", "总在最前", "始终在最前面", "保持置顶",
                        "永遠置頂", "取消置頂", "視窗置頂", "保持置頂"]
        for root in children(bar as! AXUIElement) {
            guard let name = read(root, kAXTitleAttribute) as? String, menus.contains(name),
                  let menu = children(root).first else { continue }
            for entry in children(menu).prefix(60) {
                guard let title = read(entry, kAXTitleAttribute) as? String,
                      commands.contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }),
                      read(entry, kAXRoleAttribute) as? String == kAXMenuItemRole as String,
                      read(entry, kAXEnabledAttribute) as? Bool == true, children(entry).isEmpty else { continue }
                try checkFocus()
                guard AXUIElementPerformAction(entry, kAXPressAction as CFString) == .success
                else { throw LayoutIssue.failed }
                return
            }
        }
        throw LayoutIssue.noPinCommand
    }

    func permitsResize() -> Bool { writable(kAXSizeAttribute) }

    func frame() throws -> CGRect {
        guard let position = attribute(kAXPositionAttribute), let size = attribute(kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { throw LayoutIssue.unsupported }
        var point = CGPoint.zero, dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { throw LayoutIssue.failed }
        let rect = CGRect(origin: point, size: dimensions)
        guard WindowDesktop.valid(rect) else { throw LayoutIssue.failed }
        return rect
    }

    func move(to point: CGPoint) throws {
        var value = point
        guard let position = AXValueCreate(.cgPoint, &value),
              AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position) == .success
        else { throw LayoutIssue.failed }
    }

    func resize(to size: CGSize) throws {
        var value = size
        guard let dimensions = AXValueCreate(.cgSize, &value),
              AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, dimensions) == .success
        else { throw LayoutIssue.failed }
    }
}

struct WindowPlan {
    let desktop: WindowDesktop
    let frame: CGRect
    let original: CGRect?
    var maximized = false
    var studio: (minimum: CGSize, pinned: Bool)?

    func destination(_ placement: WindowPlacement) throws -> CGRect {
        try desktop.destination(placement, window: frame, original: original)
    }

    func previewFrame(_ placement: WindowPlacement) throws -> CGRect {
        var rect = try destination(placement)
        if let studio {
            let area = desktop.screens[try desktop.screenIndex(for: rect)].visible
            rect = StudioTarget.constrained(rect, minimum: studio.minimum, area: area, restoring: placement == .restore)
        }
        return WindowDesktop.flip(rect, at: desktop.primaryTop)
    }

    @MainActor static func demo(at point: CGPoint) -> WindowPlan? {
        let desktop = WindowDesktop.current()
        let cursor = CGPoint(x: point.x, y: desktop.primaryTop - point.y)
        guard let current = desktop.screens.first(where: { $0.frame.contains(cursor) }) ?? desktop.screens.first else {
            return nil
        }
        let area = current.visible
        let sample = area.insetBy(dx: floor(area.width * 0.2), dy: floor(area.height * 0.18))
        return Self(desktop: desktop, frame: sample,
                    original: sample.offsetBy(dx: -area.width * 0.11, dy: area.height * 0.09))
    }
}

// Keep history by window lifetime, without retaining the studio or reusing its window number.
private enum WindowIdentity: Equatable {
    case external(FocusedWindow.Identity)
    case studio(UUID)
}

@MainActor
private protocol WindowTarget {
    var identity: WindowIdentity { get }
    func frame() throws -> CGRect
    func minimize() throws
    func toggleTopmost() throws
    func place(_ rect: CGRect, placement: WindowPlacement, plan: WindowPlan,
               area: CGRect, previousHalf: CGRect?) throws -> CGRect
}

extension FocusedWindow: WindowTarget {
    fileprivate var identity: WindowIdentity { .external(key) }

    func place(_ rect: CGRect, placement: WindowPlacement, plan: WindowPlan,
               area: CGRect, previousHalf: CGRect?) throws -> CGRect {
        try withLayoutAnimationPolicy(for: placement) {
            try WindowWriter.apply(rect, before: plan.frame, to: self, workArea: area,
                                   restoring: placement == .restore, previousHalf: previousHalf)
        }
    }
}

@MainActor
struct StudioTarget: WindowTarget {
    let window: StudioWindow
    private let layoutID: UUID
    fileprivate var identity: WindowIdentity { .studio(layoutID) }

    init(keyWindow: NSWindow?) throws {
        guard let studio = keyWindow as? StudioWindow else { throw LayoutIssue.ownWindow }
        window = studio
        layoutID = studio.layoutID
    }

    private func checkFocus() throws {
        guard window.layoutID == layoutID, NSApp.isActive, NSApp.keyWindow === window, window.isVisible, !window.isMiniaturized,
              window.attachedSheet == nil, NSApp.modalWindow == nil, window.wheelModel?.showsAccess != true
        else { throw LayoutIssue.focusChanged }
        if window.styleMask.contains(.fullScreen) { throw LayoutIssue.fullScreen }
    }

    func frame() throws -> CGRect {
        try checkFocus()
        return WindowDesktop.flip(window.frame, at: WindowDesktop.current().primaryTop)
    }

    func minimize() throws {
        try checkFocus()
        window.miniaturize(nil)
    }

    func toggleTopmost() throws {
        try checkFocus()
        window.level = window.level == .floating ? .normal : .floating
    }

    func place(_ rect: CGRect, placement: WindowPlacement, plan: WindowPlan,
               area: CGRect, previousHalf: CGRect?) throws -> CGRect {
        guard WindowDesktop.matches(try frame(), plan.frame) else { throw LayoutIssue.focusChanged }
        let target = Self.constrained(rect, minimum: window.minSize, area: area, restoring: placement == .restore)
        // One AppKit write avoids an intermediate frame when switching sides.
        window.setFrame(WindowDesktop.flip(target, at: plan.desktop.primaryTop), display: true, animate: false)
        return WindowDesktop.flip(window.frame, at: plan.desktop.primaryTop)
    }

    nonisolated static func constrained(_ rect: CGRect, minimum: CGSize, area: CGRect, restoring: Bool) -> CGRect {
        let size = CGSize(width: max(rect.width, minimum.width), height: max(rect.height, minimum.height))
        let origin = restoring || size == rect.size ? rect.origin : WindowDesktop.anchored(size, target: rect, in: area)
        return CGRect(origin: origin, size: size)
    }
}

@MainActor
final class WindowManager {
    private var history = WindowHistory<WindowIdentity>()
    private var current: (any WindowTarget)?
    private var plan: WindowPlan?
    private var issue: LayoutIssue?

    func prepare(app: NSRunningApplication?, preview: Bool, point: CGPoint) -> WindowPlan? {
        clearTarget()
        if preview { return WindowPlan.demo(at: point) }
        do {
            let window: any WindowTarget
            if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                window = try StudioTarget(keyWindow: NSApp.keyWindow)
            } else {
                window = try FocusedWindow(app)
            }
            let frame = try window.frame()
            let layout = WindowPlan(desktop: .current(), frame: frame,
                                    original: history.original(for: window.identity),
                                    maximized: history.isMaximized(window.identity, frame: frame),
                                    studio: (window as? StudioTarget).map { ($0.window.minSize, $0.window.level == .floating) })
            current = window
            plan = layout
            return layout
        } catch {
            issue = error as? LayoutIssue ?? .failed
            return nil
        }
    }

    func clearTarget() {
        current = nil
        plan = nil
        issue = nil
    }

    func execute(_ placement: WindowPlacement, notify: @escaping (String) -> Void) {
        let target = current, snapshot = plan, problem = issue
        clearTarget()
        // Don't perform AX writes inside the input event callback.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if problem == .permission {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "允许 Vekori 调整窗口"
                alert.informativeText = LayoutIssue.permission.message
                alert.addButton(withTitle: "打开辅助功能设置")
                alert.addButton(withTitle: "取消")
                if alert.runModal() == .alertFirstButtonReturn { SelectionReader.requestPermission() }
                return
            }
            do {
                guard let target, let snapshot else { throw problem ?? LayoutIssue.noWindow }
                guard snapshot.desktop == WindowDesktop.current() else { throw LayoutIssue.focusChanged }
                if placement == .minimize { try target.minimize(); return }
                if placement == .toggleTopmost { try target.toggleTopmost(); return }
                let destination = try snapshot.destination(placement)
                let screen = try snapshot.desktop.screenIndex(for: destination)
                let area = snapshot.desktop.screens[screen].visible
                let previousHalf = history.requestedHalf(for: target.identity, frame: snapshot.frame)
                let final = try target.place(destination, placement: placement, plan: snapshot,
                                             area: area, previousHalf: previousHalf)
                if placement == .restore && WindowDesktop.matches(destination, final) {
                    history.clear(target.identity)
                } else if placement != .restore {
                    history.remember(target.identity, before: snapshot.frame, after: final,
                                     maximized: placement == .maximize,
                                     requestedHalf: placement.isHalf ? destination : nil)
                }
                if !WindowDesktop.matches(final, destination) { notify("应用限制了窗口尺寸或位置，已尽量贴合。") }
            } catch {
                notify((error as? LayoutIssue ?? .failed).message)
            }
        }
    }
}
