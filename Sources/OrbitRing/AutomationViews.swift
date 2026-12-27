import SwiftUI
import UniformTypeIdentifiers

struct ScriptSetupView: View {
    @Binding var setup: ScriptSetup
    var external = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("解释器", selection: $setup.python) {
                    Text("zsh").tag(false)
                    Text("Python 3").tag(true)
                }.frame(width: 178).disabled(external)
                Stepper("超时 \(setup.timeout) 秒", value: $setup.timeout, in: 1...600)
            }
            if setup.python {
                HStack {
                    Text(setup.executable.isEmpty ? "未检测到 Python" : setup.executable).lineLimit(1).truncationMode(.middle)
                    Button("选择解释器") {
                        let panel = NSOpenPanel()
                        if panel.runModal() == .OK, let url = panel.url { setup.interpreter = url.path }
                    }
                    Button("自动") { setup.interpreter = "" }
                }
            }
            Text("参数通过 ORBIT_代号 传入，选项用 | 分隔。多选和选中文件使用 JSON 数组。")
                .font(.caption).foregroundStyle(Color.secondaryInk)
            ForEach(setup.fields.indices, id: \.self) { i in
                if setup.fields.indices.contains(i) {
                    HStack {
                        TextField("代号", text: $setup.fields[i].key).frame(width: 80)
                        TextField("显示名称", text: $setup.fields[i].label)
                        Picker("类型", selection: $setup.fields[i].type) {
                            ForEach(ScriptParameter.types.indices, id: \.self) { n in
                                Text(ScriptParameter.titles[n]).tag(ScriptParameter.types[n])
                            }
                        }.labelsHidden().frame(width: 108)
                        if ["multi","choice"].contains(setup.fields[i].type) {
                            TextField("选项", text: Binding(get: {
                                setup.fields.indices.contains(i) ? setup.fields[i].options ?? "" : ""
                            }, set: { if setup.fields.indices.contains(i) { setup.fields[i].options = $0 } }))
                        }
                        Button("移除") { if setup.fields.indices.contains(i) { setup.fields.remove(at: i) } }
                    }
                }
            }
            Button("＋ 添加参数") { setup.fields.append(ScriptParameter()) }.disabled(setup.fields.count >= 12)
        }.textFieldStyle(.roundedBorder)
    }
}

struct ScriptSheet: View {
    @State var draft: LibraryScript
    let commit: (LibraryScript) throws -> Void
    @State private var status = "保存不会执行脚本。"
    @Environment(\.dismiss) private var dismiss
    @State private var test: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("本机脚本").font(.title2.bold())
            HStack {
                TextField("名称", text: $draft.name)
                TextField("分类", text: $draft.category)
                Toggle("收藏", isOn: $draft.favorite)
                Toggle("启用", isOn: $draft.enabled)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("工作目录，留空使用主目录", text: $draft.directory)
                        Button("选择目录") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url { draft.directory = url.path }
                        }
                        Button("选择文件") {
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.shellScript, UTType(filenameExtension: "py") ?? .plainText]
                            if panel.runModal() == .OK, let url = panel.url {
                                draft.path = url.path
                                draft.setup.python = url.pathExtension == "py"
                                if draft.name.isEmpty { draft.name = url.deletingPathExtension().lastPathComponent }
                            }
                        }
                    }
                    if draft.path.isEmpty {
                        PluginSourceEditor(source: $draft.code).frame(height: 174)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                    } else {
                        Text(draft.path).textSelection(.enabled)
                        Button("切回内联代码") { draft.path = "" }
                    }
                    ScriptSetupView(setup: $draft.setup, external: !draft.path.isEmpty)
                }.padding(4)
            }.disabled(test != nil)
            ScrollView { Text(verbatim: status).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(height: 75).padding(8).background(Color.faint)
            HStack {
                Button("检查") {
                    do { let script = try draft.prepared(); status = "检查通过 · \(script.executable)\n\(script.source)" }
                    catch { status = error.localizedDescription }
                }.disabled(test != nil)
                if let test { Button("停止") { test.cancel() } }
                else {
                    Button("试运行") {
                        test = Task { @MainActor in
                            defer { test = nil }
                            do {
                                var script = try draft.prepared()
                                try script.collect()
                                try WorkflowScript.confirm([0: script])
                                status = "运行中…"
                                status = try await script.run()
                            } catch is CancellationError { status = "已取消" }
                            catch { status = error.localizedDescription }
                        }
                    }.disabled(!draft.enabled)
                }
                Spacer()
                Button("取消") { dismiss() }.disabled(test != nil)
                Button("保存脚本") {
                    do {
                        _ = try draft.prepared()
                        if !draft.path.isEmpty { draft.code = "" }
                        try commit(draft)
                        dismiss()
                    } catch { status = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: true)).disabled(test != nil)
            }
        }.padding(22).frame(width: 706, height: 570).textFieldStyle(.roundedBorder)
            .interactiveDismissDisabled(test != nil)
    }
}

