import SwiftUI
import UniformTypeIdentifiers

struct PluginPicker: View {
    @Binding var action: RingAction
    @ObservedObject var library: PluginLibrary
    let manage: () -> Void

    private struct Option: Identifiable {
        let id: String
        let plugin: String
        let command: PluginManifest.Command
    }

    var body: some View {
        let choices = library.installed.filter(\.enabled).flatMap { plugin in
            plugin.manifest.commands.map {
                Option(id: plugin.id + "/" + $0.id, plugin: plugin.manifest.name, command: $0)
            }
        }
        let selected = choices.first { $0.id == action.target }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldTitle("工作流")
                Spacer()
                Button("管理插件", action: manage).buttonStyle(.link)
            }
            Picker("插件动作", selection: Binding(get: { selected?.id ?? "" }, set: { id in
                guard let choice = choices.first(where: { $0.id == id }) else { return }
                var next = action
                if next.name.isEmpty || next.name == selected?.command.name { next.name = choice.command.name }
                next.target = id
                action = next
            })) {
                if selected == nil {
                    Text(action.target.isEmpty ? "选择已启用的插件动作" : "动作已停用或不可用").tag("")
                }
                ForEach(choices) { entry in
                    Text(verbatim: "\(entry.plugin) · \(entry.command.name)").tag(entry.id)
                }
            }.labelsHidden().frame(maxWidth: .infinity).disabled(choices.isEmpty)
            Text(selected.map { "\($0.command.steps.count) 个步骤，详情见插件管理。" } ?? "安装并启用插件后，在这里选择动作。")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
        }
    }
}

