import AppKit
import SwiftUI
import Carbon

struct FinderSettings: View {
    @AppStorage("orbit.finder.actions") private var enabled = true
    @AppStorage("orbit.fileEditor") private var editor = "com.microsoft.VSCode"
    @State private var feedback = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            SettingsToggle("访达选中项菜单", isOn: $enabled)
            HStack {
                Text("文件编辑器")
                Spacer()
                Button(NSWorkspace.shared.urlForApplication(withBundleIdentifier: editor)?
                    .deletingPathExtension().lastPathComponent ?? "选择应用…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.application]
                    if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
                        editor = id
                    }
                }
            }
            Text("在访达选中文件后，停留在「文件」上可复制路径或打开选中项。原终端方向仍跟随当前目录。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            Button("检查访达授权…") {
                feedback = FinderActions.permitted(ask: true) ? "访达已授权" : "请在隐私与安全性 → 自动化中允许访问访达"
            }.buttonStyle(.link).disabled(!enabled)
            if !feedback.isEmpty { Text(feedback).font(.caption) }
        }
    }
}

@MainActor
struct FinderActions {
    enum Command: String, CaseIterable {
        case path = "复制路径", name = "复制名称", editor = "编辑器打开", favorite = "加入收藏"
        case archive = "压缩 ZIP", create = "新建文本", terminal = "选中项终端"

        var icon: String {
            switch self {
            case .path: return "doc.on.doc"
            case .name: return "textformat"
            case .editor: return "square.and.pencil"
            case .favorite: return "star"
            case .archive: return "archivebox"
            case .create: return "doc.badge.plus"
            case .terminal: return "terminal"
            }
        }
    }

    let urls: [URL]
    private var bindings: [UUID: Command] = [:]

    static func permitted(ask: Bool) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask) == noErr
    }

    // No file names enter the AppleScript. Take one snapshot for the entire gesture.
    private static let selection = NSAppleScript(source: """
        with timeout of 1 second
            tell application id "com.apple.finder"
                set chosen to selection
                if (count of chosen) > 64 then return {}
                set paths to {}
                repeat with f in chosen
                    set end of paths to URL of f
                end repeat
                return paths
            end tell
        end timeout
        """)

    static func selected(front: NSRunningApplication?, preview: Bool) -> [URL] {
        guard !preview, front?.bundleIdentifier == "com.apple.finder",
              UserDefaults.standard.object(forKey: "orbit.finder.actions") as? Bool != false,
              permitted(ask: false), let list = selection?.executeAndReturnError(nil),
              (1...64).contains(list.numberOfItems) else { return [] }
        let urls = (1...list.numberOfItems).compactMap { index -> URL? in
            guard let raw = list.atIndex(index)?.stringValue, let url = URL(string: raw), url.isFileURL else { return nil }
            return url.standardizedFileURL
        }
        return urls.count == list.numberOfItems ? urls : []
    }

    init(menu: inout [RingAction], front: NSRunningApplication?, preview: Bool) {
        guard let i = menu.firstIndex(where: Self.isFileMenu) else { urls = []; return }
        urls = Self.selected(front: front, preview: preview)
        guard let primary = menu[i].primaryAction, !urls.isEmpty else { return }
        var children = [RingAction]()
        for command in Command.allCases {
            if urls.count > 1 && [.create, .terminal].contains(command) { continue }
            let entry = RingAction(kind: .folder, name: command.rawValue, symbol: command.icon)
            bindings[entry.id] = command
            children.append(entry)
        }
        children.append(primary)
        menu[i].children = children
        menu[i].name = urls.count == 1 ? "选中项" : "已选 " + String(urls.count)
    }

    private static func isFileMenu(_ item: RingAction) -> Bool {
        guard item.kind == .group, item.hasSubmenu, item.name == "文件", item.primaryAction?.target == "~",
              let children = item.children else { return false }
        let preset = RingAction.dailyDefaults.first { $0.primaryAction?.target == "~" }?.children ?? []
        return children.count == preset.count && zip(children, preset).allSatisfy { child, template in
            var comparable = child
            comparable.id = template.id
            return comparable == template
        }
    }

    func command(_ action: RingAction) -> Command? { bindings[action.id] }

    static func folder(for url: URL) -> URL {
        let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return info?.isDirectory == true && info?.isPackage != true ? url : url.deletingLastPathComponent()
    }

    func perform(_ command: Command, tools: Toolbox, runner: ActionRunner, notice: @escaping (String) -> Void) {
        guard let first = urls.first else { return }
        Task { @MainActor in
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else {
                notice("前台应用已改变，操作已取消"); return
            }
            do {
                switch command {
                case .path, .name:
                    let text = urls.map { command == .path ? $0.path : $0.lastPathComponent }.joined(separator: "\n")
                    notice(NSPasteboard.general.writeText(text) ? "已复制 " + String(urls.count) + " 项" : "复制失败")
                case .terminal:
                    try await runner.open(RingAction(kind: .terminal, target: Self.folder(for: first).path))
                case .editor:
                    let id = UserDefaults.standard.string(forKey: "orbit.fileEditor") ?? "com.microsoft.VSCode"
                    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                        notice("请在偏好设置中选择文件编辑器"); return
                    }
                    try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init())
                case .favorite:
                    let before = tools.favorites.urls.count
                    if tools.collect(urls) { notice("已收藏 " + String(tools.favorites.urls.count - before) + " 项") }
                    else { notice(tools.error ?? "无法添加收藏") }
                case .create:
                    let panel = NSSavePanel()
                    panel.directoryURL = Self.folder(for: first)
                    panel.nameFieldStringValue = "未命名.txt"
                    panel.allowedContentTypes = [.plainText]
                    NSApp.activate(ignoringOtherApps: true)
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    try Data().write(to: url, options: .withoutOverwriting)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .archive:
                    notice("正在压缩…")
                    let file = try await Task.detached(priority: .userInitiated) { try Self.archive(urls) }.value
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            } catch { notice(command.rawValue + "失败，" + error.localizedDescription) }
        }
    }

    nonisolated static func archive(_ urls: [URL]) throws -> URL {
        guard let first = urls.first, first.path != "/" else { throw CocoaError(.fileReadInvalidFileName) }
        let parent = first.deletingLastPathComponent()
        guard urls.allSatisfy({ $0.deletingLastPathComponent() == parent && !$0.lastPathComponent.isEmpty }) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "请选择同一文件夹中的项目。"])
        }
        let fm = FileManager.default
        let temp = parent.appendingPathComponent(".OrbitRing-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let output = temp.appendingPathComponent("items.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = parent
        process.arguments = ["-q", "-r", "-y", output.path, "--"] + urls.map { "./" + $0.lastPathComponent }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        let name = urls.count == 1 ? first.lastPathComponent : "归档"
        for index in 1...999 {
            let destination = parent.appendingPathComponent(name + (index == 1 ? "" : " " + String(index)) + ".zip")
            if fm.fileExists(atPath: destination.path) { continue }
            try fm.moveItem(at: output, to: destination)
            return destination
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
