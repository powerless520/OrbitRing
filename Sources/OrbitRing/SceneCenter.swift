import SwiftUI
import UniformTypeIdentifiers

struct ScenePicker: View {
    @Binding var action: RingAction
    let scenes: [SavedScene]
    let manage: () -> Void

    var body: some View {
        let current = scenes.first { $0.id.uuidString == action.target }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldTitle("场景")
                Spacer()
                Button("管理场景", action: manage).buttonStyle(.link)
            }
            Picker("场景", selection: Binding(get: { current?.id.uuidString ?? "" }, set: { id in
                guard let scene = scenes.first(where: { $0.id.uuidString == id }) else { return }
                var next = action
                if next.name.isEmpty || next.name == current?.recipe.name { next.name = scene.recipe.name }
                next.target = id
                action = next
            })) {
                if current == nil { Text("选择已保存的场景").tag("") }
                ForEach(scenes) { Text(verbatim: $0.recipe.name).tag($0.id.uuidString) }
            }.labelsHidden().frame(maxWidth: .infinity).disabled(scenes.isEmpty)
            Text(current.map { "\($0.recipe.steps.count) 步，运行前会逐步检查本机配置。" } ?? "请先导入场景并绑定本机应用。")
                .font(.caption).foregroundStyle(Color.secondaryInk)
        }
    }
}

@MainActor
private struct SceneSteps: View {
    let recipe: SceneRecipe
    var status: SceneStatus?
    var delivery: SavedScene.Delivery = .manual
    var fix: ((SceneCheck.Problem) -> Void)?

    private func detail(_ step: PluginManifest.Step) -> String {
        if !step.enabled { return "已停用" }
        if step.isScript { return ScriptShelf.shared.find(step.value)?.name ?? "待选择脚本" }
        if step.kind == .wait { return step.value + " 毫秒" }
        if step.kind == .folder || step.kind == .terminal,
           let item = RingAction.utilities.first(where: { $0.target == step.value }) {
            return "\(item.name)  (\(step.value))"
        }
        return step.value
    }

