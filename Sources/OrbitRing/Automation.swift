import AppKit

struct ScriptParameter: Codable, Equatable {
    var key = ""
    var label = ""
    var type = "text"
    var options: String?
    static let types = ["text", "number", "choice", "multi", "file", "folder", "date", "switch", "current", "selection"]
    static let titles = ["文本", "数字", "单选", "多选", "文件", "目录", "日期", "开关", "当前文件夹", "选中文件"]
    var choices: [String] { (options ?? "").split(separator: "|").map(String.init) }
    var valid: Bool {
        key.range(of: "^[A-Z][A-Z0-9_]{0,30}$", options: .regularExpression) != nil &&
        !PluginManifest.unsafe(key) && key != "INPUT" && !label.isEmpty && label.count <= 64 &&
        !PluginManifest.unsafe(label) && Self.types.contains(type) && (options ?? "").count <= 512 &&
        !PluginManifest.unsafe(options ?? "") && (!["choice","multi"].contains(type) || (2...24).contains(choices.count))
    }
}

struct ScriptSetup: Codable, Equatable {
    var python = false
    var interpreter = ""
    var timeout = 30
    var fields = [ScriptParameter]()
    var executable: String {
        if !python { return "/bin/zsh" }
        if !interpreter.isEmpty { return interpreter }
        return ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) ?? ""
    }
    func validate() throws {
        guard fields.count <= 12, Set(fields.map(\.key)).count == fields.count, fields.allSatisfy(\.valid)
        else { throw WorkflowFailure("参数名称必填，代号使用大写英文且不可重复。单选和多选用 | 分隔。") }
        guard (1...600).contains(timeout), !python || interpreter.isEmpty ||
            (interpreter.hasPrefix("/") && URL(fileURLWithPath: interpreter).lastPathComponent.hasPrefix("python") &&
             !PluginManifest.unsafe(interpreter)) else { throw WorkflowFailure("请检查 Python 解释器和执行超时。") }
    }
}

struct LocalStep: Codable, Equatable {
    var id = UUID()
    var disabled = false
    var failure = 0
    var retries = 1
    var parent: UUID?
    var condition = 0
    var match = ""
    var pass = false
    var setup: ScriptSetup?
    static let conditions = ["完成", "成功", "失败", "输出包含", "输出等于", "输出非空"]
    static let policies = ["失败时停止", "失败时继续", "失败时询问", "自动重试"]
    var missingParent: Bool { parent == nil && (condition != 0 || pass || !match.isEmpty) }

    static func validate(_ steps: [PluginManifest.Step]) throws {
        var seen: [UUID: PluginManifest.Step] = [:]
        for (i, step) in steps.enumerated() {
            guard let rule = step.rule else { continue }
            guard seen[rule.id] == nil, policies.indices.contains(rule.failure), (1...5).contains(rule.retries),
                  conditions.indices.contains(rule.condition), rule.match.utf16.count <= 256,
                  !PluginManifest.unsafe(rule.match), step.kind != .wait || rule.failure == 0
            else { throw PluginManifest.Issue.step }
            guard !rule.missingParent else { throw WorkflowFailure("第 \(i+1) 步缺少上游步骤。") }
            if let parent = rule.parent {
                guard let source = seen[parent], source.kind != .wait, step.kind != .wait,
                      !rule.pass || (step.isScript && source.isScript),
                      rule.condition < 3 || source.isScript,
                      ![3,4].contains(rule.condition) || !rule.match.isEmpty else {
                    throw WorkflowFailure("第 \(i+1) 步的上游无效，请检查顺序、类型或匹配条件。")
                }
            }
            try rule.setup?.validate()
            seen[rule.id] = step
        }
    }
}

struct LibraryScript: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var category = ""
    var enabled = true
    var favorite = false
    var directory = ""
    var path = ""
    var code = ""
    var setup = ScriptSetup()
    // Reuse parameter collection and the normal script confirmation without saving a scene.
    var singleRun: SavedScene {
        var title = name
        while title.utf16.count > 32 { title.removeLast() }
        return SavedScene(recipe: SceneRecipe(name: title, steps: [.init(kind: .script, value: id.uuidString)], text: ""))
    }

    func prepared() throws -> WorkflowScript {
        try setup.validate()
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf16.count <= 48,
              !PluginManifest.unsafe(name), category.count <= 32, !PluginManifest.unsafe(category),
              directory.isEmpty || (directory.hasPrefix("/") && !PluginManifest.unsafe(directory))
        else { throw WorkflowFailure("请核对名称、分类和工作目录。") }
        let url = URL(fileURLWithPath: directory.isEmpty ? NSHomeDirectory() : directory, isDirectory: true)
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else { throw WorkflowFailure("工作目录不可用。") }
        var step = PluginManifest.Step(kind: path.isEmpty ? .script : .scriptFile, value: path.isEmpty ? code : path)
        step.rule = LocalStep(setup: setup)
        _ = try step.validate(local: true)
        return try WorkflowScript(step, directory: url, name: name)
    }
}

