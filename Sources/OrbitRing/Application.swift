import AppKit
import OSLog
import SwiftUI

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var model: AppModel!
    private var studio: StudioWindow?
    private let recentStudio = WindowReuse<StudioWindow>(lifetime: 1.5)
    private var lastStudioFrame: NSRect?
    private var item: NSStatusItem?
    private var diagnosticItem: NSMenuItem?
    private var pauseItem: NSMenuItem?
    private var pluginStop: NSMenuItem?
    private var profilesItem: NSMenuItem?
    private let projectMenu = NSMenuItem(title: "项目轮盘", action: nil, keyEquivalent: "")
    private var frontRules: NSMenuItem?
    private struct RuleCommand {
        let bundle: String
        let name: String
        let mode: AppRuleMode
    }
    private var toolPanel: ToolPanel?
    private var textPanel: TextPanel?
    private var testingUI = false
    private var launchLink: URL?

    static func main() {
        // Exercise the same engine probe as a normal launch, without loading user settings or starting listeners.
        if CommandLine.arguments.dropFirst().elementsEqual(["--print-engine"]) {
            print(GestureEngine.rust ? "rust" : "native")
            return
        }
        // Ignore unsupported command modes without opening the desktop from a stale launcher.
        if CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") && $0 != "--render-ui" }) { return }
        let app = NSApplication.shared
        let delegate = Application()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("--render-ui") {
            testingUI = true
            model = AppModel(config: .fresh, persists: false)
            makeStudio()
            renderUI()
            return
        }
        #endif
        do {
            let store = ConfigurationStore(defaults: .standard)
            guard var config = try store.open(confirm: confirmRecovery) else {
                NSApp.terminate(nil)
                return
            }
            try store.upgradeWheel(&config)
            model = AppModel(config: config)
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法安全恢复轮盘设置"
            alert.informativeText = "请重新打开 Vekori 再试。"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        model.showSearch = { [weak self] in self?.presentSearch($0) }
        model.discardClosedStudio = { [weak self] in self?.recentStudio.discard() }
        model.showTool = { [weak self] in self?.openPanel($0) }
        model.revealScenes = { [weak self] in self?.showScenes() }
        model.showTextPanel = { [weak self] in self?.openText($0) }
        installMenu()
        model.start()
        let engine = GestureEngine.rust ? "Rust" : "Swift"
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "Vekori", category: "GestureEngine")
            .notice("Selected gesture engine: \(engine, privacy: .public)")
        if !Self.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent) { showStudio() }
        if let link = launchLink {
            launchLink = nil
            DispatchQueue.main.async { [weak self] in self?.previewLink(link) }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !testingUI, urls.count == 1, let url = urls.first, url.scheme == "orbitring" else { return }
        // Launch Services can deliver the URL before applicationDidFinishLaunching.
        if model == nil { launchLink = url }
        else { previewLink(url) }
    }

    private func previewLink(_ url: URL) {
        guard studio?.attachedSheet == nil, model.pendingImport == nil, model.sceneDraft == nil,
              NSApp.modalWindow == nil else {
            NSSound.beep()
            return
        }
        do {
            guard UserDefaults.standard.bool(forKey: PortableImport.enabledKey) else {
                let alert = NSAlert()
                alert.messageText = "链接预览已关闭"
                alert.informativeText = "可在「偏好设置」中开启，或在「场景」中粘贴导入链接。"
                alert.runModal()
                return
            }
            let link = url.absoluteString
            guard link.hasPrefix(PortableImport.prefix), link.utf8.count <= PortableImport.linkLimit
            else { throw PortableImport.Issue.invalidLink }
            let preview = try PortableImport.preview(link, config: model.config)
            showStudio()
            model.pendingImport = preview
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法预览导入链接"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func confirmRecovery(_ reason: ConfigurationStore.Recovery) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let action: String
        switch reason {
        case .backup, .olderVersion:
            let source = reason == .backup ? "上次备份" : "旧版配置"
            alert.messageText = "从\(source)恢复轮盘？"
            alert.informativeText = "当前设置缺失或无法读取。恢复后可能缺少最近的修改。"
            action = "恢复轮盘"
        case .unknownTrigger:
            alert.messageText = "当前版本不支持已保存的触发键"
            alert.informativeText = "可以保留轮盘，暂时改用 ⌥ Option 并暂停监听。请在偏好设置中重新选择触发键。"
            action = "保留轮盘并暂停监听"
        case .reset:
            alert.messageText = "没有找到可用的轮盘配置"
            alert.informativeText = "重置后会使用默认轮盘和设置。"
            action = "重置轮盘设置"
        }
        alert.informativeText += "\n原始数据会保留在本机。选择退出将不更改任何设置。"
        alert.addButton(withTitle: "退出并保留原配置").keyEquivalent = "\r"
        alert.addButton(withTitle: action)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        let login = AEKeyword(keyAELaunchedAsLogInItem)
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == login
            || event.paramDescriptor(forKeyword: login)?.booleanValue == true
            || event.attributeDescriptor(forKeyword: login)?.booleanValue == true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !testingUI {
            textPanel?.dismissPanel()
            toolPanel?.dismissPanel()
            model?.stop()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard model != nil else { return false }
        showStudio()
        return true
    }

    private func installMenu() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        let mark = NSImage(named: "OrbitRingTemplate")
            ?? NSImage(systemSymbolName: "circle.grid.2x2", accessibilityDescription: "Vekori")
        mark?.size = NSSize(width: 18, height: 18)
        mark?.isTemplate = true
        mark?.accessibilityDescription = "Vekori · 维刻"
        status.button?.image = mark
        status.button?.toolTip = "Vekori · 维刻"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(entry("编辑轮盘…", #selector(showStudio)))
        menu.addItem(entry("偏好设置…", #selector(showPreferences), ","))
        menu.addItem(entry("超级搜索…", #selector(openSearch), "k"))
        menu.addItem(entry("试用轮盘", #selector(previewRing)))
        let diagnostic = entry("试按触发键…", #selector(diagnoseTrigger))
        diagnosticItem = diagnostic
        menu.addItem(diagnostic)
        let toolMenu = NSMenu(title: "效率工具")
        toolMenu.addItem(entry("划词工具…", #selector(manualText)))
        toolMenu.addItem(entry("屏幕取色 · HEX", #selector(pickHex)))
        toolMenu.addItem(entry("屏幕取色 · RGB", #selector(pickRGB)))
        toolMenu.addItem(.separator())
        for section in ToolSection.allCases {
            let action = entry(section.title, #selector(openMenuTool(_:)))
            action.representedObject = section.rawValue
            action.image = NSImage(systemSymbolName: section.icon, accessibilityDescription: nil)
            toolMenu.addItem(action)
        }
        toolMenu.addItem(.separator())
        toolMenu.addItem(entry("管理效率工具…", #selector(manageTools)))
        menu.addItem(withTitle: "效率工具", action: nil, keyEquivalent: "").submenu = toolMenu
        menu.addItem(entry("插件管理…", #selector(showPlugins)))
        menu.addItem(entry("我的场景…", #selector(showScenes)))
        let stopFlow = entry("停止工作流", #selector(stopPlugin))
        pluginStop = stopFlow
        menu.addItem(stopFlow)
        let profiles = NSMenuItem(title: "默认轮盘", action: nil, keyEquivalent: "")
        profiles.submenu = NSMenu()
        profilesItem = profiles
        menu.addItem(profiles)
        projectMenu.submenu = NSMenu()
        menu.addItem(projectMenu)
        let appRules = NSMenuItem(title: "当前应用", action: nil, keyEquivalent: "")
        appRules.submenu = NSMenu()
        frontRules = appRules
        menu.addItem(appRules)
        menu.addItem(.separator())
        let pause = entry("启用全局快捷键…", #selector(toggle(_:)))
        pauseItem = pause
        menu.addItem(pause)
        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        menu.addItem(entry("Vekori \(version) · 检查更新…", #selector(checkUpdates)))
        menu.addItem(entry("查看全部版本…", #selector(showReleases)))
        menu.addItem(entry("开源许可 · MIT", #selector(showLicense)))
        menu.addItem(entry("退出 Vekori", #selector(quit), "q"))
        status.menu = menu

        let bar = NSMenu()
        let appMenu = NSMenu(title: "Vekori")
        appMenu.addItem(entry("编辑轮盘…", #selector(showStudio)))
        appMenu.addItem(entry("偏好设置…", #selector(showPreferences), ","))
        appMenu.addItem(entry("超级搜索…", #selector(openSearch), "k"))
        appMenu.addItem(entry("检查更新…", #selector(checkUpdates)))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Vekori", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(entry("退出 Vekori", #selector(quit), "q"))
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
            ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = windowMenu
        NSApp.mainMenu = bar
    }

    private func entry(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let button = NSMenuItem(title: title, action: action, keyEquivalent: key)
        button.target = self
        return button
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.checkAccessOnReturn()
        let profiles = NSMenu()
        for profile in model.config.profiles {
            let choice = entry(profile.name, #selector(chooseProfile(_:)))
            choice.representedObject = profile.id.uuidString
            choice.state = profile.id == model.config.defaultID ? .on : .off
            profiles.addItem(choice)
        }
        profilesItem?.title = "默认轮盘 · \(model.config.profiles[model.config.defaultIndex].name)"
        profilesItem?.submenu = profiles
        updateProjectMenu()
        updateFrontRules()
        pluginStop?.isHidden = model.plugins.running == nil
        pluginStop?.title = model.plugins.running == model.plugins.sceneStatus?.scene.id.uuidString ? "停止场景" : "停止工作流"
        diagnosticItem?.title = model.diagnosing ? "取消试按" : "试按触发键…"
        pauseItem?.representedObject = model.access != .running
        switch model.access {
        case .running: pauseItem?.title = "暂停监听 \(model.config.trigger.title)"
        case .paused: pauseItem?.title = "恢复监听 \(model.config.trigger.title)"
        case .needsPermission: pauseItem?.title = "启用全局快捷键…"
        case .needsAccessibility: pauseItem?.title = "启用鼠标触发…"
        case .reconnecting: pauseItem?.title = "重新连接…"
        }
    }

    private func updateProjectMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let selected = model.projectWheel.selected
        let options = ProjectWheel.choices(model.plugins.installed)
        let active = options.first { $0 == selected }
        projectMenu.title = "项目轮盘" + (selected == nil ? "" : " · " + (active?.name ?? "请重新选择"))
        let normal = entry("使用原轮盘", #selector(selectProject(_:)))
        normal.state = selected == nil ? .on : .off
        menu.addItem(normal)
        menu.addItem(.separator())
        for project in options {
            let sameName = options.filter { $0.name == project.name }.count > 1
            let title = sameName ? project.command + " · " + project.link.directory : project.name
            let item = entry(title, #selector(selectProject(_:)))
            item.representedObject = project
            item.toolTip = project.link.directory + "\n" + project.command
            item.state = active == project ? .on : .off
            menu.addItem(item)
        }
        if options.isEmpty {
            let empty = menu.addItem(withTitle: "请创建并启用项目工作区", action: nil, keyEquivalent: "")
            empty.isEnabled = false
        }
        menu.addItem(.separator())
        let edit = entry("设置当前项目文档…", #selector(editProjectDocument))
        edit.isEnabled = active != nil
        menu.addItem(edit)
        menu.addItem(entry("管理项目工作区…", #selector(showPlugins)))
        projectMenu.submenu = menu
    }

    @objc private func selectProject(_ sender: NSMenuItem) {
        model.selectProject(sender.representedObject as? ProjectWheel)
    }

    @objc private func editProjectDocument() {
        guard let project = model.projectWheel.selected, project.isCurrent(model.plugins.installed) else { return }
        let alert = NSAlert()
        alert.messageText = "项目文档 · " + project.name
        alert.informativeText = project.link.directory + "\n地址仅存本机。清空后，文档方向保留为「待配置」。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 26))
        field.placeholderString = "https://…"
        field.stringValue = model.projectWheel.document(project)
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            do { try model.projectWheel.save(field.stringValue, for: project); break }
            catch { alert.informativeText = error.localizedDescription }
        }
    }

    private func updateFrontRules() {
        guard let parent = frontRules else { return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.activationPolicy == .regular, let bundle = app.bundleIdentifier,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            parent.isHidden = true
            return
        }
        let name = app.localizedName ?? bundle
        let active = model.config.ruleMode(for: bundle)
        parent.title = "当前应用 · \(name)"
        parent.isHidden = false
        let menu = NSMenu()
        func add(_ label: String, _ mode: AppRuleMode) {
            let button = entry(label, #selector(applyFrontRule(_:)))
            button.representedObject = RuleCommand(bundle: bundle, name: name, mode: mode)
            button.state = active == mode ? .on : .off
            menu.addItem(button)
        }
        add("跟随默认轮盘", .inherit)
        add("在此应用中停用", .disabled)
        menu.addItem(.separator())
        for profile in model.config.profiles { add(profile.name, .bound(profile.id)) }
        parent.submenu = menu
    }

    @objc private func applyFrontRule(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? RuleCommand else { return }
        model.chooseRule(for: choice.bundle, name: choice.name, mode: choice.mode)
    }

    @objc private func chooseProfile(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let id = UUID(uuidString: value),
              model.config.profiles.contains(where: { $0.id == id }) else { return }
        if model.chooseDefault(id) { model.edit(id) }
    }

    @objc private func checkUpdates() { model.updates.check() }

    @objc private func showPreferences() {
        guard studio?.attachedSheet == nil, NSApp.modalWindow == nil, model.canOpenSettings else { return }
        showStudio()
        guard model.canOpenSettings else { return }
        studio?.makeFirstResponder(nil)
        model.openSettings()
    }

    @objc private func showScenes() {
        showStudio()
        if let status = model.plugins.sceneStatus, model.plugins.running == status.scene.id.uuidString {
            model.selectedScene = status.scene.id
        }
        if studio?.attachedSheet == nil { model.page = .scenes }
    }

    @objc private func showPlugins() {
        showStudio()
        if studio?.attachedSheet == nil { model.showsPlugins = true }
    }

    @objc private func stopPlugin() { model.plugins.cancel() }

    @objc private func showReleases() {
        if let url = URL(string: ReleaseVersion.releases) {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSearch() { presentSearch(.all) }

    private func presentSearch(_ scope: SearchScope) {
        // Wait for the status menu to close before asking the panel to become key.
        DispatchQueue.main.async { [weak self] in
            guard let self, studio?.attachedSheet == nil, model.canOpenSearch else { return }
            let front = NSWorkspace.shared.frontmostApplication
            let studioID = (NSApp.keyWindow as? StudioWindow)?.layoutID
            var catalog = SearchItem.catalog(profile: model.config.profile(for: front?.bundleIdentifier),
                                             scenes: model.config.scenes, plugins: model.plugins.installed,
                                             favorites: model.tools.favorites.urls)
            catalog += LayoutLibrary.shared.commands.map { action in
                SearchItem("layoutGroup:" + action.target, action.name, detail: "组合布局", icon: action.displaySymbol,
                           destination: .action(action))
            }
            model.beginSearch()
            let panel = ToolPanel(point: NSEvent.mouseLocation, title: "超级搜索",
                                  size: CGSize(width: 620, height: 490), closed: { [weak self] in
                self?.toolPanel = nil
                self?.model.pauseForLocalInput(false)
            }) { panel, arrows in
                QuickSearchView(index: SearchIndex(catalog), history: self.model.tools.clipboard, arrows: arrows,
                                choose: { [weak self, weak panel] item in
                    guard let self, let panel, toolPanel === panel else { return }
                    panel.dismissPanel()
                    if case .action(let action) = item.destination, action.kind == .window,
                       front?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                        // Let AppKit return focus after the nonactivating search panel closes.
                        DispatchQueue.main.async { [weak self] in
                            guard let self else { return }
                            guard let studioID, (NSApp.keyWindow as? StudioWindow)?.layoutID == studioID else {
                                model.searchNotice(LayoutIssue.focusChanged.message)
                                return
                            }
                            performSearch(item, front: front)
                        }
                    } else {
                        performSearch(item, front: front)
                    }
                }, dismiss: { [weak panel] in panel?.dismissPanel() }, scope: scope)
            }
            toolPanel = panel
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
        }
    }

    private func performSearch(_ item: SearchItem, front: NSRunningApplication?) {
        switch item.destination {
        case .page(let page):
            if model.parent != nil { model.exitGroup() }
            model.page = page
            showStudio()
        case .action(let action):
            model.performSearchAction(action, front: front)
        case .clip(let id):
            let history = model.tools.clipboard
            guard let clip = history.buffer.items.first(where: { $0.id == id }), history.copy(clip) else {
                model.searchNotice("剪贴板记录已失效或无法复制。")
                return
            }
            model.searchNotice("已复制到剪贴板")
        case .url(let url):
            if item.scope == .files && !SearchFiles.allowed(url.resolvingSymlinksInPath()) {
                model.searchNotice("文件已移动或不在搜索目录内。")
                return
            }
            NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
                if error != nil {
                    DispatchQueue.main.async { self?.model.searchNotice("无法打开，请检查文件位置和访问权限。") }
                }
            }
        }
    }

    @objc private func openMenuTool(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let section = ToolSection(rawValue: id) else { return }
        DispatchQueue.main.async { [weak self] in self?.openPanel(section) }
    }

    @objc private func manageTools() {
        toolPanel?.dismissPanel()
        if model.parent != nil { model.exitGroup() }
        model.page = .tools
        showStudio()
    }

    private func openPanel(_ section: ToolSection) {
        guard studio?.attachedSheet == nil else { return }
        textPanel?.dismissPanel()
        toolPanel?.dismissPanel()
        model.pauseForLocalInput(true)
        let panel = ToolPanel(store: model.tools, section: section, point: NSEvent.mouseLocation,
                              manage: { [weak self] selected in
            self?.model.tools.section = selected
            self?.model.tools.showingText = false
            self?.manageTools()
        }, closed: { [weak self] in
            self?.toolPanel = nil
            self?.model.pauseForLocalInput(false)
        })
        toolPanel = panel
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    @objc private func pickHex() { DispatchQueue.main.async { self.model.sampleColor(rgb: false) } }
    @objc private func pickRGB() { DispatchQueue.main.async { self.model.sampleColor(rgb: true) } }

    @objc private func manualText() {
        DispatchQueue.main.async { [weak self] in self?.openText(.manual) }
    }

    private func openText(_ request: TextRequest) {
        guard studio?.attachedSheet == nil else { return }
        toolPanel?.dismissPanel()
        textPanel?.dismissPanel()
        model.pauseForLocalInput(true)
        let panel = TextPanel(store: model.tools, request: request, point: NSEvent.mouseLocation) { [weak self] in
            self?.textPanel = nil
            self?.model.pauseForLocalInput(false)
        }
        textPanel = panel
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    @objc private func showLicense() {
        if let local = Bundle.main.url(forResource: "LICENSE", withExtension: "txt"),
           NSWorkspace.shared.open(local) { return }
        if let url = URL(string: "https://github.com/powerless520/Vekori/blob/master/LICENSE") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        model.setListening(sender.representedObject as? Bool ?? (model.access != .running))
        if model.showsAccess { showStudio() }
    }

    @objc private func diagnoseTrigger() {
        if !model.diagnosing {
            let alert = NSAlert()
            alert.messageText = "试按触发键"
            alert.informativeText = "开始后，在 12 秒内切到目标应用，单独按住「\(model.config.trigger.title)」约 \(Int(model.config.delay * 1000)) 毫秒再松开。试按期间不执行轮盘动作，按键仍传给目标应用。"
            alert.addButton(withTitle: "开始试按")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.diagnoseTrigger()
    }

    @objc private func previewRing() {
        showStudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.model.preview() }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func makeStudio() {
        if let previous = recentStudio.take() {
            if model.canReuseStudio, !previous.isVisible, previous.contentView != nil,
               previous.frame == lastStudioFrame,
               NSScreen.screens.contains(where: { $0.visibleFrame.contains(previous.frame) }) {
                previous.wheelModel = model
                previous.delegate = self
                studio = previous
                return
            }
            previous.contentView = nil
        }
        let rect = NSRect(x: 0, y: 0, width: StudioView.width, height: StudioView.height)
        let window = StudioWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        window.minSize = NSSize(width: 420, height: 300)
        window.wheelModel = model
        window.title = "Vekori · 维刻"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .white
        window.delegate = self
        let view = NSHostingView(rootView: StudioView(model: model))
        view.sizingOptions = []
        view.frame = rect
        window.contentView = view
        window.setContentSize(rect.size)
        if let frame = lastStudioFrame, NSScreen.screens.contains(where: { $0.visibleFrame.contains(frame) }) {
            window.setFrame(frame, display: false)
        } else {
            window.center()
        }
        studio = window
    }

    @objc private func showStudio() {
        textPanel?.dismissPanel()
        toolPanel?.dismissPanel()
        let firstPresentation = studio == nil
        model.checkAccessOnReturn()
        if firstPresentation {
            model.offerFirstPractice(in: .standard)
            makeStudio()
        }
        NSApp.setActivationPolicy(.regular)
        if studio?.isMiniaturized == true { studio?.deminiaturize(nil) }
        studio?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? StudioWindow, closing === studio {
            let reusable = closing.endSession()
            if model.pendingImport != nil || model.sceneDraft != nil {
                model.pendingImport = nil
                model.sceneDraft = nil
                model.pauseForLocalInput(false)
            }
            if model.showsAccess { model.showsAccess = false }
            if model.tools.showingText { model.tools.showingText = false }
            lastStudioFrame = closing.frame
            closing.delegate = nil
            if reusable {
                recentStudio.store(closing, onlyIfRepeated: true)
            } else {
                recentStudio.discard()
                closing.contentView = nil
            }
            model.clearWheelHistory()
            model.submitSettings()
            studio = nil
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !testingUI { model?.returnedToStudio() }
    }

    #if DEBUG
    /// Render just this app's view hierarchy for local UI checks. No desktop capture.
    private func renderUI() {
        guard let studio else { exit(1) }
        studio.setFrameOrigin(NSPoint(x: -12000, y: 0))
        studio.orderBack(nil)
        func render(_ name: String, _ root: NSView? = nil) {
            guard let view = root ?? studio.contentView?.superview else { exit(2) }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(3) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: ".build/\(name).png")
            try! rep.representation(using: .png, properties: [:])!.write(to: url)
        }
        Task { @MainActor in
            func settle() async { try? await Task.sleep(nanoseconds: 250_000_000) }
            if ProcessInfo.processInfo.environment["ORBITRING_RENDER_SETTINGS"] == "1" {
                for category in SettingsCategory.allCases {
                    model.openSettings(category)
                    await settle()
                    render("Settings-\(category)")
                }
                exit(0)
            }
            await settle()
            render("Editor")
            let originalWheel = model.items
            model.items = [
                RingAction(kind: .terminal, name: "终端"),
                RingAction(kind: .application, name: "备忘录", target: "/System/Applications/Notes.app"),
                RingAction(kind: .browser, name: "Safari", browserID: InstalledBrowser.safariID),
                RingAction(kind: .website, name: "Vekori", target: "https://github.com/powerless520/Vekori"),
                RingAction(kind: .application, name: "计算器", target: "/System/Applications/Calculator.app")
            ]
            model.items[0].iconMode = .native
            model.selected = 1
            await settle()
            await settle()
            render("IconsNative")
            model.items[1].useMinimalIcon("pencil")
            await settle()
            render("IconsMinimal")
            model.items[1].iconMode = .native
            model.selected = 3
            let demoURL = URL(fileURLWithPath: "Resources/OrbitRing.icns")
            do {
                let icon = try SectorIconLibrary.standard.store(demoURL)
                model.items[3].useCustomIcon(icon)
                await settle()
                render("IconsCustom")
                SectorIconLibrary.standard.remove(icon)
            } catch { print("Icon demo failed: \(error)") }
            model.selected = 0
            model.items = originalWheel
            await settle()
            if let data = try? Data(contentsOf: URL(fileURLWithPath: "Shared/Plugins/Desk.plugin.json")),
               let sample = try? PluginManifest.decode(data) {
                try? model.installPlugin(sample)
                model.plugins.setEnabled(true, id: sample.id)
                if let otherData = try? Data(contentsOf: URL(fileURLWithPath: "Shared/Plugins/Developer.plugin.json")),
                   let other = try? PluginManifest.decode(otherData) {
                    try? model.installPlugin(other)
                }
                let center = NSHostingView(rootView: PluginCenter(model: model, library: model.plugins)
                    .foregroundStyle(Color.ink).font(.system(size: 13)).tint(Color.accent).environment(\.colorScheme, .light))
                center.safeAreaRegions = []
                center.frame = NSRect(origin: .zero, size: center.fittingSize)
                studio.contentView?.addSubview(center)
                await settle()
                render("Plugins", center)
                center.removeFromSuperview()
                let draft = WorkflowDraft(sample)
                let editor = NSHostingView(rootView: WorkflowEditor(initial: draft, library: model.plugins, close: {}, review: { _ in })
                    .foregroundStyle(Color.ink).font(.system(size: 13)).tint(Color.accent).environment(\.colorScheme, .light))
                editor.safeAreaRegions = []
                editor.frame = NSRect(origin: .zero, size: editor.fittingSize)
                studio.contentView?.addSubview(editor)
                await settle()
                render("Workflow", editor)
                editor.removeFromSuperview()
                let trial = NSHostingView(rootView: WorkflowTrial(draft: draft, library: model.plugins)
                    .font(.system(size: 13)).tint(Color.accent).environment(\.colorScheme, .light))
                trial.safeAreaRegions = []
                trial.frame = NSRect(origin: .zero, size: trial.fittingSize)
                studio.contentView?.addSubview(trial)
                await settle()
                render("Trial", trial)
                trial.removeFromSuperview()
            }
            model.selected = model.items.firstIndex { $0.kind == .browser }!
            await settle()
            render("Browser")
            let original = model.items[model.selected]
            model.items[model.selected] = RingAction(kind: .website, name: "GitHub",
                                        target: "https://github.com/powerless520/Vekori",
                                        browserID: InstalledBrowser.safariID)
            await settle()
            render("Website")
            model.items[model.selected] = original
            if model.revealAction(.folder) {
                await settle()
                render("Folder")
            }
            model.openSettings(.gestures)
            await settle()
            render("Settings")
            model.tools.collect([
                URL(string: "https://github.com/powerless520/Vekori")!,
                URL(fileURLWithPath: "/Applications/Safari.app"),
                URL(string: "https://developer.apple.com/documentation/swiftui")!,
                URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
            ])
            model.page = .tools
            await settle()
            render("Tools")
            model.tools.showingText = true
            await settle()
            render("TextTools")
            let textWheel = RingView(config: model.config, items: SelectionMenu.entries,
                                     size: 375, active: 4, mode: .live)
            let textDemo = NSHostingView(rootView: textWheel.frame(width: 470, height: 470)
                .background(Color(hex: 0xeceafa)).environment(\.colorScheme, .light))
            textDemo.frame = NSRect(x: 0, y: 0, width: 470, height: 470)
            studio.contentView?.addSubview(textDemo)
            await settle()
            render("TextWheel", textDemo)
            textDemo.removeFromSuperview()
            let translation = NSHostingView(rootView: TextWorkbench(store: model.tools,
                request: TextRequest(source: TextOperation.translate.sample, operation: .translate),
                close: {}).padding(21).frame(width: 625, height: 516).background(.white)
                .font(.system(size: 13)).foregroundStyle(Color.ink).environment(\.colorScheme, .light))
            translation.frame = NSRect(x: 0, y: 0, width: 625, height: 516)
            studio.contentView?.addSubview(translation)
            await settle()
            render("TextTranslation", translation)
            translation.removeFromSuperview()
            model.tools.showingText = false
            await settle()
            let popover = NSHostingView(rootView: ToolBrowser(store: model.tools, section: .constant(.favorites),
                                                             dismissPanel: {}, manage: {})
                .padding(19).background(.white).frame(width: 514, height: 436)
                .foregroundStyle(Color.ink).font(.system(size: 13)).environment(\.colorScheme, .light))
            popover.frame = NSRect(x: 0, y: 0, width: 514, height: 436)
            studio.contentView?.addSubview(popover)
            await settle()
            render("QuickTools", popover)
            popover.removeFromSuperview()
            model.addProfile(name: "日常效率", preset: .productivity)
            model.page = .wheel
            model.selected = 4
            await settle()
            render("Productivity")
            model.deleteProfile()
            model.addProfile(name: "窗口管理", preset: .windows)
            model.selected = 6
            await settle()
            render("WindowLayouts")
            let layoutWheel = RingView(config: model.config, items: model.items, size: 326,
                                       active: 4, mode: .live, branch: 4, leaf: 2)
            let layoutDemo = NSHostingView(rootView: layoutWheel.frame(width: 580, height: 580)
                .background(Color(hex: 0xeceafa)).environment(\.colorScheme, .light))
            layoutDemo.frame = NSRect(x: 0, y: 0, width: 580, height: 580)
            studio.contentView?.addSubview(layoutDemo)
            await settle()
            render("WindowMore", layoutDemo)
            var sample = model.items
            if let actions = sample[4].children, actions.indices.contains(2) {
                sample[4].children?[2] = RingAction(kind: .unassigned, name: "旧项目")
                layoutDemo.rootView = RingView(config: model.config, items: sample, size: 326,
                    active: 4, mode: .live, branch: 4, leaf: 2).frame(width: 580, height: 580)
                    .background(Color(hex: 0xeceafa)).environment(\.colorScheme, .light)
                await settle()
                render("PendingWheel", layoutDemo)
            }
            layoutDemo.removeFromSuperview()
            model.deleteProfile()
            model.selected = 1
            model.page = .appearance
            for theme in WheelTheme.allCases {
                model.config.look.theme = theme
                model.selected = theme == .neon ? 1 : 0
                if theme == .neon { model.config.tint = .blue }
                else { model.config.tint = .violet }
                model.replay()
                await settle()
                await settle()
                render("Theme-\(theme.rawValue)")
            }
            model.config.resetAppearance()
            var imported = Configuration()
            imported.look = RingLook(theme: .glass, motion: .fade, duration: 0.22, frost: 0.54)
            imported.tint = .pink
            imported.theme = .tactile
            let review = NSHostingView(rootView: ThemeReview(archive: ThemeArchive(imported), config: model.config,
                items: model.items, apply: {}).font(.system(size: 13)).tint(Color.accent).environment(\.colorScheme, .light))
            review.frame = NSRect(origin: .zero, size: review.fittingSize)
            studio.contentView?.addSubview(review)
            await settle()
            await settle()
            render("ThemePreview", review)
            review.removeFromSuperview()
            let sound = NSHostingView(rootView: SoundEditor(model: model)
                .font(.system(size: 13)).tint(Color.accent).environment(\.colorScheme, .light))
            sound.frame = NSRect(origin: .zero, size: sound.fittingSize)
            studio.contentView?.addSubview(sound)
            await settle()
            render("Sounds", sound)
            sound.removeFromSuperview()
            model.addProfile(name: "文本编辑", preset: .editing)
            model.page = .wheel
            await settle()
            render("Keyboard")
            let recorder = NSHostingView(rootView: ChordRecorder(original: model.items[0].chord, save: { _ in })
                .font(.system(size: 13)).foregroundStyle(Color.ink).environment(\.colorScheme, .light))
            recorder.frame = NSRect(origin: .zero, size: recorder.fittingSize)
            studio.contentView?.addSubview(recorder)
            await settle()
            render("Recorder", recorder)
            recorder.removeFromSuperview()
            model.deleteProfile()
            model.addProfile(name: "开发工具", preset: .developer)
            model.bind(AppRule(id: "com.apple.dt.Xcode", name: "Xcode", profileID: model.editingID))
            model.bind(AppRule(id: "com.apple.Terminal", name: "终端", profileID: model.editingID))
            model.page = .profiles
            await settle()
            render("Profiles")
            let priorLayout = model.editingProfile.actions
            var missing = RingAction(kind: .group, name: "工作工具")
            missing.children?[2] = RingAction(kind: .unassigned, name: "编辑器", symbol: "pencil")
            model.items[1] = missing
            model.locatePending()
            await settle()
            render("Pending")
            model.exitGroup()
            model.items = priorLayout
            model.page = .wheel
            model.selected = 1
            await settle()
            render("Group")
            let ring = RingView(config: model.config, items: model.items, size: 330,
                                active: 1, mode: .live, branch: 1, leaf: 0)
            let view = NSHostingView(rootView: ring.frame(width: 610, height: 610)
                .background(Color(hex: 0xeceafa)).environment(\.colorScheme, .light))
            view.frame = NSRect(x: 0, y: 0, width: 610, height: 610)
            studio.contentView?.addSubview(view)
            await settle()
            render("Outer", view)
            exit(0)
        }
    }
    #endif
}