    @ViewBuilder private func repair(_ problem: SceneCheck.Problem) -> some View {
        HStack {
            Text(problem.message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            switch problem {
            case .application: Button("选择应用…") { fix?(problem) }
            case .directory: Button("编辑目录") { fix?(problem) }
            case .terminal: Button("终端设置") { fix?(problem) }
            case .permission: Button("开启辅助功能…") { fix?(problem) }
            case .script: Button("脚本管理") { fix?(problem) }
            case .excluded: Button("编辑场景") { fix?(problem) }
            case .browser: EmptyView()
            }
        }.buttonStyle(.link).foregroundStyle(Color(hex: 0xa65210)).padding(.leading, 26)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                let problem = status?.issues[index + 1]
                let active = status?.step == index + 1
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 10) {
                        Text(String(format: "%02d", index + 1)).monospacedDigit().foregroundStyle(Color.secondaryInk)
                        Image(systemName: active ? "play.fill" : step.icon).foregroundStyle(Color.accent).frame(width: 18)
                        Text(step.title).fixedSize()
                        Text(verbatim: detail(step))
                            .textSelection(.enabled).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem { repair(problem) }
                }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                    .background(problem != nil ? Color(hex: 0xfff4e4) : (active ? Color.accent.opacity(0.1) : Color.faint),
                                in: RoundedRectangle(cornerRadius: 10))
            }
            if !recipe.text.isEmpty {
                Text(delivery.title).fontWeight(.medium).padding(.top, 10)
                Text(verbatim: recipe.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .lineSpacing(4).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

struct SceneReview: View {
    let scene: SavedScene
    let edit: () -> Void
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增场景「\(scene.recipe.name)」").font(.system(size: 19, weight: .bold))
            Text("共 \(scene.recipe.steps.count) 步。请核对网址和文本，保存不会运行步骤或复制文本。")
                .foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if !scene.recipe.slots.isEmpty {
                Text("保存后需绑定应用 · " + scene.recipe.slots.joined(separator: "、"))
                    .foregroundStyle(Color(hex: 0xa65210)).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView { SceneSteps(recipe: scene.recipe) }.frame(height: 300)
            HStack {
                Button("编辑后保存", action: edit).buttonStyle(.link)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存场景", action: confirm).buttonStyle(StudioButton(primary: true))
            }
        }.padding(24).frame(width: 550)
    }
}

struct SceneCenter: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: PluginLibrary
    @State private var issue: String?
    @State private var removing = false
    @State private var binding: AppModel.SceneBinding?
    @State private var message: String?
    @AppStorage(TerminalApp.defaultKey) private var terminalID = TerminalApp.systemID

    private var current: SavedScene? {
        model.config.scenes.first { $0.id == model.selectedScene } ?? model.config.scenes.first
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 15) {
                HStack {
                    Text("我的场景").font(.system(size: 19, weight: .bold))
                    Spacer()
                    Button {
                        let recipe = SceneRecipe(name: "新场景", steps: [WorkflowDraft.make(.browser)], text: "")
                        newDraft(recipe)
                    } label: { Label("新建", systemImage: "plus") }.buttonStyle(StudioButton())
                }
                HStack {
                    Button("粘贴并预览") {
                        preview(NSPasteboard.general.string(forType: .string) ?? "")
                    }.buttonStyle(StudioButton(primary: true))
                    Button("导入文件…", action: openFile).buttonStyle(StudioButton())
                }
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(model.config.scenes) { scene in
                            Button {
                                model.selectedScene = scene.id
                                message = nil
                            } label: {
                                HStack {
                                    Text(verbatim: scene.recipe.name).fontWeight(.medium).lineLimit(1)
                                    Spacer()
                                    Text(scene.shortcut == nil ? "\(scene.recipe.steps.count) 步" : scene.shortcutTitle)
                                        .font(.caption)
                                }.padding(13).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(scene.id == current?.id ? Color.accent : Color.ink)
                            .background(scene.id == current?.id ? Color.accent.opacity(0.1) : .white,
                                        in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                Menu("从模板开始") {
                    ForEach(SceneRecipe.templates, id: \.name) { recipe in
                        Button(recipe.name) { reviewTemplate(recipe) }
                    }
                    Menu("更多场景") {
                        ForEach(SceneTools.examples, id: \.name) { recipe in
                            Button(recipe.name) { reviewTemplate(recipe) }
                        }
                    }
                }
                if let status = library.sceneStatus, library.running == status.scene.id.uuidString,
                   current?.id != status.scene.id {
                    Button("停止场景 · " + status.scene.recipe.name) { library.cancel() }
                        .buttonStyle(StudioButton()).lineLimit(1)
                }
                Button("AI 助手 · 生成场景或轮盘") {
                    model.assistant.task = .scene
                    model.page = .assistant
                }.buttonStyle(.link)
                UndoImportButton(model: model)
                Text("可粘贴场景 JSON、跨平台轮盘或导入链接。配置只保存在本机。")
                    .font(.caption).foregroundStyle(Color.secondaryInk).lineSpacing(4)
            }.padding(23).frame(width: 285).background(Color(hex: 0xf7f7fc))
            Color.line.frame(width: 1)
            if let scene = current {
                details(scene)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "play.rectangle").font(.system(size: 36)).foregroundStyle(Color.accent)
                    Text("把常用步骤保存为场景").font(.system(size: 19, weight: .semibold))
                    Text("选择模板后可以先看步骤，再决定是否保存。").foregroundStyle(Color.secondaryInk)
                    ForEach(SceneRecipe.templates, id: \.name) { recipe in
                        Button {
                            reviewTemplate(recipe)
                        } label: {
                            HStack {
                                Text(recipe.name).fontWeight(.medium)
                                Spacer()
                                Text(recipe.steps.map(\.title).joined(separator: " → ")).foregroundStyle(Color.secondaryInk)
                            }.frame(width: 400)
                        }.buttonStyle(StudioButton())
                    }
                    Menu("浏览更多场景模板…") {
                        ForEach(SceneTools.examples, id: \.name) { recipe in
                            Button(recipe.name) { reviewTemplate(recipe) }
                        }
                    }.frame(width: 400)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert("无法完成操作", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
    }

    private func details(_ scene: SavedScene) -> some View {
        let recipe = scene.recipe
        let status = library.sceneStatus.flatMap { item in
            item.scene == scene && (item.terminalID == terminalID || library.running == scene.id.uuidString) ? item : nil
        }
        let missing = recipe.steps.filter { $0.enabled && $0.isApp && scene.bindings[$0.value] == nil }
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: recipe.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                Spacer()
                if library.running == scene.id.uuidString {
                    Button("停止场景") { library.cancel() }.buttonStyle(StudioButton())
                } else {
                    Button("运行场景") { message = nil; model.runScene(scene) { issue = $0 } }
                        .buttonStyle(StudioButton(primary: true)).disabled(library.running != nil || !missing.isEmpty)
                }
                Button("检查场景") { message = nil; model.runScene(scene, checkOnly: true) { issue = $0 } }
                    .buttonStyle(StudioButton()).disabled(library.running != nil)
                    .help("只检查本机配置，不打开项目、不复制或预填文本。网址仅检查格式。")
                Button("编辑") { model.sceneDraft = scene }.buttonStyle(StudioButton())
                    .disabled(library.running == scene.id.uuidString)
                Button("删除") { removing = true }.buttonStyle(.link).foregroundStyle(.red)
                    .disabled(library.running == scene.id.uuidString)
                    .alert("删除「\(recipe.name)」？", isPresented: $removing) {
                        Button("取消", role: .cancel) {}
                        Button("删除", role: .destructive) { model.removeScene(scene.id) }
                    } message: { Text("已绑定的轮盘分区将标为待配置。") }
            }
            if let key = scene.shortcut, model.unavailableShortcuts.contains(key) {
                Text("\(scene.shortcutTitle) 已被占用，请编辑场景更换快捷键。").foregroundStyle(.orange)
            } else {
                Text("快捷键 \(scene.shortcutTitle)  ·  \(scene.runMode == 2 ? "混合" : scene.runMode == 1 ? "并行" : "串行")  ·  可在「轮盘编辑」中选择要绑定的分区。")
                    .foregroundStyle(Color.secondaryInk)
            }
            if let status {
                Label(status.message, systemImage: status.issues.isEmpty ? "info.circle" : "exclamationmark.triangle")
                    .foregroundStyle(status.issues.isEmpty ? Color.accent : Color(hex: 0xa65210))
                    .fixedSize(horizontal: false, vertical: true)
            } else if !missing.isEmpty {
                Text("还需选择 \(missing.count) 个本机应用，选好后即可运行。").foregroundStyle(Color(hex: 0xa65210))
            }
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(recipe.slots, id: \.self) { slot in
                        HStack {
                            Image(systemName: "app").foregroundStyle(Color.accent)
                            Text(verbatim: slot)
                            Text(scene.bindings[slot] ?? "尚未绑定").lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(Color.secondaryInk)
                            Spacer()
                            Button("选择应用…") { bind(slot, scene: scene) }.buttonStyle(.link)
                                .disabled(library.running == scene.id.uuidString)
                        }.padding(.horizontal, 6)
                    }
                    SceneSteps(recipe: recipe, status: status, delivery: scene.delivery, fix: { problem in
                        switch problem {
                        case .application(let slot): bind(slot, scene: scene)
                        case .directory, .excluded: model.sceneDraft = scene
                        case .permission: SelectionReader.requestPermission()
                        case .script: model.page = .scripts
                        case .terminal: model.openSettings(.files)
                        case .browser: break
                        }
                    })
                }
            }
            Color.line.frame(height: 1)
            HStack {
                bindButton(scene).disabled(library.running != nil || !missing.isEmpty)
                if !recipe.text.isEmpty {
                    Button("复制文本") { copy { recipe.text } }
                }
                if recipe.localOnly { Text("含本机步骤或流程规则，不可分享").font(.caption) }
                else {
                    Button("复制场景 JSON") { copy { String(decoding: try recipe.encoded(), as: UTF8.self) } }
                    Button("复制导入链接") { copy { try PortableImport.link(for: recipe) } }
                }
            }.buttonStyle(StudioButton())
            Text(message ?? "分享前请检查网址和文本。应用路径不会导出。").font(.caption).foregroundStyle(Color.secondaryInk)
        }.padding(27)
    }

