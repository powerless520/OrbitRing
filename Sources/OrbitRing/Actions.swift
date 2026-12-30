import AppKit
import ImageIO
import QuartzCore

// Let the compositor present a frame without the wheel before starting selection.
// A stopped display must not strand the command.
@MainActor final class CaptureDisplayFence: NSObject {
    private var link: CADisplayLink?
    private var frames = 0
    private var completion: (() -> Void)?

    @objc private func tick(_ link: CADisplayLink) {
        frames += 1
        if frames >= 2 { finish() }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        let work = completion
        completion = nil
        work?()
    }

    static func afterDismissal(_ start: @escaping () -> Void) {
        let waiter = CaptureDisplayFence()
        waiter.completion = start
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        waiter.link = screen?.displayLink(target: waiter, selector: #selector(CaptureDisplayFence.tick(_:)))
        waiter.link?.add(to: .main, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { waiter.finish() }
    }
}

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case captureClipboard, screenshot, search, window, clipboardHistory, recentFiles, favorites, textTools
    case color, colorHex, colorRGB, colorHSL, recentColors, clipboard, pastePlain, pasteSmart
    case folder, terminal, application, browser, website, keyPress, shortcut, scene, scriptRef, layoutRef, plugin, trash, group, unassigned

    var id: String { rawValue }
    var isPaste: Bool { self == .pastePlain || self == .pasteSmart }
    var isColor: Bool { [.color, .colorHex, .colorRGB, .colorHSL, .recentColors].contains(self) }
    var usesBrowser: Bool { self == .browser || self == .website }
    var tool: ToolSection? {
        switch self {
        case .favorites: return .favorites
        case .recentFiles: return .recent
        case .clipboardHistory, .clipboard: return .clipboard
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .color: return "屏幕取色"
        case .colorHex: return "取色 HEX"
        case .colorRGB: return "取色 RGB"
        case .colorHSL: return "取色 HSL"
        case .recentColors: return "最近颜色"
        case .clipboard: return "剪贴板"
        case .pastePlain: return "纯文本粘贴"
        case .pasteSmart: return "智能粘贴"
        case .search: return SearchScope.all.wheelTitle
        case .screenshot: return "截图存桌面"
        case .captureClipboard: return "截图到剪贴板"
        case .window: return "窗口管理"
        case .favorites: return ToolSection.favorites.title
        case .recentFiles: return ToolSection.recent.title
        case .clipboardHistory: return ToolSection.clipboard.title
        case .textTools: return "划词工具"
        case .folder: return "打开文件夹"
        case .terminal: return "打开终端"
        case .application: return "打开应用"
        case .browser: return "打开浏览器"
        case .website: return "打开网址"
        case .keyPress: return "按下快捷键"
        case .shortcut: return "运行快捷指令"
        case .plugin: return "插件动作"
        case .layoutRef: return "组合布局"
        case .scriptRef: return "运行脚本"
        case .scene: return "启动场景"
        case .trash: return "打开废纸篓"
        case .group: return "二级轮盘"
        case .unassigned: return "待配置"
        }
    }

    var symbol: String {
        switch self {
        case .color, .colorHex: return "eyedropper"
        case .colorRGB: return "paintpalette"
        case .colorHSL: return "slider.horizontal.3"
        case .recentColors: return "swatchpalette"
        case .clipboard: return "list.clipboard"
        case .pastePlain: return "text.alignleft"
        case .pasteSmart: return "doc.on.clipboard"
        case .search: return SearchScope.all.symbol
        case .screenshot: return "square.and.arrow.down"
        case .captureClipboard: return "camera.viewfinder"
        case .window: return "macwindow"
        case .favorites: return ToolSection.favorites.icon
        case .recentFiles: return ToolSection.recent.icon
        case .clipboardHistory: return ToolSection.clipboard.icon
        case .textTools: return "text.cursor"
        case .folder: return "folder"
        case .terminal: return "terminal"
        case .application: return "app"
        case .browser: return "safari"
        case .website: return "globe"
        case .keyPress: return "keyboard"
        case .shortcut: return "square.stack.3d.up"
        case .plugin: return "puzzlepiece.extension"
        case .layoutRef: return "rectangle.3.group"
        case .scriptRef: return "terminal.fill"
        case .scene: return "play.rectangle"
        case .trash: return "trash"
        case .group: return "circle.grid.2x2"
        case .unassigned: return "exclamationmark.circle"
        }
    }

    var needsTarget: Bool {
        switch self {
        case .screenshot, .captureClipboard, .trash, .group, .browser, .keyPress,
             .color, .colorHex, .colorRGB, .colorHSL, .recentColors, .clipboard, .pastePlain, .pasteSmart,
             .favorites, .recentFiles, .clipboardHistory, .textTools, .search, .window, .unassigned: return false
        case .folder, .terminal, .application, .website, .shortcut, .plugin, .scene, .scriptRef, .layoutRef: return true
        }
    }

    var placeholder: String {
        switch self {
        case .screenshot, .captureClipboard, .trash, .group, .browser, .keyPress,
             .color, .colorHex, .colorRGB, .colorHSL, .recentColors, .clipboard, .pastePlain, .pasteSmart,
             .favorites, .recentFiles, .clipboardHistory, .textTools, .search, .window, .unassigned: return ""
        case .folder: return "~/Downloads"
        case .terminal: return "留空时可跟随访达当前目录"
        case .application: return "/Applications/Example.app"
        case .website: return "https://example.com"
        case .shortcut: return "快捷指令的完整名称"
        case .plugin: return "选择插件动作"
        case .layoutRef: return "选择本机布局"
        case .scriptRef: return "选择本机脚本"
        case .scene: return "选择场景"
        }
    }
}

struct RingAction: Codable, Identifiable, Equatable {
    static let originalBrowserSlot = UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB104")!
    var id: UUID
    var kind: ActionKind
    var name: String
    var symbol: String
    // Missing values in older profiles use the automatic choice. Keep the symbol as a fallback.
    var iconMode: SectorIconMode?
    var customIconID: UUID?
    var target: String
    // nil follows the system. Store a bundle ID rather than a machine-specific app path.
    var browserID: String?
    // nil inherits the local default, including for plugin and workflow actions.
    var terminalID: String?
    var chord: KeyChord?
    var placement: WindowPlacement?
    var children: [RingAction]?
    // Keep the release action attached to its child across reordering.
    var primaryID: UUID?
    var submenuDisabled: Bool?
    var togglesMaximize: Bool?
    var browserCommand: BrowserWheel.Command?
    var captureCommand: CaptureCommand?
    var searchScope: SearchScope?

