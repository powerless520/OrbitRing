import AppKit
import ApplicationServices

enum ProjectCommand: String, CaseIterable {
    case backEditor, backTerminal, fillEditor, fillTerminal
    var terminal: Bool { self == .backTerminal || self == .fillTerminal }
    var fill: Bool { self == .fillEditor || self == .fillTerminal }
    var role: String { terminal ? "终端" : "编辑器" }
    var title: String { (fill ? "补开" : "返回") + role }
    func target(_ id: UUID) -> String { rawValue + ":" + id.uuidString }
    static func parse(_ value: String) -> (Self, UUID)? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let command = Self(rawValue: String(parts[0])),
              let id = UUID(uuidString: String(parts[1])) else { return nil }
        return (command, id)
    }

    enum State: String { case unbound, ready, closed, uncertain, requested }
    enum Decision: String { case focus, launch, confirm, keep }

    static func observed(alive: Bool, verified: Bool, unchangedOthers: Bool) -> State {
        if alive { return verified ? .ready : .uncertain }
        return unchangedOthers ? .closed : .uncertain
    }
    func decision(_ state: State) -> Decision {
        switch state {
        case .ready: return fill ? .keep : .focus
        case .closed where fill: return .launch
        default: return .confirm
        }
    }

    func hint(_ state: State) -> String {
        switch state {
        case .ready: return fill ? "已打开" : title
        case .closed: return fill ? "将" + title : "已关闭"
        case .requested: return "已请求"
        case .unbound: return "待绑定"
        case .uncertain: return "待确认"
        }
    }
}

// Session bindings are never encoded. An AX object, not a project name, identifies the window.
@MainActor
final class ProjectWindows {
    static let shared = ProjectWindows()
    weak var plugins: PluginLibrary?
    private struct Window {
        let app: NSRunningApplication
        let element: AXUIElement
        let title: String
        let origin: CGPoint
        func same(_ other: Window) -> Bool { app == other.app && CFEqual(element, other.element) }
        func agrees(_ other: Window) -> Bool { same(other) && title == other.title }
    }
    private struct Binding {
        let link: LayoutWorkspace
        let path: String
        let chosen: Window
        let others: [Window]
        var requested = false
    }
    private var bindings: [String: Binding] = [:]
    private func key(_ group: LayoutGroup, _ command: ProjectCommand) -> String {
        group.id.uuidString + command.role
    }

    func forget(_ id: UUID) { bindings = bindings.filter { !$0.key.hasPrefix(id.uuidString) } }
    func clear() { bindings.removeAll(); plugins = nil }

    private func context(_ group: LayoutGroup, _ command: ProjectCommand) throws -> (LayoutWorkspace, String) {
        guard let link = group.workspace, let parts = PluginManifest.reference(link.reference),
              let entry = plugins?.plugin(parts.plugin), entry.enabled,
              let index = entry.manifest.commands.firstIndex(where: { $0.id == parts.command }) else {
            throw LayoutFailure("请先关联已启用的项目工作区。")
        }
        var draft = WorkflowDraft(saved: entry)
        draft.select(index)
        guard group.linked(to: draft) else { throw LayoutFailure("工作区已更改，请重新关联。") }
        let path = command.terminal ? try TerminalApp.resolve(RingAction(kind: .terminal)).url.resolvingSymlinksInPath().path : link.editor
        return (link, path)
    }

    private func candidates(_ path: String, bound: Window? = nil) throws -> [Window] {
        guard AXIsProcessTrusted() else { throw LayoutIssue.permission }
        var result: [Window] = []
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated &&
            app.bundleURL?.resolvingSymlinksInPath().path == path {
            let elements = try FocusedWindow.standardWindows(app.processIdentifier,
                includingMinimized: app == bound?.app ? bound?.element : nil)
            for element in elements {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success,
                      let title = value as? String else { throw LayoutIssue.noWindow }
                var point = CGPoint.zero
                if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
                   let value, CFGetTypeID(value) == AXValueGetTypeID() {
                    AXValueGetValue(value as! AXValue, .cgPoint, &point)
                }
                result.append(Window(app: app, element: element, title: title, origin: point))
            }
        }
        return result
    }

