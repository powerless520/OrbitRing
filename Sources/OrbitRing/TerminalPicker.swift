import SwiftUI
import UniformTypeIdentifiers

struct TerminalApp: Identifiable {
    static let systemID = "com.apple.Terminal"
    static let defaultKey = "defaultTerminalID"
    static let openHomeKey = "terminalOpenHome"
    static let followFinderKey = "terminalFollowFinder"
    static let knownIDs = [systemID, "com.mitchellh.ghostty", "com.googlecode.iterm2",
                           "dev.warp.Warp-Stable", "com.github.wez.wezterm", "org.alacritty", "net.kovidgoyal.kitty"]

    let id: String
    let url: URL
    var name: String { id == Self.systemID ? "系统终端" : url.deletingPathExtension().lastPathComponent }

    static func lookup(_ id: String) -> Self? {
        guard InstalledBrowser.validID(id) else { return nil }
        let url = id == systemID ? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app") :
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        guard let url, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), bundle.bundleIdentifier == id,
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        return Self(id: id, url: url)
    }

    // Finder's insertion location follows the active tab or desktop, not the selected item.
    // The script is constant. Folder names only travel back as data.
    @MainActor static func finderDirectory() throws -> URL {
        let script = NSAppleScript(source: """
            with timeout of 3 seconds
                tell application id "com.apple.finder"
                    return POSIX path of (insertion location as alias)
                end tell
            end timeout
            """)
        var error: NSDictionary?
        guard let path = script?.executeAndReturnError(&error).stringValue, path.hasPrefix("/") else {
            let denied = (error?[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743
            let message = denied
                ? "请在「系统设置 → 隐私与安全性 → 自动化」中允许 OrbitRing 访问访达，或在偏好设置中关闭跟随访达。"
                : "无法读取当前访达目录。请打开普通文件夹后重试，或在分区中指定工作目录。"
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func resolve(_ action: RingAction, defaults: UserDefaults = .standard) throws -> Self {
        let id = action.terminalID ?? defaults.string(forKey: defaultKey) ?? systemID
        guard let app = lookup(id) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                "找不到终端「\(id)」，请在偏好设置或分区中重新选择。"])
        }
        return app
    }
}

struct TerminalPicker: View {
    var overrideID: Binding<String?>? = nil
    @AppStorage(TerminalApp.defaultKey) private var defaultID = TerminalApp.systemID
    @State private var apps: [TerminalApp] = []
    @State private var invalidSelection = false

    private var selected: String? {
        if let overrideID { return overrideID.wrappedValue }
        return defaultID
    }

    private var title: String {
        let id = selected ?? defaultID
        let name = apps.first { $0.id == id }?.name ?? "未找到 · \(id)"
        return selected == nil ? "跟随默认 · \(name)" : name
    }

    var body: some View {
        Menu {
            if let overrideID {
                Button { overrideID.wrappedValue = nil } label: {
                    row("跟随默认", checked: selected == nil)
                }
                Divider()
            }
            ForEach(apps) { app in
                Button { select(app.id) } label: { row(app.name, checked: selected == app.id) }
            }
            Divider()
            Button("选择其他终端…") { choose() }
        } label: {
            Text(title).lineLimit(1).truncationMode(.middle)
        }
        .help(title)
        .onAppear { refresh() }
        .onChange(of: defaultID) { refresh() }
        .onChange(of: selected) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .alert("无法选择此应用", isPresented: $invalidSelection) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请确认应用已安装、可执行，且系统能通过应用标识定位到所选副本。")
        }
    }

    @ViewBuilder private func row(_ name: String, checked: Bool) -> some View {
        if checked { Label(name, systemImage: "checkmark") } else { Text(name) }
    }

    private func select(_ id: String) {
        if let overrideID { overrideID.wrappedValue = id } else { defaultID = id }
    }

    private func refresh() {
        var ids = TerminalApp.knownIDs
        for id in [defaultID, selected].compactMap({ $0 }) where !ids.contains(id) { ids.append(id) }
        apps = ids.compactMap(TerminalApp.lookup)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.message = "选择终端应用。指定工作目录时，应用需要支持打开文件夹。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, let app = TerminalApp.lookup(id),
              app.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else {
            invalidSelection = true
            return
        }
        select(id)
    }
}