    init(id: UUID = UUID(), kind: ActionKind, name: String = "", symbol: String = "", target: String = "",
         browserID: String? = nil, terminalID: String? = nil, chord: KeyChord? = nil, placement: WindowPlacement? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.symbol = symbol
        self.target = target
        self.browserID = browserID
        self.terminalID = terminalID
        self.chord = chord
        self.placement = kind == .window ? (placement ?? .left) : placement
        if kind == .group {
            children = Self.utilities
        }
    }

    static var utilities: [RingAction] {
        [RingAction(kind: .folder, name: "下载", symbol: "tray.and.arrow.down", target: "~/Downloads"),
         RingAction(kind: .folder, name: "桌面", symbol: "desktopcomputer", target: "~/Desktop"),
         RingAction(kind: .folder, name: "文稿", symbol: "doc", target: "~/Documents"),
         RingAction(kind: .folder, name: "主目录", symbol: "house", target: "~")]
    }

    func duplicate() -> RingAction {
        var copy = self
        copy.id = UUID()
        copy.children = children?.map { $0.duplicate() }
        if let index = children?.firstIndex(where: { $0.id == primaryID }) {
            copy.primaryID = copy.children?[index].id
        }
        return copy
    }

    func rebound(to replacement: RingAction) -> RingAction {
        var updated = replacement
        if kind == .unassigned {
            updated.id = id
            if !name.isEmpty, name != ActionKind.unassigned.title { updated.name = name }
        }
        if kind == .unassigned || iconMode != nil || customIconID != nil {
            if !symbol.isEmpty { updated.symbol = symbol }
            if let iconMode, iconMode != .native || updated.supportsNativeIcon { updated.iconMode = iconMode }
            updated.customIconID = customIconID
        }
        return updated
    }