    func bind(_ group: LayoutGroup, _ command: ProjectCommand) throws -> Bool {
        let (link, path) = try context(group, command)
        let windows = try candidates(path)
        guard !windows.isEmpty else { throw LayoutFailure("请先打开要绑定的" + command.role + "窗口。") }
        let alert = NSAlert()
        alert.messageText = "绑定" + command.role + " · " + group.name
        alert.informativeText = link.directory + "\n请选择对应的窗口。仅本次运行有效，标题变化后需重新确认。"
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 28))
        picker.addItem(withTitle: "选择窗口…")
        for (i, w) in windows.enumerated() {
            picker.addItem(withTitle: "\(i + 1) · (\(Int(w.origin.x)), \(Int(w.origin.y)))  \(w.title)")
        }
        alert.accessoryView = picker
        alert.addButton(withTitle: "确认绑定")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        let index = picker.indexOfSelectedItem - 1
        guard windows.indices.contains(index) else { throw LayoutFailure("请选择窗口。") }
        let chosen = windows[index]
        let fresh = try candidates(path)
        guard !chosen.title.isEmpty, fresh.contains(where: chosen.agrees) else { throw LayoutFailure("窗口已变化或没有标题，请重试。") }
        let id = key(group, command)
        guard !bindings.contains(where: { $0.key != id && $0.value.chosen.same(chosen) }) else {
            throw LayoutFailure("该窗口已绑定其他项目或角色，请先解除绑定。")
        }
        bindings[id] = Binding(link: link, path: path, chosen: chosen, others: fresh.filter { !chosen.same($0) })
        return true
    }

    private func state(_ group: LayoutGroup, _ command: ProjectCommand) -> ProjectCommand.State {
        guard let binding = bindings[key(group, command)] else { return .unbound }
        guard let (link, path) = try? context(group, command), link == binding.link, path == binding.path,
              AXIsProcessTrusted() else { return .uncertain }
        if binding.requested { return .requested }
        let window = binding.chosen
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(window.element, kAXTitleAttribute as CFString, &value)
        guard let now = try? candidates(path, bound: window) else { return .uncertain }
        let alive = !window.app.isTerminated && status != .invalidUIElement
        let verified = status == .success && value as? String == window.title && !window.app.isHidden &&
            now.contains(where: window.agrees) && FocusedWindow.minimized(window.element) != nil
        return ProjectCommand.observed(alive: alive, verified: verified,
            unchangedOthers: !alive && now.allSatisfy { item in binding.others.contains(where: item.agrees) })
    }

    static func restoreIfNeeded(_ window: AXUIElement) async -> Bool {
        guard let minimized = FocusedWindow.minimized(window) else { return false }
        guard minimized else { return true }
        let result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        guard result == .success || result == .cannotComplete else { return false }
        // During the Dock animation AX may temporarily time out, including after a successful write.
        for _ in 0..<10 {
            do { try await Task.sleep(nanoseconds: 50_000_000) } catch { return false }
            if FocusedWindow.minimized(window) == false { return true }
        }
        return false
    }

    func hint(_ target: String) -> String? {
        guard let (command, id) = ProjectCommand.parse(target),
              let group = LayoutLibrary.shared.groups.first(where: { $0.id == id }) else { return nil }
        return command.hint(state(group, command))
    }

    func run(_ command: ProjectCommand, group: LayoutGroup, notice: @escaping (String) -> Void) {
        guard plugins?.running == nil else { notice("请等待工作流结束。"); return }
        let id = key(group, command)
        let current = state(group, command)
        guard let binding = bindings[id] else { notice("请先在组合布局中绑定本次会话的" + command.role + "。"); return }
        let window = binding.chosen
        switch command.decision(current) {
        case .keep: notice(command.role + "已打开，未重复启动。")
        case .confirm:
            notice(current == .closed ? "窗口已关闭，可选择「补开" + command.role + "」。" :
                   command.hint(current) + "，请在组合布局中重新绑定窗口。")
        case .focus:
            Task {
                guard bindings[id]?.chosen.agrees(window) == true,
                      await Self.restoreIfNeeded(window.element),
                      bindings[id]?.chosen.agrees(window) == true, state(group, command) == .ready else {
                    notice("未能确认项目窗口已恢复，请检查窗口和绑定。"); return
                }
                // Raise the selected document before activating an app that may own several projects.
                guard AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) == .success,
                      window.app.isActive || window.app.activate(options: []) else {
                    notice("窗口无法置前，请检查辅助功能权限。"); return
                }
                try? await Task.sleep(nanoseconds: 160_000_000)
                let app = AXUIElementCreateApplication(window.app.processIdentifier)
                var value: CFTypeRef?
                guard window.app.isActive,
                      AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
                      let value, CFEqual(value, window.element) else { notice("未能确认目标窗口已置前。"); return }
            }
        case .launch:
            let directory = URL(fileURLWithPath: binding.link.directory, isDirectory: true)
            guard let info = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
                  info.isDirectory == true, info.isPackage != true,
                  command.terminal || WorkflowExecution.supportsProject(binding.path) else {
                notice("请检查项目目录和编辑器。"); return
            }
            bindings[id]?.requested = true
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([directory], withApplicationAt: URL(fileURLWithPath: binding.path), configuration: config) { _, error in
                DispatchQueue.main.async {
                    notice(error == nil ? "已请求补开" + command.role + "，请确认后重新绑定。" : "补开未确认，请检查窗口并重新绑定。")
                }
            }
        }
    }
}
