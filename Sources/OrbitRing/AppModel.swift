import AppKit
import SwiftUI

enum AccessState: Equatable {
    case running, paused, needsPermission, needsAccessibility, reconnecting

    static func disconnected(_ permission: TriggerPermission) -> Self {
        switch permission {
        case .inputMonitoring: return .needsPermission
        case .accessibility: return .needsAccessibility
        case .ready: return .reconnecting
        }
    }

    var helpButton: String {
        switch self {
        case .needsAccessibility: return "打开辅助功能设置"
        case .needsPermission: return "打开输入监控设置"
        default: return "重新连接"
        }
    }
}
enum Page { case wheel, profiles, scenes, scripts, assistant, tools, appearance, preferences }

@MainActor
final class AppModel: ObservableObject {
    @Published var config: Configuration {
        didSet {
            guard oldValue != config else { return }
            if recentImport != nil { recentImport = nil }
            if oldValue.trigger != config.trigger || oldValue.delay != config.delay || oldValue.enabled != config.enabled {
                resetProbeResult()
            }
            if persists && !committingImport { saver.schedule(config) }
            if persists && oldValue.profiles != config.profiles {
                retiredIcons.formUnion(oldValue.customIconIDs.subtracting(config.customIconIDs))
            }
            synchronize()
        }
    }
    @Published var selected = 0 {
        didSet { if selected != oldValue { endTyping() } }
    }
    @Published private(set) var editingID: UUID
    @Published private(set) var parentID: UUID?
    @Published var drop: PendingDrop?
    private let persists: Bool
    @Published private(set) var settingsSaveFailed = false
    private lazy var saver: ConfigurationSaver = {
        let writer = ConfigurationSaver()
        writer.didSave = { [weak self] success in
            let failed = !success
            guard let self, settingsSaveFailed != failed else { return }
            settingsSaveFailed = failed
            if failed { overlay.notice("设置未保存，原配置和备份仍保留。请先导出需要的方案。") }
        }
        return writer
    }()
    private var retiredIcons = Set<UUID>()
    @Published var page = Page.wheel
    @Published var settingsCategory = SettingsCategory.gestures

    @Published var assistant = AssistantRequest()
    @Published var access = AccessState.needsPermission
    enum GuideStep: Equatable {
        case practice, enable, selected(String)
    }
    @Published var guideStep: GuideStep = .enable
    @Published var showsAccess = false
    private var waitingForSettings: AccessState?
    @Published var showsSounds = false
    @Published var showsPlugins = false
    @Published var pendingImport: PortableImport?
    @Published var sceneDraft: SavedScene?
    private var committingImport = false
    struct RecentImport {
        let id = UUID()
        let name: String
        let before: Configuration
        let wheel: UUID
        let scene: UUID?
        var projects = [InstalledPlugin]()
    }
    @Published private(set) var recentImport: RecentImport?
    @Published var selectedScene: UUID?
    @Published private(set) var unavailableShortcuts: Set<Int> = []
    private var sceneShortcuts: SceneShortcuts?
    @Published var captureShortcut: KeyChord? {
        didSet {
            if persists {
                UserDefaults.standard.set(captureShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: CaptureOptions.shortcut)
            }
            refreshSceneShortcuts()
        }
    }
    private static let searchKey = "orbit.search.hotkey"
    @Published var searchShortcut = false {
        didSet {
            if persists { UserDefaults.standard.set(searchShortcut, forKey: Self.searchKey) }
            refreshSceneShortcuts()
        }
    }
    var showSearch: ((SearchScope) -> Void)?
    let plugins: PluginLibrary
    @Published private(set) var replayID = 0
    @Published var toast: String?
    private var dismissToast: DispatchWorkItem?
    private let runner = ActionRunner()
    private let screenshotPreview = ScreenshotPreview()
    private let sender = KeySender()
    private var browserTask: Task<Void, Never>?
    private let windows = WindowManager()
    private var localInputActive = false
    private let fileDropWheel = FileDropWheel()
    let audio: RingAudio
    let updates = UpdateChecker()
    let tools: Toolbox
    let projectWheel: ProjectWheelSelection
    var showTool: ((ToolSection) -> Void)?
    var discardClosedStudio: (() -> Void)?
    var revealScenes: (() -> Void)?
    var showTextPanel: ((TextRequest) -> Void)?

    private lazy var monitor = TriggerMonitor(
        onShow: { [weak self] point, quick, end in
            self?.overlay.timing.trigger(direct: end != nil)
            self?.begin(at: point, preview: false, quick: quick, releasedAt: end)
        },
        onMove: { [weak self] point in self?.overlay.move(to: point) },
        onRelease: { [weak self] point in
            self?.overlay.timing.release()
            self?.overlay.release(at: point)
        },
        onCancel: { [weak self] in self?.overlay.dismiss() }
    )
    private lazy var overlay = WheelOverlay(audio: audio)

    init(config: Configuration, persists: Bool = true) {
        self.persists = persists
        self.plugins = PluginLibrary(defaults: persists ? .standard : nil)
        self.projectWheel = ProjectWheelSelection(defaults: persists ? .standard : nil)
        self.tools = Toolbox(defaults: persists ? .standard : nil)
        self.audio = RingAudio(loadFiles: persists)
        self.searchShortcut = persists && UserDefaults.standard.bool(forKey: Self.searchKey)
        if persists, let data = UserDefaults.standard.data(forKey: CaptureOptions.shortcut),
           let chord = try? JSONDecoder().decode(KeyChord.self, from: data), chord.isValid {
            self.captureShortcut = chord
        }
        self.editingID = config.defaultID
        self.config = config
        screenshotPreview.translate = { [weak self] text in
            self?.showTextPanel?(TextRequest(source: text, operation: .translate))
        }
    }

    private var finderDragEnabled: Bool {
        monitor.isEnabled && !monitor.suspended && !monitor.diagnosing && monitor.isListening &&
            config.profile(for: "com.apple.finder") != nil && UserDefaults.standard.bool(forKey: ContextWheel.dragKey)
    }