    /// Upgrade the old built-in slot without rewriting unrelated "Open Application" actions.
    func upgradingLegacyBrowser() -> RingAction {
        var copy = self
        if kind == .application, target == "/Applications/Safari.app",
           id == Self.originalBrowserSlot || (name == "浏览器" && symbol == "safari") {
            copy.kind = .browser
            copy.browserID = InstalledBrowser.safariID
            copy.target = ""
        }
        copy.children = children?.map { $0.upgradingLegacyBrowser() }
        return copy
    }

    mutating func selectBrowser(_ browser: InstalledBrowser?, previous: InstalledBrowser?) {
        guard kind.usesBrowser else { return }
        if kind == .browser, name.isEmpty || name == "浏览器" || (browserID != nil && name == previous?.name) {
            name = browser?.name ?? ""
        }
        browserID = browser?.id
    }

    static func fromDrop(_ url: URL) -> RingAction? {
        guard url.isFileURL, let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              info.isDirectory == true else { return nil }
        if url.pathExtension.lowercased() == "app", Bundle(url: url)?.bundleIdentifier != nil {
            return RingAction(kind: .application, target: url.path)
        }
        guard info.isPackage != true else { return nil }
        return RingAction(kind: .folder, target: url.path)
    }

    // Keep the two serialized action kinds distinct so existing profiles retain their destination.
    static func clipboardShot(id: UUID = UUID()) -> RingAction {
        RingAction(id: id, kind: .captureClipboard, name: "选区截图", symbol: "camera.viewfinder")
    }

    // The shared Five template and older installations use these exact slots.
    static let defaults: [RingAction] = [
        RingAction(id: UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB103")!, kind: .terminal, name: "终端"),
        clipboardShot(id: UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB106")!),
        RingAction(id: originalBrowserSlot, kind: .browser),
        RingAction(id: UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB105")!, kind: .folder,
                   name: "访达", target: "~"),
        RingAction(id: UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB102")!, kind: .folder,
                   name: "下载", symbol: "tray.and.arrow.down", target: "~/Downloads")
    ]

    fileprivate var value: String { target.trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate var fileURL: URL {
        URL(fileURLWithPath: (value as NSString).expandingTildeInPath, isDirectory: true)
    }

    var websiteURL: URL? {
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              host.rangeOfCharacter(from: .whitespacesAndNewlines.union(.init(charactersIn: "/\\?#@"))) == nil,
              (1...65535).contains(url.port ?? 80)
        else { return nil }
        return url
    }

    var displayName: String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { return label }
        if kind == .search { return (searchScope ?? .all).wheelTitle }
        if kind == .browser { return "浏览器" }
        if kind == .window { return placement?.title ?? kind.title }
        if kind == .keyPress {
            guard let chord, chord.isValid else { return "待录制" }
            return chord.title
        }
        guard !value.isEmpty, validationMessage == nil else { return kind.title }
        switch kind {
        case .folder: return value == "~" ? "主目录" : fileURL.lastPathComponent
        case .application: return fileURL.deletingPathExtension().lastPathComponent
        case .website: return websiteURL?.host ?? kind.title
        case .shortcut: return value
        default: return kind.title
        }
    }

    var displaySymbol: String {
        guard !symbol.isEmpty, NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
        else {
            if kind == .search { return (searchScope ?? .all).symbol }
            return kind == .window ? (placement?.symbol ?? kind.symbol) : kind.symbol
        }
        return symbol
    }

    // Never hand a terminal a script, file or app bundle, even via a symlink.
    @MainActor func workingDirectory(defaults: UserDefaults = .standard, fromFinder: Bool = false,
                                     finderFolder: @MainActor () throws -> URL = { try TerminalApp.finderDirectory() }) async throws -> URL? {
        let directory: URL
        if kind != .terminal || !value.isEmpty {
            directory = fileURL
        } else if fromFinder, defaults.object(forKey: TerminalApp.followFinderKey) as? Bool ?? true {
            directory = try finderFolder()
        } else if defaults.bool(forKey: TerminalApp.openHomeKey) {
            directory = FileManager.default.homeDirectoryForCurrentUser
        } else {
            return nil
        }
        return try await Task.detached(priority: .userInitiated) {
            let url = directory.resolvingSymlinksInPath()
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values.isDirectory == true, values.isPackage != true else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "请选择普通文件夹。"])
            }
            return url
        }.value
    }

