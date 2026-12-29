import SwiftUI
import UniformTypeIdentifiers

extension WorkflowDraft {
    func target(_ step: Step) -> String {
        if step.isApp {
            guard let app = bindings[step.value] else { return "待选择本机应用" }
            return app + (step.usesProject ? " → " + (project ?? "待选择项目目录") : "")
        }
        if step.usesProject { return project ?? "待选择项目目录" }
        if step.kind == .script { return step.value.isEmpty ? "待编写脚本" : "zsh · 内联脚本" }
        if step.kind == .browser { return "系统默认浏览器" }
        return step.value + (step.kind == .wait ? " 毫秒" : "")
    }
}

struct WorkflowSteps: View {
    typealias Step = PluginManifest.Step
    @Binding var draft: WorkflowDraft
    @Binding var selected: Int
    let run: (Int) -> Void
    @State private var removed: (Int, Step)?
    @State private var session = UUID()
    @State private var graph = false

    private var steps: [Step] { draft.current.steps }
    private var index: Int { min(selected, steps.count - 1) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack {
                    Text("执行顺序  \(steps.count) / 32").fontWeight(.semibold)
                    Spacer()
                    Menu("＋ 添加步骤") {
                        ForEach(Step.Kind.editor, id: \.self) { kind in
                            let item = WorkflowDraft.make(kind)
                            Button {
                                draft.addStep(kind)
                                selected = steps.count - 1
                                if item.isApp { chooseApp() }
                            } label: { Label(item.title, systemImage: item.icon) }
                        }
                    }.fixedSize().disabled(steps.count >= 32)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 7) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                                row(i, step).id(i)
                            }
                        }
                    }.onChange(of: selected) { _, i in proxy.scrollTo(i) }
                }
                if let removed, steps.count < 32 {
                    Button("撤销删除") {
                        let i = min(removed.0, steps.count)
                        draft.current.steps.insert(removed.1, at: i)
                        selected = i
                        self.removed = nil
                    }
                }
            }.padding(14).frame(width: 263).background(Color.faint)
            VStack(alignment: .leading, spacing: 16) {
                controls
                HStack {
                    Button("流程图") { graph = true }
                    Button("插入") {
                        let at = index + 1
                        draft.current.steps.insert(WorkflowDraft.make(.browser), at: at)
                        selected = at
                    }.disabled(steps.count >= 32)
                    Button("复制") {
                        let at = index + 1
                        let copy = steps[index].duplicateStep()
                        draft.current.steps.insert(copy, at: at)
                        selected = at
                    }.disabled(steps.count >= 32)
                    Button(steps[index].enabled ? "停用" : "启用") { draft.current.steps[index].configure { $0.disabled.toggle() } }
                    Spacer()
                }.sheet(isPresented: $graph) { AutomationGraph(steps: steps) { draft.current.steps = $0 } }
                ScrollView {
                    inspector(steps[index], at: index)
                        .frame(maxWidth: .infinity, alignment: .leading).id(index)
                }
            }.padding(18)
        }
    }

    private func row(_ i: Int, _ step: Step) -> some View {
        let token = session.uuidString + "/"
        return HStack(spacing: 10) {
            Text(String(format: "%02d", i + 1)).foregroundStyle(Color.accent).monospacedDigit()
                .draggable(token + String(i)).help("拖动序号排序")
            Image(systemName: step.icon).frame(width: 20).foregroundStyle(Color.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text((step.enabled ? "" : "已停用 · ") + step.title).fontWeight(.semibold)
                Text(verbatim: draft.target(step)).font(.caption).foregroundStyle(Color.secondaryInk)
                    .lineLimit(1).truncationMode(.middle).help(draft.target(step))
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).frame(height: 56)
            .background(i == index ? Color.accent.opacity(0.13) : .white, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle()).onTapGesture { selected = i }
            .dropDestination(for: String.self) { items, _ in
                guard let item = items.first, item.hasPrefix(token), let from = Int(item.dropFirst(token.count)),
                      draft.move(from, to: i) else { return false }
                selected = i
                return true
            }
    }

    private var controls: some View {
        let i = index
        let step = steps[i]
        return HStack {
            Text("第 \(i + 1) 步").fontWeight(.semibold)
            Picker("类型", selection: Binding(get: { step.kind.base }, set: { kind in
                guard step.kind.base != kind, !step.isScript || step.value.isEmpty || confirm("放弃这一步的脚本？") else { return }
                let next = draft.create(kind, previous: step.value)
                draft.current.steps[i] = next
                if next.isApp { chooseApp() }
            })) {
                ForEach(Step.Kind.editor, id: \.self) { kind in
                    Text(WorkflowDraft.make(kind).title).tag(kind)
                }
            }.labelsHidden().frame(width: 127)
            Button("↑") { if draft.move(i, to: i - 1) { selected = i - 1 } }.disabled(i == 0)
            Button("↓") { if draft.move(i, to: i + 1) { selected = i + 1 } }.disabled(i + 1 >= steps.count)
            Button("删除") {
                removed = (i, step)
                draft.removeStep(i)
                selected = min(i, steps.count - 1)
            }.disabled(steps.count <= 1)
            Spacer()
            Button("单步试运行") { run(i) }.buttonStyle(StudioButton()).disabled(!step.enabled)
        }
    }

    private func confirm(_ title: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func chooseApp(_ dropped: URL? = nil) {
        do {
            let path: String
            if let dropped {
                guard dropped.isFileURL, SceneCheck.isApplication(dropped.path) else { throw PluginManifest.Issue.step }
                path = dropped.path
            } else {
                guard let app = try SceneEditor.pickApplication() else { return }
                path = app
            }
            var slot = steps[index].value
            let others = affected { $0.isApp && $0.value == slot }
            if others.count > 1 {
                let alert = NSAlert()
                alert.messageText = "这些步骤共用同一个应用"
                alert.informativeText = others.joined(separator: "\n")
                alert.addButton(withTitle: "只改这一步")
                alert.addButton(withTitle: "全部更改")
                alert.addButton(withTitle: "取消")
                switch alert.runModal() {
                case .alertFirstButtonReturn:
                    slot = draft.create(.application).value
                    draft.current.steps[index].value = slot
                case .alertSecondButtonReturn: break
                default: return
                }
            }
            draft.bindings[slot] = path
        } catch { NSAlert(error: error).runModal() }
    }

    private func affected(_ match: (Step) -> Bool) -> [String] {
        draft.file.commands.flatMap { command in
            command.steps.enumerated().compactMap { i, step in
                match(step) ? "\(command.name) · 第 \(i + 1) 步" : nil
            }
        }
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "选择项目目录"
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        let items = affected { $0.usesProject || $0.isScript }
        if items.count > 1 && !confirm("以下步骤将使用 \(path)\n" + items.joined(separator: "\n")) { return }
        draft.project = path
    }

    private func selectFile(_ i: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.shellScript, UTType(filenameExtension: "py") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard ["sh", "zsh", "py"].contains(url.pathExtension) else { NSAlert(error: PluginManifest.Issue.script).runModal(); return }
        if steps[i].kind == .script && !steps[i].value.isEmpty && !confirm("用文件替换当前代码？") { return }
        var next = Step(kind: .scriptFile, value: url.path, rule: steps[i].rule)
        var setup = next.rule?.setup ?? ScriptSetup()
        setup.python = url.pathExtension == "py"
        next.configure { $0.setup = setup }
        draft.current.steps[i] = next
    }

    private func inspector(_ step: Step, at i: Int) -> some View {
        let value = Binding<String>(get: {
            steps.indices.contains(i) && steps[i].kind == step.kind ? steps[i].value : ""
        }, set: { text in
            if steps.indices.contains(i), steps[i].kind == step.kind { draft.current.steps[i].value = text }
        })
        return VStack(alignment: .leading, spacing: 12) {
            switch step.kind {
            case .application, .projectApp:
                let path = draft.bindings[step.value]
                HStack {
                    if let path {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 32, height: 32)
                        Text(verbatim: path).lineLimit(2).truncationMode(.middle).help(path)
                    } else { Text("选择本机应用或拖入 .app") }
                    Spacer()
                    Button(path == nil ? "选择应用…" : "更换应用…") { chooseApp() }
                }.padding(12).background(Color.faint, in: RoundedRectangle(cornerRadius: 8))
                    .dropDestination(for: URL.self) { urls, _ in
                        guard urls.count == 1 else { return false }
                        chooseApp(urls[0])
                        return true
                    }
                Picker("打开方式", selection: Binding(get: { step.kind }, set: { draft.current.steps[i].kind = $0 })) {
                    Text("仅启动").tag(Step.Kind.application)
                    Text("用此应用打开项目").tag(Step.Kind.projectApp)
                }.pickerStyle(.segmented)
                if step.usesProject && !WorkflowExecution.supportsProject(path ?? "") {
                    Text("打开项目仅支持 VS Code 和 Cursor，请更换应用或改为仅启动。").foregroundStyle(.red)
                }
                DisclosureGroup("高级 · 相同代号共用绑定") { TextField("应用代号", text: value) }
            case .folder, .terminal, .projectFolder, .projectTerminal:
                Picker("目标目录", selection: Binding(get: { step.usesProject ? "project" : step.value }, set: { target in
                    if target == "project" {
                        let kind: Step.Kind = step.kind == .folder ? .projectFolder : .projectTerminal
                        draft.current.steps[i] = Step(kind: kind, value: "")
                        if draft.project == nil { chooseDirectory() }
                    } else { draft.current.steps[i] = Step(kind: step.kind.base, value: target) }
                })) {
                    Text("主目录").tag("~")
                    Text("桌面").tag("~/Desktop")
                    Text("文档").tag("~/Documents")
                    Text("下载").tag("~/Downloads")
                    Text("项目目录…").tag("project")
                }
                if step.kind.base == .terminal { Text("只打开终端，不输入命令。").foregroundStyle(Color.secondaryInk) }
            case .website: TextField("完整的 HTTPS 网址", text: value)
            case .browser: Text("使用系统默认浏览器")
            case .wait:
                TextField("1–30000", text: value).frame(width: 120)
                Text("毫秒 · 总计最多 120 秒，最后一步不能等待。")
            case .script, .scriptFile:
                HStack {
                    Text("每次运行前确认").foregroundStyle(Color.secondaryInk)
                    Spacer()
                    Button("选择文件…") { selectFile(i) }
                }
                ScriptSetupView(setup: Binding(get: {
                    steps.indices.contains(i) ? steps[i].rule?.setup ?? ScriptSetup() : ScriptSetup()
                }, set: { value in
                    if steps.indices.contains(i) { draft.current.steps[i].configure { $0.setup = value } }
                }), external: step.kind == .scriptFile)
                if step.kind == .script {
                    PluginSourceEditor(source: value).frame(height: 120)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                } else {
                    Text(verbatim: step.value).textSelection(.enabled)
                    Button("改为编写脚本") { draft.current.steps[i] = WorkflowDraft.make(.script) }
                }
            }
            if step.usesProject || step.isScript {
                HStack {
                    Text(draft.project ?? (step.isScript ? "使用用户主目录" : "待选择项目目录"))
                        .lineLimit(2).truncationMode(.middle).help(draft.project ?? "")
                    Spacer()
                    Button("选择项目目录…") { chooseDirectory() }
                }
            }
        }.textFieldStyle(.roundedBorder)
    }
}

