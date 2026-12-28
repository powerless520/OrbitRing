import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum DropCommand: String, CaseIterable {
    case path = "复制路径", copy = "复制到…", move = "移动到…", open = "打开方式"
    case favorite = "加入收藏", editor = "编辑器", name = "复制名称"

    var symbol: String {
        switch self {
        case .path: return "doc.on.doc"
        case .copy: return "plus.rectangle.on.folder"
        case .move: return "folder.badge.arrow.forward"
        case .open: return "macwindow"
        case .favorite: return "star"
        case .editor: return "square.and.pencil"
        case .name: return "textformat"
        }
    }

    // Validate the entire batch before touching anything. No overwrite, no moving a folder into itself.
    static func destinations(_ files: [URL], folder: URL) throws -> [URL] {
        let parent = folder.standardizedFileURL.resolvingSymlinksInPath()
        let manager = FileManager.default
        var directory: ObjCBool = false
        guard manager.fileExists(atPath: parent.path, isDirectory: &directory), directory.boolValue else {
            throw CocoaError(.fileNoSuchFile)
        }
        let sources = try files.map { file -> URL in
            guard file.isFileURL, manager.fileExists(atPath: file.path) else {
                throw WorkflowFailure("找不到「\(file.lastPathComponent)」，请重新选择文件。")
            }
            return file.standardizedFileURL.resolvingSymlinksInPath()
        }
        let paths = Set(sources.map(\.path))
        var names = Set<String>()
        return try zip(files, sources).map { file, resolved in
            let source = file.standardizedFileURL
            let dest = parent.appendingPathComponent(source.lastPathComponent)
            guard source.path != "/", names.insert(source.lastPathComponent.lowercased()).inserted,
                  !FileManager.default.fileExists(atPath: dest.path) else { throw CocoaError(.fileWriteFileExists) }
            var ancestor = resolved.deletingLastPathComponent()
            while ancestor.path != "/" {
                guard !paths.contains(ancestor.path) else {
                    throw WorkflowFailure("同时选择了文件夹和其中的项目，请只选择外层文件夹。")
                }
                ancestor.deleteLastPathComponent()
            }
            let real = resolved.path
            guard parent.path != real, !parent.path.hasPrefix(real + "/") else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            return dest
        }
    }

    @MainActor func perform(_ files: [URL], tools: Toolbox, notice: @escaping (String) -> Void) async {
        do {
            switch self {
            case .path, .name:
                let value = files.map { self == .path ? $0.path : $0.lastPathComponent }.joined(separator: "\n")
                notice(NSPasteboard.general.writeText(value) ? "已复制 \(files.count) 项" : "复制失败")
            case .favorite:
                let before = tools.favorites.urls.count
                if tools.collect(files) { notice("已收藏 \(tools.favorites.urls.count - before) 项") }
                else { notice(tools.error ?? "无法添加收藏") }
            case .editor, .open:
                let app: URL
                if self == .editor {
                    let id = UserDefaults.standard.string(forKey: "orbit.fileEditor") ?? "com.microsoft.VSCode"
                    guard let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
                        notice("找不到编辑器，可使用「打开方式」指定应用"); return
                    }
                    app = found
                } else {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.application]
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    NSApp.activate(ignoringOtherApps: true)
                    guard panel.runModal() == .OK, let chosen = panel.url else { return }
                    app = chosen
                }
                try await NSWorkspace.shared.open(files, withApplicationAt: app, configuration: .init())
            case .copy, .move:
                NSApp.activate(ignoringOtherApps: true)
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.prompt = self == .copy ? "复制到这里" : "移动到这里"
                panel.message = "共 \(files.count) 项 · 同名文件不会被覆盖"
                guard panel.runModal() == .OK, let directory = panel.url else { return }
                if self == .move {
                    let confirm = NSAlert()
                    confirm.messageText = "将 \(files.count) 项移动到「\(directory.lastPathComponent)」？"
                    confirm.informativeText = directory.path
                    confirm.addButton(withTitle: "取消")
                    confirm.addButton(withTitle: "移动")
                    guard confirm.runModal() == .alertSecondButtonReturn else { return }
                }
                let moving = self == .move
                let message = await Task.detached(priority: .userInitiated) {
                    var done = 0
                    do {
                        let targets = try Self.destinations(files, folder: directory)
                        for (file, dest) in zip(files, targets) {
                            if moving { try FileManager.default.moveItem(at: file, to: dest) }
                            else { try FileManager.default.copyItem(at: file, to: dest) }
                            done += 1
                        }
                        return "已完成 \(done) 项 · \(directory.lastPathComponent)"
                    } catch {
                        let remaining = files.dropFirst(done).prefix(3).map(\.lastPathComponent).joined(separator: "、")
                        return "已完成 \(done)/\(files.count) 项，未处理「\(remaining)」。\(error.localizedDescription)"
                    }
                }.value
                notice(message)
            }
        } catch { notice("操作失败，" + error.localizedDescription) }
    }
}