    // Keep validation cheap while editing. Only access the actual file on execution.
    var validationMessage: String? {
        if (kind.isColor || kind == .clipboard || kind.isPaste) && !target.isEmpty { return "该工具不接受外部参数。" }
        if searchScope != nil && kind != .search || kind == .search && !target.isEmpty { return "搜索范围与动作类型不匹配。" }
        if captureCommand != nil && kind != .captureClipboard { return "截图操作与动作类型不匹配。" }
        if kind == .unassigned && !target.isEmpty { return "待配置分区不能包含操作目标。" }
        if (kind == .window) != (placement != nil) || (kind == .window && !target.isEmpty) {
            return "请重新选择窗口布局。"
        }
        if kind == .keyPress, chord?.isValid != true { return "请先录制有效的快捷键。" }
        if kind != .keyPress && chord != nil { return "快捷键与动作类型不匹配。" }
        if let browserID, !kind.usesBrowser || !InstalledBrowser.validID(browserID) {
            return "浏览器设置无效，请重新选择。"
        }
        if let terminalID, kind != .terminal || !InstalledBrowser.validID(terminalID) {
            return "终端设置无效，请重新选择。"
        }
        guard kind.needsTarget else { return nil }
        if value.rangeOfCharacter(from: .controlCharacters) != nil { return "目标不能包含控制字符。" }
        switch kind {
        case .terminal where value.isEmpty: return nil
        case .folder, .terminal, .application:
            guard value == "~" || value.hasPrefix("~/") || value.hasPrefix("/") else {
                return "请选择目标，或输入以 / 或 ~/ 开头的路径。"
            }
            if kind == .application && fileURL.pathExtension.lowercased() != "app" {
                return "请选择 .app 应用。"
            }
        case .website:
            if websiteURL == nil { return "请输入完整的 http:// 或 https:// 网址。" }
        case .shortcut:
            if value.isEmpty || value.hasPrefix("-") { return "请输入有效的快捷指令名称。" }
        case .plugin:
            if PluginManifest.reference(target) == nil { return "请选择插件动作。" }
        case .layoutRef:
            if target != "undo" && UUID(uuidString: target) == nil && ProjectCommand.parse(target) == nil { return "请选择组合布局。" }
        case .scriptRef:
            if UUID(uuidString: target) == nil { return "请选择本机脚本。" }
        case .scene:
            if UUID(uuidString: target) == nil { return "请选择已保存的场景。" }
        default: break
        }
        return nil
    }
}

/// A request starts before the wheel dismissal delay and ends before any
/// clipboard or window side effects. A previous session can never reuse it.
@MainActor
final class PendingCapture {
    private var active: Process?
    private var temporary: URL?

    func begin() -> Process {
        cancel()
        let process = Process()
        active = process
        return process
    }

    func owns(_ process: Process) -> Bool { active === process }

    func temporaryPNG(for process: Process) throws -> URL {
        guard owns(process), temporary == nil else { throw CancellationError() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        temporary = directory
        return directory.appendingPathComponent("capture.png")
    }

    func cancel() {
        let process = active
        active = nil
        if let process, process.isRunning { process.terminate() }
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
    }

    func finish(_ process: Process, deliver: () -> Void) {
        guard owns(process) else { return }
        active = nil
        let directory = temporary
        temporary = nil
        defer { if let directory { try? FileManager.default.removeItem(at: directory) } }
        deliver()
    }
}

@MainActor
final class ActionRunner {
    private let captureRequest = PendingCapture()

    func cancelCapture() {
        captureRequest.cancel()
        FrozenCapture.interrupt()
    }

