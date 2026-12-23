import AppKit
import SwiftUI

enum AccessState { case running, paused, needsPermission, reconnecting }
enum Page { case wheel, profiles, preferences }

@MainActor
final class AppModel: ObservableObject {
    @Published var config: Configuration {
        didSet {
            guard oldValue != config else { return }
            if persists { config.save() }
            synchronize()
        }
    }
    @Published var selected = 0
    @Published private(set) var editingID: UUID
    @Published private(set) var parentID: UUID?
    @Published var drop: PendingDrop?
    private let persists: Bool
    @Published var page = Page.wheel
    @Published var access = AccessState.needsPermission
    @Published var showsAccess = false
    @Published var toast: String?
    private var dismissToast: DispatchWorkItem?
    private let runner = ActionRunner()
    let audio = RingAudio()

    private lazy var monitor = TriggerMonitor(
        onShow: { [weak self] point in self?.begin(at: point, preview: false) },
        onMove: { [weak self] point in self?.overlay.move(to: point) },
        onRelease: { [weak self] point in self?.overlay.release(at: point) },
        onCancel: { [weak self] in self?.overlay.dismiss() }
    )
    private lazy var overlay = WheelOverlay(audio: audio)

    init(config: Configuration = .load(), persists: Bool = true) {
        self.persists = persists
        self.editingID = config.defaultID
        self.config = config
    }

    func start() {
        monitor.layoutDiameter = { [weak self] bundle in
            guard let self, let profile = config.profile(for: bundle) else { return nil }
            return WheelGesture.diameter(config.size, items: profile.actions)
        }
        synchronize()
        monitor.start()
        refreshAccess()
    }

    func stop() {
        overlay.dismiss()
        monitor.stop()
        dismissToast?.cancel()
    }

    private func synchronize() {
        audio.volume = config.volume
        audio.theme = config.theme
        audio.isEnabled = config.sound
        monitor.trigger = config.trigger
        monitor.delay = config.delay
        monitor.quickFlick = config.quickFlick
        monitor.diameter = config.size
        monitor.isEnabled = config.enabled && !overlay.isPreview
    }

    func refreshAccess() {
        guard !overlay.isPreview else { return }
        let next: AccessState
        if !config.enabled { next = .paused }
        else if monitor.isListening { next = .running }
        else { next = monitor.hasPermission ? .reconnecting : .needsPermission }
        if next != access { access = next }
        if next == .running && showsAccess { showsAccess = false }
    }

    func changeListening() {
        switch access {
        case .running, .paused:
            config.enabled.toggle()
            refreshAccess()
            if access == .running || access == .paused { return }
        default: break
        }
        showsAccess = true
    }

    func requestAccess() {
        monitor.requestPermission()
        refreshAccess()
        if access != .running { openPrivacy() }
    }