    func start() {
        let shortcuts = SceneShortcuts()
        shortcuts.fire = { [weak self] number in
            guard let self else { return }
            guard !FrozenCapture.active else { return }
            if number == SceneShortcuts.captureID {
                guard captureShortcut != nil, monitor.isEnabled, canOpenSearch,
                      config.profile(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != nil else { return }
                monitor.cancel()
                run(RingAction(kind: .captureClipboard))
            } else if number == SceneShortcuts.searchID {
                if searchShortcut && monitor.isEnabled && config.profile(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != nil {
                    showSearch?(.all)
                }
            } else { triggerScene(number) }
        }
        sceneShortcuts = shortcuts
        tools.start()
        monitor.fileDragRequested = { [weak self] in
            guard !FrozenCapture.active, let self, finderDragEnabled,
                  let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.apple.finder" else { return }
            let pid = app.processIdentifier
            fileDropWheel.present(config: config, app: app) { [weak self] command, files in
                guard let self, finderDragEnabled,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                await command.perform(files, tools: tools) { [weak self] in self?.overlay.notice($0) }
            }
        }
        tools.previewText = { [weak self] completion in self?.previewText(completion) }
        monitor.onConnection = { [weak self] permission in
            self?.refreshAccess(knownPermission: permission)
        }
        monitor.interruptDelivery = { [weak self] in
            self?.sender.cancel()
            self?.fileDropWheel.dismiss()
        }
        monitor.contextChanged = { [weak self] in
            guard let self else { return }
            if monitor.suspended {
                discardClosedStudio?()
                overlay.discardRecentPanel()
                runner.cancelCapture()
                screenshotPreview.interruptPending()
                if persists { LayoutLibrary.shared.cancel() }
            }
            refreshSceneShortcuts()
        }
        monitor.onArm = { [weak self] app in
            guard let self else { return }
            projectWheel.arm(app, config: config)
        }
        monitor.layoutDiameter = { [weak self] bundle in
            guard !FrozenCapture.active, let self, let profile = config.profile(for: bundle) else { return nil }
            if projectWheel.active(in: config, bundle: bundle) != nil { return config.size }
            return WheelGesture.diameter(config.size, items: profile.actions, expandBuiltInMenus: true)
        }
        synchronize()
        if persists {
            ProjectWindows.shared.plugins = plugins
            LayoutLibrary.shared.start(enabled: { [weak self] in
                self?.config.enabled == true && self?.monitor.suspended == false && self?.plugins.running == nil
            }, notice: { [weak self] in self?.overlay.notice($0) })
        }
        monitor.start()
        if !config.enabled { refreshAccess() }
    }

    func submitSettings() {
        if persists { saver.submit() }
    }

    func retrySavingSettings() {
        guard persists, settingsSaveFailed else { return }
        saver.schedule(config)
        saver.submit()
    }

    func stop() {
        discardClosedStudio?()
        runner.cancelCapture()
        screenshotPreview.interruptPending()
        sceneShortcuts?.stop()
        sceneShortcuts = nil
        plugins.cancel()
        tools.stop()
        browserTask?.cancel()
        sender.cancel()
        overlay.dismiss()
        overlay.discardRecentPanel()
        fileDropWheel.dismiss()
        if persists { LayoutLibrary.shared.stop(); ProjectWindows.shared.clear() }
        monitor.stop()
        if persists {
            saver.finish()
            // Stop is the only point where undo, redo and import undo are no longer needed.
            ConfigurationStore(defaults: .standard).retireIcons(retiredIcons, keeping: config.customIconIDs)
        }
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
        monitor.isEnabled = config.enabled && !overlay.isPreview && !localInputActive
        refreshSceneShortcuts()
    }

    var diagnosing: Bool { monitor.diagnosing }

    @Published var practice = GesturePractice()
    @Published var timingEnabled = false {
        didSet {
            overlay.timing.enabled = timingEnabled
            monitor.willArm = timingEnabled ? overlay.timing.arm : nil
        }
    }
    func clearDiagnostics() {
        practice = GesturePractice()
        resetProbeResult()
        overlay.timing.clear()
    }
    func refreshDiagnostics() { checkAccessOnReturn(); objectWillChange.send() }
    @Published var probeSummary = ""
    private var probeGeneration: UInt = 0

    private func resetProbeResult() {
        probeGeneration &+= 1
        if !probeSummary.isEmpty { probeSummary = "" }
    }

    func diagnoseTrigger() {
        guard !localInputActive, !overlay.isPreview else { return }
        if !diagnosing {
            probeGeneration &+= 1
            probeSummary = "请在 12 秒内切到目标应用，单独按住「\(config.trigger.title)」再松开。试按不会执行轮盘动作。"
        }
        let generation = probeGeneration
        monitor.diagnose { [weak self] message in
            guard let self, generation == self.probeGeneration else { return }
            self.probeSummary = message
            self.overlay.notice(message)
        }
    }

    var diagnosticReport: String {
        let status: String
        switch access {
        case .paused: status = "已暂停"
        case .running: status = "正在监听"
        case .needsPermission: status = "需要输入监控"
        case .needsAccessibility: status = "需要辅助功能"
        case .reconnecting: status = "重新连接中"
        }
        let engine = GestureEngine.rust ? "Rust" : "Swift"
        let input = CGPreflightListenEventAccess() ? "已允许" : "未允许"
        let ax = KeySender.hasAccess ? "已允许" : "未允许"
        return ["Vekori · 维刻 · macOS · 配置 v13 · 引擎 " + engine, status + " · 输入监控 " + input + " · 辅助功能 " + ax,
                "触发键 \(config.trigger.title) · 长按 \(Int((config.delay * 1000).rounded())) ms · 边界保护 \(config.boundaryDegrees ?? 0)°",
                probeSummary, practice.total == 0 ? "" : practice.summary, overlay.timing.summary].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func practiceBoundaries() {
        guard !overlay.isPreview, !localInputActive, !diagnosing else { return }
        monitor.cancel()
        pauseForLocalInput(true)
        let items = GesturePractice.directions.map { RingAction(kind: .folder, name: $0, target: "~") }
        let order = items.indices.shuffled()
        func ask(_ n: Int, _ feedback: String) {
            guard n < order.count else {
                pauseForLocalInput(false)
                let done = NSAlert()
                done.messageText = "练习完成 · 未更改设置"
                done.informativeText = practice.summary
                done.runModal()
                return
            }
            let target = items[order[n]]
            let prompt = NSAlert()
            prompt.messageText = "请点击「\(target.name)」分区   \(n + 1) / 8"
            prompt.informativeText = feedback + "练习不执行动作。按 Esc 退出，只在本次会话累计次数。"
            prompt.addButton(withTitle: "开始")
            prompt.addButton(withTitle: "结束").keyEquivalent = "\u{1b}"
            guard prompt.runModal() == .alertFirstButtonReturn else { pauseForLocalInput(false); return }
            overlay.present(at: NSEvent.mouseLocation, config: config, items: items, preview: true) { [weak self] item in
                guard let self else { return }
                guard let item else { pauseForLocalInput(false); return }
                let hit = item.id == target.id
                practice.record(hit: hit, margin: overlay.previewMargin)
                DispatchQueue.main.async { ask(n + 1, hit ? "上次选对了。\n" : "上次选中「\(item.name)」。\n") }
            }
        }
        ask(0, "")
    }

    private func refreshSceneShortcuts() {
        if fileDropWheel.presented && !finderDragEnabled { fileDropWheel.dismiss() }
        guard let sceneShortcuts else { return }
        sceneShortcuts.captureChord = captureShortcut
        var wanted = Set<Int>()
        if monitor.isEnabled && !monitor.suspended && !monitor.diagnosing {
            wanted = Set(config.scenes.compactMap(\.shortcut).filter { (1...9).contains($0) })
            if captureShortcut != nil { wanted.insert(SceneShortcuts.captureID) }
            if searchShortcut { wanted.insert(SceneShortcuts.searchID) }
        }
        if !wanted.isEmpty && !config.rules.isEmpty &&
            config.profile(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) == nil {
            wanted.removeAll()
        }
        let unavailable = sceneShortcuts.update(wanted)
        if unavailable != unavailableShortcuts { unavailableShortcuts = unavailable }
    }

    var canOpenSearch: Bool {
        canOpenSettings && !monitor.suspended && !monitor.diagnosing &&
            pendingImport == nil && sceneDraft == nil && !showsPlugins && !showsSounds &&
            plugins.running == nil && NSApp?.modalWindow == nil
    }

    func beginSearch() {
        monitor.cancel()
        sender.cancel()
        pauseForLocalInput(true)
    }

    func searchNotice(_ message: String) { overlay.notice(message) }

    func performSearchAction(_ action: RingAction, front: NSRunningApplication?) {
        guard action.validationMessage == nil else { return }
        if action.kind == .window || action.kind == .keyPress || action.kind.isPaste || action.kind == .terminal {
            guard let front, !front.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier else {
                searchNotice("前台应用已切换，请重新搜索。")
                return
            }
        }
        if action.kind == .browser {
            runBrowser(action, command: action.browserCommand ?? .newTab)
        } else if let placement = action.placement, action.kind == .window {
            let plan = windows.prepare(app: front, preview: false, point: NSEvent.mouseLocation)
            let resolved = action.forPresentation(plan: plan, displays: NSScreen.screens.count)
            windows.execute(resolved.placement ?? placement) { [weak self] in self?.searchNotice($0) }
        } else if action.kind.isPaste {
            paste(action, to: KeySender.capture(front))
        } else if let chord = action.chord, action.kind == .keyPress {
            sender.send(chord, to: KeySender.capture(front), trigger: config.trigger) { [weak self] in
                self?.searchNotice($0.message)
            }
        } else {
            run(action, fromFinder: front?.bundleIdentifier == "com.apple.finder")
        }
    }

    func pauseForLocalInput(_ active: Bool) {
        localInputActive = active
        synchronize()
        if !active { refreshAccess() }
    }

    func offerFirstPractice(in defaults: UserDefaults) {
        let key = "orbit.didOfferPractice"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        guard access == .needsPermission, config == .fresh,
              !ConfigurationStore(defaults: defaults).hasSavedSettings else { return }
        guideStep = .practice
        showsAccess = true
    }

    func canPracticeLocally(with flags: NSEvent.ModifierFlags) -> Bool {
        showsAccess && guideStep == .practice && access == .needsPermission &&
        config.trigger == .option && !localInputActive && !overlay.isPreview &&
        flags.intersection([.option, .command, .control, .shift, .function]) == .option
    }

    func finishPractice(_ action: RingAction?) {
        if let action { guideStep = .selected(action.displayName) }
    }

    func returnedToStudio() {
        checkAccessOnReturn()
        guard let previous = waitingForSettings else { return }
        waitingForSettings = nil
        if previous == .needsPermission && access == .needsAccessibility {
            guideStep = .enable
            showsAccess = true
        } else if access != .running && access != .paused {
            showToast("快捷键还未开启，可以继续试用轮盘")
        }
    }

    func checkAccessOnReturn() {
        guard !overlay.isPreview, !localInputActive else { return }
        refreshAccess(knownPermission: config.enabled ? monitor.recheck() : nil)
    }

    func refreshAccess(knownPermission: TriggerPermission? = nil) {
        guard !overlay.isPreview, !localInputActive else { return }
        let next: AccessState
        if !config.enabled || monitor.suspended { next = .paused }
        else if monitor.isListening { next = .running }
        else { next = .disconnected(knownPermission ?? monitor.permission) }
        if next != access { access = next }
        if next == .running || next == .paused {
            if next == .running && (showsAccess || waitingForSettings != nil) {
                showToast("已开启，按住 \(config.trigger.title) 就能唤出轮盘")
            }
            waitingForSettings = nil
            if showsAccess { showsAccess = false }
        }
    }

    func setListening(_ enabled: Bool) {
        // Honour the action the user saw, even if a retry connected while the menu was open.
        if config.enabled != enabled { config.enabled = enabled }
        checkAccessOnReturn()
        guideStep = .enable
        showsAccess = enabled && access != .running && access != .paused
    }

    func requestAccess() {
        checkAccessOnReturn()
        switch access {
        case .needsAccessibility:
            waitingForSettings = access
            showsAccess = false
            KeySender.openPrivacySettings()
        case .needsPermission:
            waitingForSettings = access
            showsAccess = false
            _ = CGRequestListenEventAccess()
            checkAccessOnReturn()
            if access == .needsPermission { openPrivacy() }
        case .running, .reconnecting, .paused: break
        }
    }

    var canOpenSettings: Bool {
        !showsAccess && !localInputActive && !overlay.isPreview && drop == nil
    }

    var canReuseStudio: Bool {
        page == .wheel && canOpenSettings && !monitor.suspended && !diagnosing &&
        !showsSounds && !showsPlugins && pendingImport == nil && sceneDraft == nil &&
        !canUndoEdit && !canRedoEdit && !settingsSaveFailed
    }

    func openSettings(_ section: SettingsCategory? = nil) {
        if parent != nil { exitGroup() }
        if let section { settingsCategory = section }
        page = .preferences
    }

    // Resolve the current profile at click time. Customized and nested actions
    // may have moved since the preferences pane was opened.
    func actionLocation(_ kind: ActionKind) -> (root: Int, child: Int?)? {
        for (root, action) in editingProfile.actions.enumerated() {
            if action.kind == kind { return (root, nil) }
            if action.kind == .group, let child = action.children?.firstIndex(where: { $0.kind == kind }) {
                return (root, child)
            }
        }
        return nil
    }

    @discardableResult
    func revealAction(_ kind: ActionKind) -> Bool {
        guard let location = actionLocation(kind) else { return false }
        if parent != nil { exitGroup() }
        selected = location.root
        if let child = location.child { enterGroup(); selected = child }
        page = .wheel
        return true
    }

    var screenshotHistory: ScreenshotHistory { screenshotPreview.history }
    func openRecentScreenshots() { screenshotPreview.showRecent() }

    func openPrivacy(screen: Bool = false) {
        let key = screen ? "Privacy_ScreenCapture" : "Privacy_ListenEvent"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(key)") {
            NSWorkspace.shared.open(url)
        }
    }

    func preview(holdingTrigger: Bool = false) {
        begin(at: NSEvent.mouseLocation, preview: true, holdingTrigger: holdingTrigger)
    }

    func practiceDirections(_ profile: WheelProfile, tasks: [DirectionReview.Row]) {
        guard !overlay.isPreview, !localInputActive else { return }
        monitor.cancel()
        pauseForLocalInput(true)
        func ask(_ index: Int, feedback: String) {
            guard tasks.indices.contains(index), let target = tasks[index].target else {
                pauseForLocalInput(false)
                overlay.notice("全部练习完成，未执行任何动作。")
                return
            }
            let alert = NSAlert()
            alert.messageText = "方向练习  \(index + 1) / \(tasks.count)"
            let suffix = target.kind == .group ? "下的任一已配置动作" : ""
            alert.informativeText = feedback + "请在新轮盘中选中「\(target.displayName)」\(suffix)。\n\n练习不会执行动作，按 Esc 可退出。"
            alert.addButton(withTitle: "开始练习")
            alert.addButton(withTitle: "结束").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { pauseForLocalInput(false); return }
            overlay.present(at: NSEvent.mouseLocation, config: config, items: profile.actions, preview: true) { [weak self] pick in
                guard let pick else { self?.pauseForLocalInput(false); return }
                let row = tasks[index]
                let hit = row.matches(pick)
                let next = hit ? "选对了。\n\n" : "刚才选中「\(pick.displayName)」。再试一次。\n\(row.text)\n\n"
                DispatchQueue.main.async { ask(hit ? index + 1 : index, feedback: next) }
            }
        }
        ask(0, feedback: "")
    }

    private func previewText(_ completion: @escaping (TextOperation) -> Void) {
        guard !overlay.isPreview && !localInputActive else { return }
        monitor.cancel()
        monitor.isEnabled = false
        overlay.present(at: NSEvent.mouseLocation, config: config, items: SelectionMenu.entries, preview: true) { [weak self] item in
            guard let self else { return }
            synchronize()
            refreshAccess()
            if let item, let operation = SelectionMenu.operation(for: item) { completion(operation) }
        }
    }

    func replay() {
        replayID += 1
    }

    private func begin(at point: NSPoint, preview: Bool, quick: Bool = false,
                       releasedAt: NSPoint? = nil, holdingTrigger: Bool = false) {
        guard !overlay.isPreview && !localInputActive else { return }
        browserTask?.cancel()
        sender.cancel()
        if preview {
            monitor.cancel()
            monitor.isEnabled = false
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let profile = preview ? editingProfile : config.profile(for: front?.bundleIdentifier) else { return }
        if !preview, let shot = projectWheel.press {
            guard shot.project.isCurrent(plugins.installed), shot.generation == projectWheel.generation else {
                overlay.notice("工作区已更改，请在菜单栏重新选择项目。")
                return
            }
            overlay.present(at: point, config: config, items: shot.items, preview: false,
                            quick: quick, releasedAt: releasedAt, projectName: shot.project.name) { [weak self] item in
                guard let self, let item else { return }
                Task { await self.performProjectItem(item, shot: shot) }
            }
            return
        }
        if let source = SelectionReader.read(front: front, enabled: tools.automaticSelection, preview: preview) {
            overlay.present(at: point, config: config, items: SelectionMenu.entries, preview: false,
                            quick: quick, releasedAt: releasedAt) { [weak self] item in
                guard let item, let op = SelectionMenu.operation(for: item) else { return }
                let request = TextRequest(source: source, operation: op)
                DispatchQueue.main.async { [weak self] in
                    guard front?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
                    self?.showTextPanel?(request)
                }
            }
            return
        }
        let plan = profile.hasWindowPlacement ? windows.prepare(app: front, preview: preview, point: point) : nil
        let screens = plan?.desktop.screens.count ?? NSScreen.screens.count
        let activeProfile = preview ? profile : ContextWheel.applying(config, to: profile, bundle: front?.bundleIdentifier, displays: screens)
        let target = !preview && (activeProfile.hasKeyPress || activeProfile.needsPasteTarget) ? KeySender.capture(front) : .unavailable
        let menu = activeProfile.actions.map { $0.forPresentation(plan: plan, displays: screens) }
        var folderMenu = menu
        let finder = FinderActions(menu: &folderMenu, front: front, preview: preview)
        overlay.present(at: point, config: config, items: folderMenu, preview: preview, plan: plan,
                        quick: quick, releasedAt: releasedAt, holdingTrigger: holdingTrigger) { [weak self] action in
            guard let self else { return }
            defer { windows.clearTarget() }
            if preview {
                monitor.isEnabled = config.enabled
                refreshAccess()
                if showsAccess {
                    finishPractice(action)
                    return
                }
                if let action {
                    if let chord = action.chord {
                        showToast("试用「\(action.displayName)」 · \(chord.title) 未发送")
                    } else { showToast("试用了「\(action.displayName)」，未执行动作") }
                } else {
                    showToast("试用已取消，没有执行动作")
                }
            } else if let action, action.kind.isPaste, action.validationMessage == nil {
                paste(action, to: target)
            } else if let action, action.kind == .window, let placement = action.placement, action.validationMessage == nil {
                windows.execute(placement) { [weak self] message in self?.overlay.notice(message) }
            } else if let action, action.kind == .keyPress, let chord = action.chord, action.validationMessage == nil {
                sender.send(chord, to: target, trigger: config.trigger) { [weak self] issue in
                    if issue == .editor {
                        self?.showToast(issue.message)
                        return
                    }
                    let alert = NSAlert()
                    alert.messageText = "未发送 \(chord.title)"
                    alert.informativeText = issue.message
                    if issue == .permission { alert.addButton(withTitle: "打开辅助功能设置") }
                    alert.addButton(withTitle: "好")
                    NSApp.activate(ignoringOtherApps: true)
                    if alert.runModal() == .alertFirstButtonReturn && issue == .permission {
                        KeySender.openPrivacySettings()
                    }
                }
            } else if let action, let command = finder.command(action) {
                finder.perform(command, tools: tools, runner: runner) { [weak self] in self?.overlay.notice($0) }
            } else if let action, action.kind == .browser, let command = action.browserCommand {
                runBrowser(action, command: command)
            } else if let action {
                run(action, fromFinder: front?.bundleIdentifier == "com.apple.finder")
            }
        }
    }

    func sampleColor(rgb: Bool) {
        ClipboardWheel.pickColor(rgb ? .colorRGB : .colorHex) { [weak self] in self?.overlay.notice($0) }
    }

    func runBrowser(_ action: RingAction, command: BrowserWheel.Command) {
        browserTask?.cancel()
        sender.cancel()
        browserTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await command.perform(action, sender: sender, trigger: config.trigger) { [weak self] message in
                    self?.overlay.notice(message)
                }
            } catch {
                if !Task.isCancelled { overlay.notice(error.localizedDescription) }
            }
        }
    }

    func selectProject(_ project: ProjectWheel?) {
        monitor.cancel()
        projectWheel.select(project)
    }

    private func performProjectItem(_ action: RingAction, shot: ProjectWheelSelection.Press) async {
        guard shot.items.contains(action), action.kind != .unassigned, action.validationMessage == nil,
              projectWheel.valid(shot, config: config, plugins: plugins.installed), plugins.running == nil else {
            overlay.notice("项目、前台窗口或运行状态已变化，请重试。")
            return
        }
        do {
            switch action.kind {
            case .plugin:
                plugins.start(action.target, runner: runner) { [weak self] message in self?.overlay.notice(message) }
            case .application:
                let folder = RingAction(kind: .folder, target: shot.project.link.directory)
                guard let url = try await folder.workingDirectory(), WorkflowExecution.supportsProject(action.target),
                      projectWheel.valid(shot, config: config, plugins: plugins.installed) else {
                    throw LayoutFailure("请检查项目目录、编辑器和前台窗口。")
                }
                try await NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: action.target),
                                                  configuration: NSWorkspace.OpenConfiguration())
            case .terminal, .folder, .website:
                try await runner.open(action)
            default: return
            }
        } catch { overlay.notice(error.localizedDescription) }
    }

    func bindScript(_ item: LibraryScript) {
        guard item.enabled, items.indices.contains(selected) else { return }
        let old = items[selected]
        endTyping()
        items[selected] = old.rebound(to: RingAction(id: old.id, kind: .scriptRef, name: item.name, target: item.id.uuidString))
        page = .wheel
        showToast("已绑定「\(item.name)」，可按 ⌘Z 撤销。")
    }

    private func paste(_ action: RingAction, to target: KeySender.Destination) {
        ClipboardWheel.paste(smart: action.kind == .pasteSmart, sender: sender, target: target,
                             trigger: config.trigger) { [weak self] in self?.overlay.notice($0) }
    }

    func run(_ action: RingAction, fromFinder: Bool = false) {
        if action.kind.isColor {
            DispatchQueue.main.async { [weak self] in
                ClipboardWheel.pickColor(action.kind) { [weak self] in self?.overlay.notice($0) }
            }
            return
        }
        if action.kind.isPaste { return }
        if action.kind == .layoutRef {
            guard persists else { return }
            DispatchQueue.main.async { LayoutLibrary.shared.run(action.target) }
            return
        }
        if action.kind == .scriptRef {
            guard let item = ScriptShelf.shared.find(action.target), item.enabled else {
                overlay.notice("脚本已停用或不存在，请重新选择。")
                return
            }
            runScene(item.singleRun) { [weak self] message in self?.overlay.notice(message) }
            return
        }
        if action.kind == .search {
            if action.validationMessage == nil { showSearch?(action.searchScope ?? .all) }
            return
        }
        if action.kind == .scene {
            guard let scene = config.scenes.first(where: { $0.id.uuidString == action.target }) else {
                overlay.notice("场景不可用，请重新选择。")
                return
            }
            runScene(scene) { [weak self] message in self?.overlay.notice(message) }
            return
        }
        if action.kind == .plugin {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                plugins.start(action.target, runner: runner) { [weak self] message in
                    self?.overlay.notice(message)
                }
            }
            return
        }
        if action.kind == .textTools {
            DispatchQueue.main.async { [weak self] in self?.showTextPanel?(.manual) }
            return
        }
        if let section = action.kind.tool {
            DispatchQueue.main.async { [weak self] in self?.showTool?(section) }
            return
        }
        // Clear the last banner before a repeated capture, including quick flicks.
        let isCapture = action.kind == .screenshot || action.kind == .captureClipboard
        if isCapture {
            guard !monitor.suspended, !FrozenCapture.active else { return }
            screenshotPreview.dismiss()
            overlay.hideNotice()
            let delay = UserDefaults.standard.integer(forKey: CaptureOptions.delay)
            if action.captureCommand != .recent, !UserDefaults.standard.bool(forKey: CaptureOptions.system),
               delay > 0, CaptureOptions.delays.contains(delay) {
                overlay.notice("\(delay) 秒后冻结画面，按 Esc 取消")
            }
        }
        let dispatch = { [weak self] in
            guard let self else { return }
            self.runner.run(action, fromFinder: fromFinder, onCapture: { [weak self] result in
                switch result {
                case .notice(let message): self?.overlay.notice(message)
                case .recent: self?.screenshotPreview.showRecent()
                case .process(let image, let command):
                    self?.screenshotPreview.process(image, command: command)
                case .preview(let image, let status, let retryPNG):
                    self?.screenshotPreview.present(image, status: status, retryPNG: retryPNG)
                }
            }) { [weak self] message in
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "未能执行「\(action.displayName)」"
                alert.informativeText = message
                alert.alertStyle = .warning
                if isCapture { alert.addButton(withTitle: "打开屏幕录制设置") }
                alert.addButton(withTitle: "好")
                if alert.runModal() == .alertFirstButtonReturn && isCapture {
                    self?.openPrivacy(screen: true)
                }
            }
        }
        if isCapture { dispatch() }
        else { DispatchQueue.main.async { dispatch() } }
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

    // Restore only the wheel, leaving application rules, permissions and settings intact.
    private struct WheelEdit {
        let actions: [RingAction]
        let parent: UUID?
        let selection: Int
    }
    private var past: [WheelEdit] = []
    private var future: [WheelEdit] = []
    private var typing: String?
    var acceptsWheelShortcuts: Bool {
        page == .wheel && canOpenSettings
    }
    var canUndoEdit: Bool { !past.isEmpty }
    var canRedoEdit: Bool { !future.isEmpty }

    private var snapshot: WheelEdit {
        WheelEdit(actions: editingProfile.actions, parent: parentID, selection: selected)
    }

    func endTyping() { typing = nil }

    func clearWheelHistory() {
        if canUndoEdit || canRedoEdit { objectWillChange.send() }
        past.removeAll()
        future.removeAll()
        endTyping()
    }

    private func recordEdit(field: String? = nil) {
        if let field, field == typing { return }
        typing = field
        if past.count == 32 { past.removeFirst() }
        past.append(snapshot)
        future.removeAll()
    }

    func restoreEdit(redo: Bool) {
        let current = snapshot
        let target: WheelEdit
        if redo {
            guard let entry = future.popLast() else { return }
            past.append(current)
            target = entry
        } else {
            guard let entry = past.popLast() else { return }
            future.append(current)
            target = entry
        }
        endTyping()
        drop = nil
        selected = 0
        parentID = nil
        let index = profileIndex
        config.profiles[index].actions = target.actions
        parentID = target.parent
        selected = target.selection
        showToast(redo ? "已重做分区编辑" : "已撤销分区编辑")
    }

    // Consecutive keystrokes in one text field constitute one wheel edit.
    private func typingField(for updated: [RingAction]) -> String? {
        let old = items
        guard old.indices.contains(selected), old.count == updated.count,
              old[selected].id == updated[selected].id else { return nil }
        var copy = old
        let key = old[selected].id.uuidString
        copy[selected].name = updated[selected].name
        if copy == updated { return key + "/name" }
        copy = old
        copy[selected].target = updated[selected].target
        return copy == updated ? key + "/target" : nil
    }

    var items: [RingAction] {
        get { parent?.children ?? editingProfile.actions }
        set {
            guard items != newValue else { return }
            recordEdit(field: typingField(for: newValue))
            if selected >= newValue.count { selected = max(0, newValue.count - 1) }
            let index = profileIndex
            if let group = parentIndex {
                var updated = config.profiles[index].actions[group]
                updated.children = newValue
                if updated.primaryAction == nil {
                    updated.primaryID = nil
                    updated.submenuDisabled = nil
                }
                config.profiles[index].actions[group] = updated
            } else { config.profiles[index].actions = newValue }
        }
    }

    func edit(_ id: UUID) {
        guard config.profiles.contains(where: { $0.id == id }) else { return }
        if id != editingID { clearWheelHistory() }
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

    func locatePending() {
        let pending = editingProfile.pending
        guard !pending.isEmpty else { return }
        let current = pending.firstIndex { $0.parent == parentID && $0.position == selected }
        let start = (page == .wheel ? current : nil) ?? -1
        let destination = pending[(start + 1) % pending.count]
        selected = 0
        parentID = destination.parent
        selected = destination.position
        page = .wheel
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

    func updateRule(for bundle: String, name: String, mode: AppRuleMode) {
        guard !bundle.isEmpty else { return }
        switch mode {
        case .inherit: config.rules.removeAll { $0.id == bundle }
        case .disabled: bind(AppRule(id: bundle, name: name, profileID: nil))
        case .bound(let id):
            guard config.profiles.contains(where: { $0.id == id }) else { return }
            bind(AppRule(id: bundle, name: name, profileID: id))
        }
    }

    func appendAction() {
        guard items.count < Configuration.capacity.upperBound else { return }
        items.append(RingAction(kind: .folder, target: "~"))
        selected = items.count - 1
    }

    func duplicateAction() {
        let index = selected
        guard items.count < Configuration.capacity.upperBound, items.indices.contains(index) else { return }
        let copy = items[index].duplicate()
        items.insert(copy, at: index + 1)
        selected = index + 1
        showToast("已复制到第 \(selected + 1) 个分区，可独立修改")
    }

    func removeAction() {
        let index = selected
        guard items.count > Configuration.capacity.lowerBound, items.indices.contains(index) else { return }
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
        items[index] = proposal.old.rebound(to: proposal.new)
        selected = index
        showToast("已添加「\(proposal.new.displayName)」")
    }

    struct SceneBinding: Identifiable, Equatable {
        let id: UUID
        let parent: UUID?
        let position: Int
        let old: RingAction
        let scene: SavedScene
        let location: String
    }

    func proposedBinding(for scene: SavedScene) -> SceneBinding? {
        guard items.indices.contains(selected), config.scenes.contains(scene) else { return nil }
        let path = [editingProfile.name, parent?.displayName, "第 \(selected + 1) 个分区"].compactMap { $0 }
        return SceneBinding(id: editingID, parent: parentID, position: selected, old: items[selected],
                            scene: scene, location: path.joined(separator: " / "))
    }

    func bindScene(_ binding: SceneBinding) {
        guard proposedBinding(for: binding.scene) == binding else {
            showToast("场景或分区已改变，请重新选择。")
            return
        }
        if binding.old.kind == .scene && binding.old.target == binding.scene.id.uuidString {
            page = .wheel
            showToast("此分区已绑定该场景。")
            return
        }
        let replacement = RingAction(id: binding.old.id, kind: .scene, name: binding.scene.recipe.name,
                                     target: binding.scene.id.uuidString)
        endTyping()
        items[selected] = binding.old.rebound(to: replacement)
        page = .wheel
        showToast("已绑定「\(binding.scene.recipe.name)」，可按 ⌘Z 撤销。")
    }

    func restoreWheel() {
        recordEdit()
        selected = 0
        parentID = nil
        let index = profileIndex
        config.profiles[index].actions = RingAction.eightDefaults.map { $0.duplicate() }
        showToast("当前轮盘已恢复默认分区")
    }

    func runScene(_ scene: SavedScene, checkOnly: Bool = false, onError: @escaping (String) -> Void) {
        let terminal = UserDefaults.standard.string(forKey: TerminalApp.defaultKey) ?? TerminalApp.systemID
        let prefill = ScenePrefill.system { [weak self] id in self?.config.profile(for: id) != nil }
        plugins.startScene(scene, checkOnly: checkOnly, terminalID: terminal, prefill: prefill, open: { [runner] action in
            try await runner.open(action, reuseApps: scene.reuseApps ?? true)
        }, copy: { text in
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }, showIssues: { [weak self] in
            self?.selectedScene = scene.id
            self?.revealScenes?()
        }, onSkipped: { [weak self] message in
            if NSApp?.isActive != true { self?.overlay.notice(message) }
        }, onError: onError)
    }

    // Flush older edits before rotating the backup. Skip the second save normally scheduled by didSet.
    private func commitImport(_ next: Configuration) -> Bool {
        guard next.validLayout else { return false }
        if persists {
            saver.finish()
            let store = ConfigurationStore(defaults: .standard)
            let snapshot = store.read()
            guard snapshot.recovery == nil, snapshot.configuration == config else { return false }
            if !store.hasSavedSettings && !store.save(config) { return false }
            guard store.save(next) else { return false }
        }
        committingImport = true
        defer { committingImport = false }
        config = next
        return true
    }

    func importPack(_ draft: ScenePack.Draft, before: Configuration, applyTheme: Bool) throws {
        guard config == before, plugins.running == nil, pendingImport == nil, sceneDraft == nil,
              !config.profiles.contains(where: { $0.id == draft.wheel.id || ProfileArchive.sameName($0.name, draft.wheel.name) })
        else { throw PortableImport.Issue.stale }
        var next = applyTheme ? draft.theme.applying(to: config) : config
        for scene in draft.scenes {
            let copy = try scene.prepared(existing: next.scenes)
            next.scenes.append(copy)
        }
        next.profiles.append(draft.wheel)
        guard draft.workflows.allSatisfy({ entry in
            plugins.plugin(entry.id) == nil && !plugins.installed.contains { ProfileArchive.sameName($0.manifest.name, entry.manifest.name) }
        }) else { throw PortableImport.Issue.stale }
        let undo = RecentImport(name: draft.wheel.name, before: config, wheel: editingID, scene: selectedScene, projects: draft.workflows)
        guard commitImport(next) else { throw PortableImport.Issue.save }
        plugins.appendReviewedProjects(draft.workflows)
        recentImport = undo
        edit(draft.wheel.id)
        page = .profiles
    }

    func importCopy(_ draft: PortableImport) throws {
        var next = config
        let name: String
        switch draft {
        case .scene(let scene):
            guard !config.scenes.contains(where: { $0.id == scene.id }) else { throw PortableImport.Issue.stale }
            let copy = try prepareScene(scene)
            next.scenes.append(copy)
            name = copy.recipe.name
        case .wheel(let wheel):
            guard !config.profiles.contains(where: { $0.id == wheel.id || ProfileArchive.sameName($0.name, wheel.name) })
            else { throw PortableImport.Issue.stale }
            next.profiles.append(wheel)
            name = wheel.name
        }
        let undo = RecentImport(name: name, before: config, wheel: editingID, scene: selectedScene)
        guard commitImport(next) else { throw PortableImport.Issue.save }
        recentImport = undo
        switch draft {
        case .scene(let scene): selectedScene = scene.id; page = .scenes
        case .wheel(let wheel): edit(wheel.id); page = .profiles
        }
    }

    func undoImport(_ expected: RecentImport) throws {
        guard let undo = recentImport, undo.id == expected.id, plugins.running == nil,
              pendingImport == nil, sceneDraft == nil else { throw PortableImport.Issue.stale }
        guard undo.projects.allSatisfy({ plugins.plugin($0.id) == $0 }) else { throw PortableImport.Issue.stale }
        guard commitImport(undo.before) else { throw PortableImport.Issue.save }
        for entry in undo.projects { plugins.remove(entry.id) }
        if !config.profiles.contains(where: { $0.id == editingID }) { edit(undo.wheel) }
        if let id = selectedScene, !config.scenes.contains(where: { $0.id == id }) { selectedScene = undo.scene }
    }

    private func triggerScene(_ number: Int) {
        guard monitor.isEnabled, !monitor.suspended, !monitor.diagnosing, !localInputActive, !overlay.isPreview, !showsAccess,
              pendingImport == nil, sceneDraft == nil,
              NSApp.modalWindow == nil, NSApp.keyWindow?.sheetParent == nil,
              config.profile(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) != nil,
              let scene = config.scenes.first(where: { $0.shortcut == number }) else { return }
        monitor.cancel()
        runScene(scene) { [weak self] message in self?.overlay.notice(message) }
    }

    private func prepareScene(_ draft: SavedScene) throws -> SavedScene {
        let scene = try draft.prepared(existing: config.scenes)
        if let key = scene.shortcut, sceneShortcuts?.available(key) == false {
            throw SceneRecipe.Issue.shortcut
        }
        return scene
    }

    func saveScene(_ draft: SavedScene) throws {
        let scene = try prepareScene(draft)
        var next = config
        if let index = next.scenes.firstIndex(where: { $0.id == scene.id }) {
            let old = next.scenes[index]
            next.scenes[index] = scene
            if old.recipe.name != scene.recipe.name {
                func rename(_ item: RingAction) -> RingAction {
                    var copy = item
                    if item.kind == .scene, item.target == scene.id.uuidString, item.name == old.recipe.name {
                        copy.name = scene.recipe.name
                    }
                    copy.children = item.children?.map(rename)
                    return copy
                }
                for i in next.profiles.indices { next.profiles[i].actions = next.profiles[i].actions.map(rename) }
                clearWheelHistory()
            }
        } else { next.scenes.append(scene) }
        config = next
        selectedScene = scene.id
        page = .scenes
    }

    func removeScene(_ id: UUID) {
        if plugins.running == id.uuidString { plugins.cancel() }
        clearWheelHistory()
        var next = config
        next.removeScenes(matching: id)
        selectedScene = next.scenes.first?.id
        config = next
    }

    func installPlugin(_ manifest: PluginManifest, editor: InstalledPlugin? = nil) throws {
        try plugins.install(manifest, editor: editor)
        detachMissing(id: manifest.id, keeping: Set(manifest.commands.map(\.id)))
    }

    func uninstallPlugin(_ id: String) {
        plugins.remove(id)
        detachMissing(id: id, keeping: [])
    }

    private func detachMissing(id: String, keeping commands: Set<String>) {
        clearWheelHistory()
        func updated(_ action: RingAction) -> RingAction {
            if action.kind == .plugin, let reference = PluginManifest.reference(action.target),
               reference.plugin == id, !commands.contains(reference.command) {
                return action.rebound(to: RingAction(id: action.id, kind: .unassigned, name: action.name, symbol: action.symbol))
            }
            var copy = action
            copy.children = action.children?.map(updated)
            return copy
        }
        var next = config
        for i in next.profiles.indices {
            next.profiles[i].actions = next.profiles[i].actions.map(updated)
        }
        if next != config { config = next }
    }
}

enum Preset: String, CaseIterable, Identifiable {
    case copy = "复制当前轮盘"
    case eight = "八项通用工具"
    case original = "六项基础工具"
    case developer = "开发与文件"
    case editing = "文本编辑"
    case productivity = "日常效率"
    case windows = "窗口管理"
    var id: String { rawValue }

    func items(copying profile: WheelProfile) -> [RingAction] {
        switch self {
        case .copy: return profile.actions.map { $0.duplicate() }
        case .eight: return RingAction.eightDefaults.map { $0.duplicate() }
        case .original: return RingAction.dailyDefaults.map { $0.duplicate() }
        case .editing: return KeyChord.editorActions()
        case .windows: return WindowPlacement.preset()
        case .productivity:
            return [RingAction.clipboardShot(), RingAction(kind: .recentFiles),
                    RingAction(kind: .favorites), RingAction(kind: .browser),
                    RingAction(kind: .clipboardHistory)]
        case .developer:
            return [RingAction.clipboardShot(),
                    RingAction(kind: .group, name: "常用目录", symbol: "folder"),
                    RingAction(kind: .terminal, name: "终端"),
                    RingAction(kind: .browser),
                    RingAction(kind: .folder, name: "应用程序", symbol: "app", target: "/Applications")]
        }
    }
}