    func run(_ action: RingAction, fromFinder: Bool = false, onCapture: @escaping (CaptureFeedback) -> Void,
             onError: @escaping (String) -> Void) {
        // Key presses require the live wheel's verified, still-focused destination.
        guard action.kind != .group else { return }
        if let message = action.validationMessage {
            onError(message)
            return
        }
        guard action.kind != .keyPress && action.kind != .window && action.kind != .plugin && action.kind != .scene && action.kind != .scriptRef && action.kind != .layoutRef else { return }
        switch action.kind {
        case .unassigned:
            onError("此分区尚未配置。请打开轮盘编辑器选择本机动作。")
        case .screenshot, .captureClipboard:
            if action.captureCommand == .recent {
                cancelCapture()
                onCapture(.recent)
                return
            }
            let command: CaptureCommand? = action.kind == .captureClipboard ? (action.captureCommand ?? .copy) : nil
            guard !FrozenCapture.active else { return }
            let process = captureRequest.begin()
            let previousChange = NSPasteboard.general.changeCount
            // Own the request before waiting for the overlay to leave the display.
            CaptureDisplayFence.afterDismissal { [weak self, weak process] in
                guard let self, let process, captureRequest.owns(process) else { return }
                capture(process, command: command, previousChange: previousChange, notify: onCapture, onError: onError)
            }
        case .shortcut:
            launch("/usr/bin/shortcuts", arguments: ["run", action.value], onError: onError) { status in
                if status != 0 { onError("运行失败，请检查快捷指令「\(action.value)」的名称和权限。") }
            }
        default:
            Task {
                do {
                    try await open(action, fromFinder: fromFinder)
                } catch {
                    onError("无法打开「\(action.displayName)」。\(error.localizedDescription)")
                }
            }
        }
    }

    func open(_ action: RingAction, reuseApps: Bool = true, fromFinder: Bool = false) async throws {
        let workspace = NSWorkspace.shared
        let config = NSWorkspace.OpenConfiguration()
        switch action.kind {
        case .folder, .terminal:
            let directory = try await action.workingDirectory(fromFinder: fromFinder)
            try Task.checkCancellation()
            if action.kind == .terminal {
                let terminal = try TerminalApp.resolve(action)
                if let directory {
                    try await workspace.open([directory], withApplicationAt: terminal.url, configuration: config)
                } else {
                    try await workspace.openApplication(at: terminal.url, configuration: config)
                }
            } else if let directory {
                try await workspace.open(directory, configuration: config)
            }
        case .application:
            config.createsNewApplicationInstance = !reuseApps
            try await workspace.openApplication(at: action.fileURL, configuration: config)
        case .browser, .website:
            let destination = try await BrowserCatalog.resolve(action)
            try Task.checkCancellation()
            switch destination {
            case .launch(let app):
                try await workspace.openApplication(at: app, configuration: config)
            case .web(let url, using: let app):
                if let app {
                    try await workspace.open([url], withApplicationAt: app, configuration: config)
                } else {
                    try await workspace.open(url, configuration: config)
                }
            }
        case .trash:
            try await workspace.open(URL.trashDirectory, configuration: config)
        case .screenshot, .captureClipboard, .shortcut, .group, .keyPress, .plugin, .scene, .scriptRef, .layoutRef,
             .color, .colorHex, .colorRGB, .colorHSL, .recentColors, .clipboard, .pastePlain, .pasteSmart,
             .favorites, .recentFiles, .clipboardHistory, .textTools, .search, .window, .unassigned:
            break
        }
    }