struct WorkflowRunRequest: Identifiable {
    let id = UUID()
    var only: Int?
    var check = false
}

struct WorkflowRunPanel: View {
    let draft: WorkflowDraft
    @ObservedObject var library: PluginLibrary
    let request: WorkflowRunRequest
    var edit: ((Int) -> Void)? = nil
    @State private var issue: WorkflowIssue?
    @Environment(\.dismiss) private var dismiss
    @State private var busy = true
    @State private var started = false
    @State private var message = "正在检查本机配置…"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.check ? "检查当前动作" : request.only == nil ? "运行当前动作" : "单步试运行").font(.headline)
            ScrollView {
                Text(verbatim: message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(busy ? "停止" : "返回编辑") {
                    if busy { library.cancel() } else { dismiss() }
                }.buttonStyle(StudioButton())
                if let issue, !busy {
                    if let edit {
                        Menu("定位问题步骤") {
                            ForEach(issue.steps, id: \.self) { i in
                                Button("第 \(i + 1) 步 · " + draft.current.steps[i].title) { edit(i); dismiss() }
                            }
                        }.fixedSize()
                    }
                    if issue.canRetry, !request.check, let i = issue.steps.first {
                        Button("仅重试第 \(i + 1) 步") { start(i, retry: true) }.buttonStyle(StudioButton(primary: true))
                    }
                }
            }
        }.padding(20).frame(width: 570, height: 390).interactiveDismissDisabled(busy)
            .onAppear {
                guard !started else { return }
                started = true
                start(request.only)
            }
            .onDisappear { if busy { library.cancel() } }
    }

    private func start(_ only: Int?, retry: Bool = false) {
        issue = nil
        busy = true
        let prefix = retry ? "仅重试这一步，不继续执行后续步骤。\n\n" : ""
        message = prefix + "正在检查本机配置…"
        var progress = ""
        library.runWorkflow(draft, only: only, check: request.check, runner: ActionRunner(),
                            progress: { progress = $0; message = prefix + $0 }) { result in
            busy = false
            switch result {
            case .success(let report): message = prefix + report
            case .failure(let error):
                issue = error as? WorkflowIssue
                if error is CancellationError {
                    message = prefix + (progress.isEmpty ? "已取消，未执行任何步骤。" :
                        progress + "\n已停止。已打开的窗口和文件更改会保留。")
                } else { message = prefix + error.localizedDescription }
            }
        }
    }
}