struct PluginCenter: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: PluginLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var selection: String?
    @State private var draft: WorkflowDraft?
    @State private var deleteDraft = false
    @State private var review: PluginManifest?
    @State private var edited: InstalledPlugin?
    @State private var issue: String?
    @State private var removing = false
    @State private var assignment: PluginManifest.Command?

    private var current: InstalledPlugin? {
        library.installed.first { $0.id == selection } ?? library.installed.first
    }
    private var target: RingAction { model.items[model.selected] }
    private var replacing: Bool { review.map { library.plugin($0.id) != nil } ?? false }

    var body: some View {
        ZStack {
            if let draft {
                WorkflowEditor(initial: draft, library: library, close: { self.draft = nil }, review: { edited = $0; review = $0.manifest })
                    .opacity(review == nil ? 1 : 0).disabled(review != nil).allowsHitTesting(review == nil).accessibilityHidden(review != nil)
            }
            if draft == nil || review != nil { manager }
        }
        .frame(width: 816, height: 508)
        .background(.white).foregroundStyle(Color.ink)
        .alert("无法完成操作", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
    }

    private var manager: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(Color.accent).font(.system(size: 18))
                Text(review != nil ? "确认插件步骤" : "插件管理")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
                if library.running != nil {
                    Button("停止工作流") { library.cancel() }.buttonStyle(.link)
                }
                Button(review != nil ? "返回" : "完成") {
                    if review != nil { review = nil }
                    else { dismiss() }
                }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 22).frame(height: 62)
            Color.line.frame(height: 1)
            if let review { reviewView(review) }
            else {
                HStack(spacing: 0) {
                    sidebar
                    Color.line.frame(width: 1)
                    if let installed = current { details(installed) }
                    else { empty }
                }
            }
        }
        .alert("卸载「\(current?.manifest.name ?? "")」？", isPresented: $removing) {
            Button("取消", role: .cancel) {}
            Button("卸载", role: .destructive) {
                if let current { model.uninstallPlugin(current.id) }
                selection = nil
            }
        } message: { Text("包含此插件的分区会保留位置，标为待配置。") }
        .alert("替换「\(target.displayName)」？", isPresented: Binding(
            get: { assignment != nil }, set: { if !$0 { assignment = nil } }
        ), presenting: assignment) { command in
            Button("取消", role: .cancel) {}
            Button("绑定当前分区") { assign(command) }
        } message: { command in
            Text("将分区绑定到「\(command.name)」，不会立即运行。" + (target.kind == .group ? "原来的子分区会一并移除。" : ""))
        }
    }

    private func createWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "第 1 步 · 选择项目目录，接下来选择 VS Code 或 Cursor"
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            guard let app = try SceneEditor.pickApplication() else { return }
            guard WorkflowExecution.supportsProject(app) else {
                issue = "请选择 VS Code 或 Cursor。其他应用可在新建插件中设置为仅启动。"
                return
            }
            draft = WorkflowDraft.workspace(directory: directory, app: app)
        } catch { issue = error.localizedDescription }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Button { draft = WorkflowDraft() } label: { Label("新建", systemImage: "plus") }
                    .buttonStyle(StudioButton(primary: true))
                Button("导入文件") { importFile() }.buttonStyle(StudioButton())
            }
            Button("＋ 项目工作区", action: createWorkspace).buttonStyle(StudioButton())
                .help("选择目录和编辑器，生成进入工作区、仅打开项目、仅打开终端三个动作")
            if let saved = library.savedDraft {
                HStack {
                    Button("继续草稿") { draft = WorkflowDraft(saved: saved) }.help(saved.manifest.name)
                    Button("删除草稿") { deleteDraft = true }
                }.alert("删除本机草稿「\(saved.manifest.name)」？", isPresented: $deleteDraft) {
                    Button("取消", role: .cancel) {}
                    Button("删除", role: .destructive) { library.deleteDraft() }
                }
            }
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(library.installed) { plugin in
                        let active = plugin.id == current?.id
                        Button { selection = plugin.id } label: {
                            HStack {
                                Circle().fill(plugin.enabled ? Color(hex: 0x16ad78) : Color.secondaryInk.opacity(0.45))
                                    .frame(width: 7, height: 7)
                                Text(verbatim: plugin.manifest.name).fontWeight(.medium).lineLimit(1)
                                Spacer()
                                Text(plugin.enabled ? "启用" : "停用").font(.caption)
                            }
                            .padding(.horizontal, 11).frame(height: 42)
                            .foregroundStyle(active ? Color.accent : Color.ink)
                            .background(active ? Color.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("安装后默认停用。项目和脚本仅限本机，脚本每次运行前需确认。")
                .font(.system(size: 12)).lineSpacing(3).foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 222).background(Color.faint)
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 32)).foregroundStyle(Color.accent)
            Text("把几个动作合成一个分区").font(.system(size: 19, weight: .semibold))
            Text("例如打开下载文件夹，再从同一目录启动终端。\n拖动步骤就能排序，也可导入他人分享的插件。")
                .foregroundStyle(Color.secondaryInk).lineSpacing(4).multilineTextAlignment(.center)
            Button("从示例开始") { draft = WorkflowDraft() }.buttonStyle(StudioButton(primary: true))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func details(_ item: InstalledPlugin) -> some View {
        let plugin = item.manifest
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 13) {
                Text(verbatim: plugin.name).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Spacer()
                Toggle("启用插件", isOn: Binding(get: { item.enabled }, set: { library.setEnabled($0, id: plugin.id) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                Button("编辑") { draft = WorkflowDraft(plugin, installed: item) }.buttonStyle(.link)
                if plugin.localOnly { Text("仅本机").foregroundStyle(Color.secondaryInk) }
                else { Button("导出") { export(plugin) }.buttonStyle(.link) }
                Button("卸载") { removing = true }.buttonStyle(.link).foregroundStyle(.red)
            }
            Text(verbatim: "\(plugin.id)    ·    修订 \(plugin.revision)    ·    \(plugin.commands.count) 个动作")
                .font(.caption).foregroundStyle(Color.secondaryInk).lineLimit(1)
            Text("当前目标   \(model.editingProfile.name)  /  \(model.parent.map { $0.displayName + "  /  " } ?? "")\(target.displayName)")
                .foregroundStyle(Color.secondaryInk).lineLimit(1)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(plugin.slots, id: \.self) { slot in
                        HStack {
                            Image(systemName: "app").foregroundStyle(Color.accent)
                            Text(slot).fontWeight(.medium)
                            Text(item.bindings[slot] ?? "尚未绑定本机应用")
                                .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.secondaryInk)
                            Spacer()
                            Button("选择应用…") { bind(plugin.id, slot) }.buttonStyle(.link)
                        }.padding(.horizontal, 10).frame(height: 35)
                    }
                    ForEach(plugin.commands) { command in card(command, enabled: item.enabled) }
                }
            }
        }.padding(23)
    }

    private func card(_ command: PluginManifest.Command, enabled: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(verbatim: command.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                if let enabled {
                    Button("绑定当前分区") { assignment = command }
                        .buttonStyle(StudioButton(primary: true)).disabled(!enabled)
                } else { Text(command.id).font(.caption).foregroundStyle(Color.secondaryInk) }
            }
            ForEach(Array(command.steps.enumerated()), id: \.offset) { n, step in
                HStack(alignment: .top, spacing: 8) {
                    Text(String(format: "%02d", n+1)).monospacedDigit().foregroundStyle(Color.secondaryInk)
                    Image(systemName: step.icon).frame(width: 20).foregroundStyle(Color.accent)
                    Text(step.title).fixedSize()
                    Text(verbatim: step.kind == .script ? "zsh · 每次确认" :
                            step.value + (step.usesProject ? " · 项目目录" : step.kind == .wait ? " 毫秒" : ""))
                        .foregroundStyle(Color.secondaryInk).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.font(.system(size: 12))
            }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color.faint, in: RoundedRectangle(cornerRadius: 12))
    }

    private func reviewView(_ file: PluginManifest) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(verbatim: "\(file.name)  ·  \(file.id)  ·  修订 \(file.revision)").fontWeight(.semibold)
            Text(edited != nil ? "安装后默认停用，保留当前草稿中的本机绑定。" : replacing ? "此 ID 已安装。替换后将停用并清除旧的本机应用绑定，已移除的动作将标为待配置。" :
                    "请核对以下全部动作和网址。安装后默认停用，不会立即运行。").foregroundStyle(Color.secondaryInk)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let edited {
                        if let project = edited.project { Text(verbatim: "项目目录 · " + project) }
                        ForEach(file.slots, id: \.self) { slot in
                            Text(verbatim: slot + " → " + (edited.bindings[slot] ?? "待选择应用"))
                        }
                    }
                    ForEach(file.commands) { card($0, enabled: nil) }
                }
            }
            HStack {
                Spacer()
                Button("取消") { review = nil }.buttonStyle(StudioButton())
                Button(replacing ? "确认替换" : "安装插件") {
                    do {
                        try model.installPlugin(file, editor: edited)
                        selection = file.id
                        draft = nil
                        review = nil
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: true))
            }
        }.padding(23)
    }

    private func assign(_ command: PluginManifest.Command) {
        guard let current, current.enabled else { return }
        let reference = current.id + "/" + command.id
        do {
            _ = try library.plan(for: reference)
            let updated = RingAction(id: target.id, kind: .plugin, name: command.name, target: reference)
            model.items[model.selected] = target.rebound(to: updated)
            model.page = .wheel
            dismiss()
        } catch { issue = error.localizedDescription }
    }

    private func bind(_ id: String, _ slot: String) {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.canChooseDirectories = false
        picker.allowedContentTypes = [.applicationBundle]
        picker.prompt = "绑定应用"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do { try library.bind(id: id, slot: slot, app: url) }
        catch { issue = error.localizedDescription }
    }

    private func importFile() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.canChooseDirectories = false
        picker.prompt = "预览插件"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do { edited = nil; review = try PluginManifest.read(from: url) }
        catch { issue = error.localizedDescription }
    }

    private func export(_ plugin: PluginManifest) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = plugin.id + ".plugin.json"
        panel.prompt = "导出"
        panel.message = "导出插件定义和网址，不含本机应用路径及启用状态。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try plugin.encoded().write(to: url, options: .atomic) }
        catch { issue = error.localizedDescription }
    }
}

struct PluginSourceEditor: NSViewRepresentable {
    @Binding var source: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroller = NSTextView.scrollableTextView()
        guard let view = scroller.documentView as? NSTextView else { return scroller }
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.string = source
        view.delegate = context.coordinator
        return scroller
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = nsView.documentView as? NSTextView, view.string != source { view.string = source }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PluginSourceEditor
        init(_ parent: PluginSourceEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.source = view.string }
        }
    }
}