    func openPrivacy(screen: Bool = false) {
        let key = screen ? "Privacy_ScreenCapture" : "Privacy_ListenEvent"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(key)") {
            NSWorkspace.shared.open(url)
        }
    }

    func preview() {
        begin(at: NSEvent.mouseLocation, preview: true)
    }

    private func begin(at point: NSPoint, preview: Bool) {
        guard !overlay.isPreview else { return }
        if preview {
            monitor.cancel()
            monitor.isEnabled = false
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let items = preview ? editingProfile.actions : config.profile(for: front)?.actions else { return }
        overlay.present(at: point, config: config, items: items, preview: preview) { [weak self] action in
            guard let self else { return }
            if preview {
                monitor.isEnabled = config.enabled
                refreshAccess()
                if let action {
                    showToast("试用了「\(action.displayName)」，未执行动作")
                } else {
                    showToast("试用已取消，没有执行动作")
                }
            } else if let action {
                run(action)
            }
        }
    }

    func run(_ action: RingAction) {
        // Give the compositor a frame to clear the overlay before interactive capture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            self?.runner.run(action) { [weak self] message in
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "未能执行「\(action.displayName)」"
                alert.informativeText = message
                alert.alertStyle = .warning
                let privacy = [.screenshot, .captureClipboard].contains(action.kind)
                if privacy { alert.addButton(withTitle: "打开屏幕录制设置") }
                alert.addButton(withTitle: "好")
                if alert.runModal() == .alertFirstButtonReturn && privacy {
                    self?.openPrivacy(screen: true)
                }
            }
        }
    }

    func showToast(_ text: String) {
        dismissToast?.cancel()
        toast = text
        let item = DispatchWorkItem { [weak self] in self?.toast = nil }
        dismissToast = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: item)
    }

    var profileIndex: Int { config.profiles.firstIndex { $0.id == editingID } ?? config.defaultIndex }
    var editingProfile: WheelProfile { config.profiles[profileIndex] }
    var parentIndex: Int? { editingProfile.actions.firstIndex { $0.id == parentID && $0.kind == .group } }
    var parent: RingAction? { parentIndex.map { editingProfile.actions[$0] } }

    var items: [RingAction] {
        get { parent?.children ?? editingProfile.actions }
        set {
            let index = profileIndex
            if let group = parentIndex {
                config.profiles[index].actions[group].children = newValue
            } else { config.profiles[index].actions = newValue }
        }
    }

    func edit(_ id: UUID) {
        guard config.profiles.contains(where: { $0.id == id }) else { return }
        selected = 0
        parentID = nil
        editingID = id
    }

    func enterGroup() {
        guard parentID == nil, items.indices.contains(selected), items[selected].kind == .group else { return }
        let group = items[selected].id
        selected = 0
        parentID = group
    }

    func exitGroup() {
        let index = parentIndex ?? 0
        selected = 0
        parentID = nil
        selected = index
    }

    func addProfile(name: String, preset: Preset) {
        let layout = WheelProfile(name: name, actions: preset.items(copying: editingProfile))
        config.profiles.append(layout)
        edit(layout.id)
    }

    func deleteProfile() {
        let id = editingID
        edit(config.defaultID)
        config.removeProfile(id)
    }

    func bind(_ rule: AppRule) {
        var rules = config.rules.filter { $0.id != rule.id }
        rules.append(rule)
        config.rules = rules.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func appendAction() {
        guard items.count < Configuration.capacity.upperBound else { return }
        items.append(RingAction(kind: .folder, target: "~"))
        selected = items.count - 1
    }

    func removeAction() {
        let index = selected
        guard items.count > Configuration.capacity.lowerBound, items.indices.contains(index) else { return }
        selected = min(index, items.count - 2)
        items.remove(at: index)
    }

    func reorder(by offset: Int) {
        swap(selected, (selected + offset + items.count) % items.count)
    }

    func swap(_ from: Int, _ to: Int) {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return }
        items.swapAt(from, to)
        selected = to
        audio.hover(to)
    }

    struct PendingDrop: Identifiable {
        let id = UUID()
        let old: RingAction
        let new: RingAction
    }

    func proposeDrop(_ url: URL, at index: Int) -> Bool {
        guard items.indices.contains(index), let item = RingAction.fromDrop(url) else {
            showToast("请拖入应用或普通文件夹")
            return false
        }
        drop = PendingDrop(old: items[index], new: item)
        return true
    }

    func applyDrop(_ proposal: PendingDrop) {
        guard let index = items.firstIndex(of: proposal.old) else { return }
        items[index] = proposal.new
        selected = index
        showToast("已添加「\(proposal.new.displayName)」")
    }

    func restoreWheel() {
        selected = 0
        parentID = nil
        items = RingAction.defaults.map { $0.duplicate() }
        showToast("当前轮盘已恢复默认分区")
    }
}

enum Preset: String, CaseIterable, Identifiable {
    case copy = "复制当前轮盘"
    case original = "六项基础工具"
    case developer = "开发与文件"
    var id: String { rawValue }

    func items(copying profile: WheelProfile) -> [RingAction] {
        switch self {
        case .copy: return profile.actions.map { $0.duplicate() }
        case .original: return RingAction.defaults.map { $0.duplicate() }
        case .developer:
            return [RingAction(kind: .screenshot),
                    RingAction(kind: .group, name: "常用目录", symbol: "folder"),
                    RingAction(kind: .terminal, name: "终端"),
                    RingAction(kind: .application, name: "浏览器", symbol: "safari", target: "/Applications/Safari.app"),
                    RingAction(kind: .folder, name: "应用程序", symbol: "app", target: "/Applications"),
                    RingAction(kind: .captureClipboard)]
        }
    }
}