    private func capture(_ process: Process, command: CaptureCommand?, previousChange: Int,
                         notify: @escaping (CaptureFeedback) -> Void, onError: @escaping (String) -> Void) {
        let allowed = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
        guard captureRequest.owns(process) else { return }
        guard allowed else {
            captureRequest.finish(process) {
                onError("请在「系统设置 → 隐私与安全性 → 屏幕与系统录音」允许 Vekori 录制屏幕，再重新打开应用。")
            }
            return
        }
        if !UserDefaults.standard.bool(forKey: CaptureOptions.system) {
            FrozenCapture.begin { [weak self, weak process] image, message in
                guard let self, let process, captureRequest.owns(process) else { return }
                guard let image else {
                    captureRequest.finish(process) { notify(.notice(message ?? "截图已取消")) }
                    return
                }
                Task {
                    let result = await Self.frozenResult(image, command: command, previousChange: previousChange,
                                                         board: .general, isCurrent: { self.captureRequest.owns(process) })
                    self.captureRequest.finish(process) { notify(result) }
                }
            }
            return
        }
        // Use the captured PNG for both outputs without reading other apps' clipboard data.
        let destination: URL
        if command != nil {
            do {
                destination = try captureRequest.temporaryPNG(for: process)
            } catch {
                captureRequest.finish(process) { notify(.notice("无法创建截图临时目录，请检查可用空间")) }
                return
            }
        } else {
            let timestamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)
                .timeSeparator(.omitted))
            destination = URL.desktopDirectory.appendingPathComponent("截图 \(timestamp).png")
        }
        launch("/usr/sbin/screencapture", process: process, arguments: ["-i", "-d", "-x", "-t", "png", destination.path], onError: { [weak self] message in
            self?.captureRequest.finish(process) { notify(.notice(message)) }
        }) { [weak self, weak process] status in
            guard let self, let process, captureRequest.owns(process) else { return }
            Task {
                let result = await Self.captureResult(status: status, destination: destination, command: command,
                                                      previousChange: previousChange, board: .general,
                                                      isCurrent: { self.captureRequest.owns(process) })
                self.captureRequest.finish(process) { notify(result) }
            }
        }
    }

    // Run file I/O and ImageIO decoding off the main actor. Preserve the original
    // PNG for clipboard writes, without a second encode.
    private nonisolated static func decodeCapture(_ url: URL) async -> (Data, CGImage)? {
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        return (data, image)
    }

    // Keep the system command and permission prompts outside the completion decision.
    @MainActor static func captureResult(status: Int32, destination: URL, command: CaptureCommand?,
                                         previousChange: Int, board: NSPasteboard,
                                         isCurrent: () -> Bool = { true }) async -> CaptureFeedback {
        guard status == 0 else { return .notice("截图已取消或未完成") }
        let decoded = await decodeCapture(destination)
        guard isCurrent() else { return .notice("截图已取消") }
        guard let (data, image) = decoded else {
            // Control may redirect screencapture to the clipboard instead of the output file.
            if board.changeCount != previousChange, board.availableType(from: [.png, .tiff]) != nil {
                return .notice("截图已复制到剪贴板，按 ⌘V 粘贴")
            }
            return .notice("未能读取截图，请检查保存位置或重新框选")
        }
        guard let command else { return .preview(image, "已保存到桌面", retryPNG: nil) }
        guard command == .copy else { return .process(image, command) }
        return copyResult(image, data: data, previousChange: previousChange, board: board)
    }

    private static func copyResult(_ image: CGImage, data: Data, previousChange: Int,
                                   board: NSPasteboard) -> CaptureFeedback {
        guard board.changeCount == previousChange else {
            return .preview(image, "已保留新剪贴板内容", retryPNG: data)
        }
        let copied = CaptureFeedback.copyPNG(data, board: board)
        return .preview(image, copied ? "已复制到剪贴板" : "未能自动复制", retryPNG: copied ? nil : data)
    }

    static func frozenResult(_ image: CGImage, command: CaptureCommand?, previousChange: Int,
                             board: NSPasteboard, isCurrent: () -> Bool = { true }) async -> CaptureFeedback {
        if let command, command != .copy { return .process(image, command) }
        let encoded = await Task.detached(priority: .userInitiated) { try? CaptureFeedback.encodePNG(image) }.value
        guard isCurrent() else { return .notice("截图已取消") }
        guard let data = encoded else { return .process(image, .edit) }
        if command == .copy {
            return copyResult(image, data: data, previousChange: previousChange, board: board)
        }
        do {
            try await Task.detached(priority: .userInitiated) {
                let timestamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)
                    .timeSeparator(.omitted))
                let url = URL.desktopDirectory.appendingPathComponent("截图 \(timestamp).png")
                try data.write(to: url, options: .withoutOverwriting)
            }.value
            return .preview(image, "已保存到桌面", retryPNG: nil)
        } catch {
            return .preview(image, "保存失败，点图另存为", retryPNG: data)
        }
    }

    private func launch(_ executable: String, process: Process = Process(), arguments: [String], onError: (String) -> Void,
                        completion: @escaping (Int32) -> Void) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async { completion(status) }
        }
        do {
            try process.run()
        } catch {
            onError("无法启动系统工具。\(error.localizedDescription)")
        }
    }
}
