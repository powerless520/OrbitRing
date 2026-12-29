import AppKit

/// Derived only from enabled, installed workspace commands. These actions never
/// enter a saved WheelProfile or the sharing codecs.
struct ProjectWheel: Equatable {
    let link: LayoutWorkspace
    let name: String
    let command: String
    let source: InstalledPlugin

    static func choices(_ plugins: [InstalledPlugin]) -> [Self] {
        var result = [Self]()
        for entry in plugins where entry.enabled && entry.project != nil {
            var draft = WorkflowDraft(saved: entry)
            for i in draft.file.commands.indices {
                draft.select(i)
                guard let link = LayoutWorkspace(draft) else { continue }
                result.append(Self(link: link, name: entry.manifest.name, command: draft.current.name, source: entry))
            }
        }
        return result
    }

    static func validDocument(_ text: String) -> Bool {
        text.utf16.count <= 2048 && !text.contains("\\") && !text.contains(where: { $0.isWhitespace || $0.isNewline }) &&
            text.rangeOfCharacter(from: .controlCharacters) == nil && RingAction(kind: .website, target: text).websiteURL != nil
    }

    func items(document: String, terminal: String) -> [RingAction] {
        [
            RingAction(kind: .terminal, name: "终端", target: link.directory, terminalID: terminal),
            Self.validDocument(document) ? RingAction(kind: .website, name: "文档", symbol: "book", target: document) :
                RingAction(kind: .unassigned, name: "待配置", symbol: "book"),
            RingAction(kind: .plugin, name: "进入工作区", symbol: "square.grid.2x2", target: link.reference),
            RingAction(kind: .folder, name: "目录", target: link.directory),
            RingAction(kind: .application, name: "编辑器", symbol: "chevron.left.forwardslash.chevron.right", target: link.editor)
        ]
    }

    func isCurrent(_ plugins: [InstalledPlugin]) -> Bool {
        plugins.contains(source)
    }
}

@MainActor
final class ProjectWheelSelection {
    private struct Document: Codable {
        let link: LayoutWorkspace
        let address: String
    }
    final class Focus {
        var window: AXUIElement?
    }

    struct Press {
        let project: ProjectWheel
        let generation: Int
        let terminal: String
        let items: [RingAction]
        let front: NSRunningApplication
        let focus: Focus
    }
    private let defaults: UserDefaults?
    private let storage = "orbit.projectWheel.documents.v1"
    private var documents: [Document] = []
    private var readable = true
    private(set) var selected: ProjectWheel?
    private(set) var generation = 0
    private(set) var press: Press?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: storage) {
            do { documents = try JSONDecoder().decode([Document].self, from: data) }
            catch { readable = false }
        }
    }

    func select(_ project: ProjectWheel?) {
        generation += 1
        selected = project
    }

    func document(_ project: ProjectWheel) -> String {
        documents.first { $0.link == project.link }?.address ?? ""
    }

    func save(_ input: String, for project: ProjectWheel) throws {
        guard readable else { throw LayoutFailure("无法读取本机项目文档配置，已保留原记录。") }
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.isEmpty || ProjectWheel.validDocument(address) else {
            throw LayoutFailure("请填写不含账号、密码或空格的 HTTP 或 HTTPS 网址，或留空清除。")
        }
        var next = documents.filter { $0.link.reference != project.link.reference }
        if !address.isEmpty { next.append(Document(link: project.link, address: address)) }
        defaults?.set(try JSONEncoder().encode(next), forKey: storage)
        documents = next
        generation += 1
    }

    private var terminal: String { defaults?.string(forKey: TerminalApp.defaultKey) ?? TerminalApp.systemID }

    func active(in config: Configuration, bundle: String?) -> ProjectWheel? {
        config.enabled && config.ruleMode(for: bundle) == .inherit ? selected : nil
    }

    func arm(_ app: NSRunningApplication?, config: Configuration) {
        press = nil
        guard let app, let project = active(in: config, bundle: app.bundleIdentifier) else { return }
        let id = terminal
        let focus = Focus()
        press = Press(project: project, generation: generation, terminal: id,
            items: project.items(document: document(project), terminal: id), front: app, focus: focus)
        // Keep synchronous cross-process accessibility calls out of the event tap.
        DispatchQueue.main.async { [weak focus] in
            guard let focus, AXIsProcessTrusted(), app == NSWorkspace.shared.frontmostApplication else { return }
            focus.window = KeySender.focusedWindow(app.processIdentifier)
        }
    }

    func valid(_ shot: Press, config: Configuration, plugins: [InstalledPlugin],
               front: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) -> Bool {
        guard selected == shot.project, generation == shot.generation, terminal == shot.terminal,
              config.enabled, config.ruleMode(for: shot.front.bundleIdentifier) == .inherit,
              !shot.front.isTerminated, shot.front == front,
              shot.project.isCurrent(plugins) else { return false }
        guard let original = shot.focus.window else { return true }
        guard let current = KeySender.focusedWindow(shot.front.processIdentifier) else { return false }
        return CFEqual(original, current)
    }
}