    private func bindButton(_ scene: SavedScene) -> some View {
        Button("绑定当前分区") { binding = model.proposedBinding(for: scene) }
            .buttonStyle(StudioButton(primary: true))
            .alert(item: $binding) { target in
                let warning = target.old.kind == .group ? "\n原有二级分区也会被替换。" : ""
                return Alert(title: Text("将「\(target.old.displayName)」替换为「\(target.scene.recipe.name)」？"),
                             message: Text(target.location + warning),
                             primaryButton: .default(Text("绑定")) { model.bindScene(target) },
                             secondaryButton: .cancel(Text("取消")))
            }
    }

    private func reviewTemplate(_ recipe: SceneRecipe) {
        let alert = NSAlert()
        alert.messageText = recipe.name
        let steps = recipe.steps.enumerated().map { "\($0.offset + 1). \($0.element.title)  \($0.element.value)" }
        alert.informativeText = steps.joined(separator: "\n") + "\n\n" + SceneTools.guidance(recipe)
        alert.addButton(withTitle: "编辑副本")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn { newDraft(recipe) }
    }

    private func newDraft(_ recipe: SceneRecipe) {
        do { model.sceneDraft = try recipe.copy(existing: model.config.scenes) }
        catch { issue = error.localizedDescription }
    }

    private func preview(_ text: String) {
        do {
            model.pendingImport = try PortableImport.preview(text, config: model.config)
            message = nil
        } catch { issue = error.localizedDescription }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "预览配置"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw PortableImport.Issue.unsupported }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: ProfileArchive.limit + 1) ?? Data()
            guard data.count <= ProfileArchive.limit else { throw ProfileArchive.Issue.tooLarge }
            guard let text = String(data: data, encoding: .utf8) else { throw PortableImport.Issue.unsupported }
            preview(text)
        } catch { issue = error.localizedDescription }
    }

    private func bind(_ slot: String, scene: SavedScene) {
        do {
            guard let path = try SceneEditor.pickApplication(),
                  let index = model.config.scenes.firstIndex(of: scene) else { return }
            model.config.scenes[index].bindApplication(path, to: slot)
            if scene.delivery == .prefill && model.config.scenes[index].delivery == .manual {
                message = "已更换末步应用。请在编辑中重新开启预填。"
            }
        } catch { issue = error.localizedDescription }
    }

    private func copy(_ makeText: () throws -> String) {
        do {
            let value = try makeText()
            NSPasteboard.general.clearContents()
            message = NSPasteboard.general.setString(value, forType: .string) ? "已复制到剪贴板。" : "剪贴板写入失败。"
        } catch { issue = error.localizedDescription }
    }
}