@MainActor
final class ScriptShelf: ObservableObject {
    static let shared = ScriptShelf(defaults: .standard)
    private let defaults: UserDefaults
    private let key = "orbit.automation.library.v1"
    @Published private(set) var items = [LibraryScript]()
    @Published private(set) var history: [String]
    @Published private(set) var output: [UUID: String] = [:]
    private var damaged = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        history = defaults.stringArray(forKey: "orbit.automation.history") ?? []
        if let data = defaults.data(forKey: key) {
            do { items = try JSONDecoder().decode([LibraryScript].self, from: data) }
            catch { damaged = true }
        }
    }
    func find(_ id: String) -> LibraryScript? { items.first { $0.id.uuidString == id } }
    func save(_ item: LibraryScript, remove: Bool = false) throws {
        guard !damaged else { throw WorkflowFailure("脚本库读取失败，已保留原数据。") }
        var next = items.filter { $0.id != item.id }
        if !remove {
            guard !next.contains(where: { $0.name == item.name }) else { throw WorkflowFailure("脚本名称重复。") }
            next.append(item)
        }
        let data = try JSONEncoder().encode(next)
        guard data.count <= 8 * 1024 * 1024 else { throw WorkflowFailure("脚本库超过 8 MB。") }
        defaults.set(data, forKey: key)
        if remove || items.first(where: { $0.id == item.id }) != item {
            output.removeValue(forKey: item.id)
        }
        items = next
    }
    func setOutput(_ text: String, for entry: LibraryScript) {
        // A running script may finish after it has been edited or removed.
        guard items.contains(entry) else { return }
        output[entry.id] = text
    }

    func record(_ name: String, _ status: String, _ elapsed: Int) {
        history.insert("\(Date().formatted()) · \(name) · \(status) · \(elapsed) ms", at: 0)
        history = Array(history.prefix(100))
        defaults.set(history, forKey: "orbit.automation.history")
    }
    func clear() {
        history.removeAll()
        output.removeAll()
        defaults.removeObject(forKey: "orbit.automation.history")
    }
}

extension WorkflowScript {
    @MainActor mutating func collect() throws {
        let front = NSWorkspace.shared.frontmostApplication
        for field in setup.fields {
            let alert = NSAlert()
            alert.messageText = field.label
            alert.informativeText = "\(name) · ORBIT_\(field.key) · 仅本次运行使用"
            var value = ""
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 26))
            let picker = NSPopUpButton(frame: input.frame)
            let toggle = NSButton(checkboxWithTitle: "启用", target: nil, action: nil)
            let date = NSDatePicker(frame: input.frame)
            var boxes: [NSButton] = []
            switch field.type {
            case "file", "folder", "current", "selection":
                let panel = NSOpenPanel()
                panel.title = field.label
                panel.canChooseDirectories = ["current","folder"].contains(field.type)
                panel.canChooseFiles = !panel.canChooseDirectories
                panel.allowsMultipleSelection = field.type == "selection"
                if field.type == "current", FinderActions.permitted(ask: false) { panel.directoryURL = try? TerminalApp.finderDirectory() }
                let selected = field.type == "selection" ? FinderActions.selected(front: front, preview: false) : []
                if selected.isEmpty && panel.runModal() != .OK { throw CancellationError() }
                let urls = selected.isEmpty ? panel.urls : selected
                guard (1...64).contains(urls.count) else { throw WorkflowFailure("请选择 1–64 项。") }
                value = field.type == "selection" ? String(decoding: try JSONEncoder().encode(urls.map(\.path)), as: UTF8.self) : urls[0].path
            case "choice":
                picker.addItems(withTitles: field.choices)
                alert.accessoryView = picker
            case "multi":
                boxes = field.choices.map { NSButton(checkboxWithTitle: $0, target: nil, action: nil) }
                let stack = NSStackView(views: boxes)
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.frame.size = stack.fittingSize
                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 180))
                scroll.documentView = stack
                scroll.hasVerticalScroller = true
                alert.accessoryView = scroll
            case "date":
                date.datePickerElements = .yearMonthDay
                date.dateValue = Date()
                alert.accessoryView = date
            case "switch":
                toggle.sizeToFit()
                alert.accessoryView = toggle
            default: alert.accessoryView = input
            }
            if alert.accessoryView != nil {
                alert.addButton(withTitle: "下一步")
                alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { throw CancellationError() }
                switch field.type {
                case "date":
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd"
                    value = formatter.string(from: date.dateValue)
                case "switch": value = toggle.state == .on ? "1" : "0"
                case "choice": value = picker.titleOfSelectedItem ?? ""
                case "multi":
                    let names = boxes.filter { $0.state == .on }.map(\.title)
                    if !names.isEmpty { value = String(decoding: try JSONEncoder().encode(names), as: UTF8.self) }
                default: value = input.stringValue
                }
            }
            guard !value.isEmpty, !value.utf8.contains(0), value.utf8.count <= 16000,
                  field.type != "number" || Double(value)?.isFinite == true else {
                throw WorkflowFailure("请检查参数「\(field.label)」。")
            }
            parameters["ORBIT_" + field.key] = value
        }
    }
}