struct ScriptIdea: Codable {
    let name: String
    let language: String
    let code: String
    let fields: [ScriptParameter]
    func draft(category: String) throws -> LibraryScript {
        guard ["python","zsh"].contains(language), code.utf8.count <= 16384 else { throw PluginManifest.Issue.script }
        let setup = ScriptSetup(python: language == "python", fields: fields)
        try setup.validate()
        _ = try PluginManifest.Step(kind: .script, value: code).validate(local: true)
        return LibraryScript(name: name, category: category, code: code, setup: setup)
    }
    static let examples: [(String, ScriptIdea)] = [
        ("办公", .init(name: "所选文件清单", language: "python", code: "import os,json\nfor path in json.loads(os.environ['ORBIT_FILES']): print(path)", fields: [.init(key: "FILES", label: "选择资料", type: "selection")])),
        ("摄影", .init(name: "素材格式统计", language: "python", code: "import pathlib,os,collections\nprint(collections.Counter(p.suffix.lower() for p in pathlib.Path(os.environ['ORBIT_DIR']).iterdir() if p.is_file()))", fields: [.init(key: "DIR", label: "素材目录", type: "current")])),
        ("财务", .init(name: "CSV 列合计", language: "python", code: "import os,csv,decimal\nwith open(os.environ['ORBIT_FILE'],encoding='utf-8-sig',newline='') as f:\n    print(sum(decimal.Decimal(row[os.environ['ORBIT_COLUMN']]) for row in csv.DictReader(f)))", fields: [.init(key: "FILE", label: "CSV 表格", type: "file"), .init(key: "COLUMN", label: "列名")])),
        ("教学", .init(name: "作业缺交名单", language: "python", code: "import os,pathlib\nfolder=pathlib.Path(os.environ['ORBIT_DIR'])\nfiles={p.stem for p in folder.iterdir() if p.is_file()}\nfor name in pathlib.Path(os.environ['ORBIT_LIST']).read_text(encoding='utf-8-sig').splitlines():\n    if name.strip() not in files: print(name)", fields: [.init(key: "LIST", label: "名单，每行一人", type: "file"), .init(key: "DIR", label: "作业目录", type: "folder")])),
        ("运营", .init(name: "发布素材检查", language: "python", code: "import json,os,pathlib\nfolder=pathlib.Path(os.environ['ORBIT_DIR'])\nfor ext in json.loads(os.environ['ORBIT_TYPES']): print(ext,sum(1 for p in folder.iterdir() if p.is_file() and p.suffix.lower()==ext))", fields: [.init(key:"DIR",label:"发布目录",type:"folder"), .init(key:"TYPES",label:"素材类型",type:"multi",options:".mp4|.png|.jpg|.srt")])),
        ("开发", .init(name: "工作目录检查", language: "zsh", code: "print -r -- \"$ORBIT_DIR\"", fields: [.init(key: "DIR", label: "当前目录", type: "current")])),
        ("编排", .init(name: "显示上游结果", language: "zsh", code: "print -r -- \"$ORBIT_INPUT\"", fields: []))
    ]
}

