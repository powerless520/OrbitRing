import AppKit

enum BrowserWheel {
    enum Command: String, Codable, CaseIterable {
        case newTab, activate, newWindow

        var title: String {
            switch self {
            case .newTab: return "新建标签页"
            case .activate: return "切换到浏览器"
            case .newWindow: return "新建窗口"
            }
        }

        var symbol: String {
            switch self {
            case .newTab: return "plus.square.on.square"
            case .activate: return "macwindow"
            case .newWindow: return "macwindow.badge.plus"
            }
        }

        var shortcut: KeyChord? {
            switch self {
            case .newTab: return KeyChord(code: 17, flags: .command)
            case .activate: return nil
            case .newWindow: return KeyChord(code: 45, flags: .command)
            }
        }
    }

    static func children(of action: RingAction) -> [RingAction] {
        Command.allCases.map { command in
            var child = RingAction(kind: .browser, name: command.title, symbol: command.symbol,
                                   browserID: action.browserID)
            child.browserCommand = command
            return child
        }
    }
}

@MainActor
extension BrowserWheel.Command {
    // Only known browser IDs and fixed commands enter the script. Never include profile text.
    private func script(for id: String) -> String? {
        let createTab: String, createWindow: String
        switch id {
        case "com.citrolabs.ego.lite", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser":
            createWindow = "make new window"
            createTab = """
                tell front window
                    make new tab at end of tabs
                    set active tab index to (count of tabs)
                end tell
                """
        case "com.apple.Safari":
            createWindow = "make new document"
            createTab = "tell front window to set current tab to (make new tab at end of tabs)"
        default: return nil
        }
        let command: String
        switch self {
        case .activate: return nil
        case .newWindow: command = createWindow
        case .newTab:
            command = """
                if (count of windows) is 0 then
                    \(createWindow)
                else
                    \(createTab)
                end if
                """
        }
        return """
            tell application id "\(id)"
                with timeout of 8 seconds
                    \(command)
                    activate
                end timeout
            end tell
            """
    }

    private func runScript(_ source: String, browser: String, notice: (String) -> Void) {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            notice("无法准备浏览器命令，请手动\(title)")
            return
        }
        script.executeAndReturnError(&error)
        guard let error else { return }
        // A timeout can occur after creation. Never retry by sending a second command.
        if error[NSAppleScript.errorNumber] as? Int == -1743 {
            let alert = NSAlert()
            alert.messageText = "需要允许 OrbitRing 控制\(browser)"
            alert.informativeText = "在「隐私与安全性 → 自动化」中展开 OrbitRing，允许控制\(browser)，然后重新划选。只切换到浏览器无需授权。"
            alert.addButton(withTitle: "打开自动化设置")
            alert.addButton(withTitle: "取消")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn,
               let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(settings)
            }
        } else {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            notice("\(browser) 未确认\(title)（\(code)），请检查浏览器窗口")
        }
    }

    /// Scriptable browsers can create a tab without a focus-sensitive synthetic shortcut.
    func perform(_ action: RingAction, sender: KeySender, trigger: TriggerKey,
                 notice: @escaping (String) -> Void) async throws {
        guard case .launch(let url) = try await BrowserCatalog.resolve(action) else { return }
        try Task.checkCancellation()
        let workspace = NSWorkspace.shared
        let bundleID = Bundle(url: url)?.bundleIdentifier
        let running = workspace.runningApplications.first {
            !$0.isTerminated && ($0.bundleURL?.standardizedFileURL == url.standardizedFileURL ||
                (bundleID != nil && $0.bundleIdentifier == bundleID))
        }
        guard let chord = shortcut, let running, running.isFinishedLaunching else {
            // A cold launch already creates the initial browser window.
            try await workspace.openApplication(at: url, configuration: .init())
            return
        }

        if let id = running.bundleIdentifier, let source = script(for: id) {
            runScript(source, browser: running.localizedName ?? "浏览器", notice: notice)
            return
        }

        let pid = running.processIdentifier
        let opened = try await workspace.openApplication(at: url, configuration: .init())
        guard opened.processIdentifier == pid else { return }
        // Launch Services may finish just before the browser comes to the foreground.
        for _ in 0..<20 {
            try Task.checkCancellation()
            if workspace.frontmostApplication?.processIdentifier == pid { break }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        try Task.checkCancellation()
        guard !running.isTerminated, workspace.frontmostApplication?.processIdentifier == pid else {
            notice("浏览器尚未就绪，未发送快捷键")
            return
        }
        let target = KeySender.capture(running)
        sender.send(chord, to: target, trigger: trigger) { issue in
            if issue == .permission {
                notice("请允许 OrbitRing 使用辅助功能，或手动按 \(chord.title)")
            } else {
                notice("未能确认浏览器窗口，请手动按 \(chord.title)")
            }
        }
    }
}