@MainActor
final class FileDropWheel: NSObject, ObservableObject {
    @Published var active: Int?
    private var panel: NSPanel?
    private var watchdog: Timer?
    private var sourcePID: pid_t = 0
    private var releasedAt: TimeInterval?
    private var execute: ((DropCommand, [URL]) async -> Void)?
    var presented: Bool { panel != nil }
    private var size: CGFloat = 330
    private var origin = CGPoint.zero
    let items = DropCommand.allCases.map { RingAction(kind: .folder, name: $0.rawValue, symbol: $0.symbol) }

    func present(config: Configuration, app: NSRunningApplication, execute: @escaping (DropCommand, [URL]) async -> Void) {
        let mouse = NSEvent.mouseLocation
        guard panel == nil, NSEvent.pressedMouseButtons == 1, NSEvent.modifierFlags.contains(.option),
              NSPasteboard(name: .drag).types?.contains(.fileURL) == true,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else { return }
        sourcePID = app.processIdentifier
        origin = mouse
        releasedAt = nil
        self.execute = execute
        size = min(config.size, min(screen.visibleFrame.width, screen.visibleFrame.height) - 48)
        let center = RingGeometry.center(near: mouse, frame: screen.visibleFrame, diameter: size)
        let rect = CGRect(x: center.x - size/2 - 12, y: center.y - size/2 - 12, width: size + 24, height: size + 24)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let view = FileDropView(frame: CGRect(origin: .zero, size: rect.size))
        view.controller = self
        view.registerForDraggedTypes([.fileURL])
        let host = NSHostingView(rootView: DropDial(controller: self, config: config, size: size))
        host.sizingOptions = []
        host.frame = view.bounds
        view.addSubview(host)
        panel.contentView = view
        self.panel = panel
        panel.orderFrontRegardless()
        let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.valid else { self.dismiss(); return }
                // Let AppKit deliver performDragOperation before cleaning up a cancelled drag.
                if NSEvent.pressedMouseButtons != 1 {
                    let now = ProcessInfo.processInfo.systemUptime
                    if let released = self.releasedAt {
                        if now - released > 0.2 { self.dismiss() }
                    } else { self.releasedAt = now }
                }
            }
        }
        watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    static func acceptsDrag(modifiers: NSEvent.ModifierFlags, sourcePID: pid_t, frontPID: pid_t?) -> Bool {
        modifiers.intersection([.option, .control, .command, .shift, .function]) == .option && frontPID == sourcePID
    }

    private var valid: Bool {
        Self.acceptsDrag(modifiers: NSEvent.modifierFlags, sourcePID: sourcePID,
                         frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    func update(_ drag: NSDraggingInfo) -> NSDragOperation {
        guard let panel, valid, drag.draggingPasteboard.types?.contains(.fileURL) == true,
              drag.draggingSourceOperationMask.contains(.copy) else { active = nil; return [] }
        let p = panel.convertPoint(toScreen: drag.draggingLocation)
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let r = hypot(p.x - center.x, p.y - center.y)
        let hit = r <= size / 2 ? RingGeometry.target(at: p, origin: origin, center: center, size: size, count: items.count) : nil
        if hit != active { active = hit }
        // Always accept a copy. Only the explicit, separately confirmed command can move files.
        return hit == nil ? [] : .copy
    }

    func accept(_ drag: NSDraggingInfo) -> Bool {
        defer { dismiss() }
        guard update(drag) == .copy, let index = active, let execute,
              let files = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                  options: [.urlReadingFileURLsOnly: true]) as? [URL],
              (1...64).contains(files.count), files.allSatisfy({ $0.isFileURL && $0.path != "/" }) else { return false }
        let command = DropCommand.allCases[index]
        Task { @MainActor in await execute(command, files) }
        return true
    }

    func dismiss() {
        guard presented else { return }
        watchdog?.invalidate()
        watchdog = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        execute = nil
        active = nil
    }
}

private final class FileDropView: NSView {
    weak var controller: FileDropWheel?
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { controller?.update(sender) ?? [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { controller?.update(sender) ?? [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { controller?.active = nil }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { controller?.accept(sender) ?? false }
}

private struct DropDial: View {
    @ObservedObject var controller: FileDropWheel
    let config: Configuration
    let size: CGFloat
    var body: some View {
        RingView(config: config, items: controller.items, size: size, active: controller.active, mode: .live)
            .frame(width: size + 24, height: size + 24)
            .allowsHitTesting(false)
    }
}