@MainActor
struct ScriptCenter: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var shelf = ScriptShelf.shared
    @State private var edit: LibraryScript?
    @State private var query = ""
    @State private var feedback = ""
    @State private var ai = false
    @State private var request = ""
    @State private var answer = ""
    @State private var favorites = false
    @State private var history = false
    @State private var selected: UUID?

    private var filtered: [LibraryScript] {
        shelf.items.filter { (!favorites || $0.favorite) && (query.isEmpty || ($0.name + $0.category).localizedCaseInsensitiveContains(query)) }
    }

    private func references(_ item: LibraryScript) -> [SavedScene] {
        model.config.scenes.filter { scene in scene.recipe.steps.contains { $0.isScript && $0.value == item.id.uuidString } }
    }

    private func oneStep(_ item: LibraryScript) -> SavedScene {
        var title = item.name
        while title.utf16.count > 32 { title.removeLast() }
        return SavedScene(recipe: SceneRecipe(name: title, steps: [.init(kind: .script, value: item.id.uuidString)], text: ""))
    }

    private func bind(_ item: LibraryScript) {
        do {
            var scene = references(item).first { $0.recipe.steps.count == 1 && $0.recipe.steps[0].rule == nil && $0.delivery == .manual }
            let alert = NSAlert()
            alert.messageText = "将当前分区替换为「\(item.name)」？"
            alert.informativeText = "通过本机单步场景绑定。如果原有分区包含子轮盘，它也会被替换。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "确认替换")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            if scene == nil {
                let created = try oneStep(item).recipe.copy(existing: model.config.scenes)
                try model.saveScene(created)
                scene = model.config.scenes.first { $0.id == created.id }
            }
            if let scene, let target = model.proposedBinding(for: scene) { model.bindScene(target) }
        } catch { feedback = error.localizedDescription }
    }

    private func details(_ item: LibraryScript) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.name).font(.title2.bold())
            Text("\(item.enabled ? "已启用" : "已停用")  ·  \(item.setup.python ? "Python 3" : "zsh")  ·  \(item.setup.timeout) 秒  ·  \(item.setup.fields.count) 个参数")
            HStack {
                Button("试运行") { model.runScene(oneStep(item)) { feedback = $0 } }.disabled(!item.enabled)
                Button("编辑") { edit = item }
                Button("复制") {
                    var next = item
                    next.id = UUID()
                    next.name += " 副本"
                    edit = next
                }
                Button("绑定当前分区") { bind(item) }.disabled(!item.enabled)
                Button("删除", role: .destructive) {
                    guard references(item).isEmpty else { feedback = "请先解除下方的场景引用。"; return }
                    let alert = NSAlert()
                    alert.messageText = "从脚本库删除「\(item.name)」？原文件会保留。"
                    alert.addButton(withTitle: "取消")
                    alert.addButton(withTitle: "删除")
                    if alert.runModal() == .alertSecondButtonReturn {
                        do { try shelf.save(item, remove: true) } catch { feedback = error.localizedDescription }
                    }
                }
            }
            Text(item.path.isEmpty ? item.code : item.path).font(.body.monospaced()).textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.faint)
            Text("引用场景  ·  " + references(item).map(\.recipe.name).joined(separator: "、"))
            Text(shelf.output[item.id] ?? "运行后在这里查看结果").textSelection(.enabled)
        }
    }

    private var aiView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AI 脚本草稿").font(.title2.bold())
            TextField("填写任务需求，请勿包含敏感信息", text: $request)
            Button("复制提示词") {
                let prompt = """
                为 macOS 编写本机只读脚本，必要时先用选择题确认。需求为 \(request)
                返回纯 JSON 对象 {"name":"名称","language":"python","code":"import os\\nprint(os.environ['ORBIT_DIR'])","fields":[{"key":"DIR","label":"位置","type":"folder","options":""}]}。
                language 选 zsh 或 python。通过 ORBIT_大写代号 环境变量获取参数，不拼接命令。
                参数可选 text、number、file、folder、choice、multi、switch、date、current、selection。选项用 | 分隔，多选和选区用 JSON 数组，开关用 1 或 0。代码不超过 16KB，不联网、不删除或覆盖文件。
                """
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(prompt, forType: .string)
                feedback = "已复制，请把 AI 返回的 JSON 粘贴到下方。"
            }
            TextEditor(text: $answer).frame(height: 180)
            Button("预览草稿") {
                do {
                    guard answer.utf8.count <= 65536 else { throw PluginManifest.Issue.size }
                    edit = try JSONDecoder().decode(ScriptIdea.self, from: Data(answer.utf8)).draft(category: "AI 草稿")
                } catch { feedback = error.localizedDescription }
            }
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text("本机脚本").font(.title2.bold())
                Button("＋ 新建脚本") { edit = LibraryScript() }.buttonStyle(StudioButton(primary: true))
                Menu("行业模板") {
                    ForEach(ScriptIdea.examples.indices, id: \.self) { i in
                        let sample = ScriptIdea.examples[i]
                        Button(sample.0 + " · " + sample.1.name) {
                            do { edit = try sample.1.draft(category: sample.0) } catch { feedback = error.localizedDescription }
                        }
                    }
                }
                HStack {
                    Button("AI 脚本") { ai = true; history = false }
                    Button("执行历史") { history = true; ai = false }
                }
                TextField("搜索名称或分类", text: $query)
                Toggle("仅收藏", isOn: $favorites)
                ScrollView {
                    ForEach(filtered) { item in
                        Button((item.favorite ? "★ " : "") + item.name) {
                            selected = item.id; ai = false; history = false; feedback = ""
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(20).frame(width: 250).background(Color.faint)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if ai { aiView }
                    else if history {
                        Button("清空执行历史") { shelf.clear() }
                        ForEach(shelf.history.indices, id: \.self) { i in Text(shelf.history[i]) }
                    } else if let item = filtered.first(where: { $0.id == selected }) ?? filtered.first { details(item) }
                    else { Text("用行业模板开始，或新建 zsh / Python 脚本。每次运行前都会确认代码和参数。") }
                    Text(feedback).foregroundStyle(Color.secondaryInk)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.sheet(item: $edit) { item in
            ScriptSheet(draft: item) { next in
                try shelf.save(next)
                selected = next.id; ai = false; history = false; query = ""; favorites = false
            }
        }
    }
}
