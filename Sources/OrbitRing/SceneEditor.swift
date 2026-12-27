import SwiftUI
import UniformTypeIdentifiers

struct SceneEditor: View {
    @ObservedObject var model: AppModel
    private let importing: Bool
    @State private var draft: SavedScene
    @State private var preview: Bool
    @State private var problem: String?
    @State private var trial: WorkflowRunRequest?
    @State private var deliveryReset = false
    @State private var graph = false
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, scene: SavedScene, preview: Bool = false) {
        self.model = model
        self.importing = preview
        _draft = State(initialValue: scene)
        _preview = State(initialValue: preview)
    }

    var body: some View {
        if preview {
            SceneReview(scene: draft, edit: { preview = false }, confirm: save)
        } else {
            editor
        }
    }

    private var trialDraft: WorkflowDraft {
        var copy = WorkflowDraft()
        copy.current.name = draft.recipe.name
        copy.current.steps = draft.recipe.steps
        copy.bindings = draft.bindings
        return copy
    }

    private func save() {
        do {
            if importing { try model.importCopy(.scene(draft)) }
            else { try model.saveScene(draft) }
            dismiss()
        }
        catch { preview = false; problem = error.localizedDescription }
    }

    static func pickApplication() throws -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "绑定应用"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard url.isFileURL, SceneCheck.isApplication(url.path) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "请选择有效的本机应用。"])
        }
        return url.path
    }

    @ViewBuilder private var deliveryOptions: some View {
        HStack {
            Text("文本模板").fontWeight(.semibold)
            Picker("完成后", selection: $draft.delivery) {
                Text("手动复制").tag(SavedScene.Delivery.manual)
                Text("复制到剪贴板").tag(SavedScene.Delivery.clipboard)
                Text("预填末步应用").tag(SavedScene.Delivery.prefill)
            }.frame(width: 210)
            Spacer()
            Text("\(draft.recipe.text.utf16.count) / 4000").foregroundStyle(Color.secondaryInk)
        }
        if draft.delivery == .prefill {
            HStack {
                if let slot = draft.lastAppSlot {
                    Button("选择末步应用…") {
                        do {
                            guard let path = try Self.pickApplication() else { return }
                            draft.bindApplication(path, to: slot)
                        } catch { problem = error.localizedDescription }
                    }
                    Text(draft.bindings[slot].map { URL(fileURLWithPath: $0).lastPathComponent } ?? "尚未绑定")
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 145, alignment: .leading)
                    Text("会新开应用，仅填单行文字，不按回车。请勿填写密码或密钥。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                } else {
                    Text("请将最后一步设为「本机应用」，再选择接收文字的应用。").foregroundStyle(.orange)
                }
            }
        }
    }

    private var editor: some View {
        let editing = model.config.scenes.contains { $0.id == draft.id }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(editing ? "编辑场景" : "新增场景").font(.system(size: 19, weight: .bold))
                Picker("模式", selection: Binding(get: { draft.runMode ?? 0 }, set: { draft.runMode = $0 == 0 ? nil : $0 })) {
                    Text("串行").tag(0)
                    Text("并行").tag(1)
                    Text("混合").tag(2)
                }.frame(width: 135)
                if !importing { Button("流程图") { graph = true } }
                Spacer()
                Text("保存不会运行步骤、复制或预填文本。").foregroundStyle(Color.secondaryInk)
            }
            HStack(spacing: 16) {
                TextField("场景名称", text: $draft.recipe.name).textFieldStyle(.roundedBorder)
                    .controlSize(.large).accessibilityLabel("场景名称")
                Picker("全局快捷键", selection: $draft.shortcut) {
                    Text("未设置").tag(Int?.none)
                    ForEach(1...9, id: \.self) { n in
                        Text("⌃⌥\(n)").tag(Optional(n))
                            .disabled(model.config.scenes.contains { $0.id != draft.id && $0.shortcut == n })
                    }
                }.frame(width: 190)
            }
            StepEditor(steps: $draft.recipe.steps, bindings: $draft.bindings, allowTrial: !importing,
                       trial: { index in
                           let step = draft.recipe.steps[index]
                           if step.isScript {
                               let scene = SavedScene(recipe: SceneRecipe(name: "脚本试运行",
                                   steps: [.init(kind: .script, value: step.value)], text: ""))
                               model.runScene(scene) { problem = $0 }
                           } else { trial = WorkflowRunRequest(only: index) }
                       })
            if !draft.recipe.slots.isEmpty {
                HStack {
                    Toggle(draft.delivery == .prefill ? "优先复用应用（预填末步除外）" : "优先使用已打开的应用", isOn: Binding(get: { draft.reuseApps ?? true },
                                                           set: { draft.reuseApps = $0 }))
                        .help("关闭后会请求 macOS 新开应用实例，部分应用只支持一个实例。")
                    Spacer()
                    Text("点击应用名称即可选择或更换。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                }
            }
            deliveryOptions
            TextEditor(text: $draft.recipe.text).font(.body).padding(6).frame(height: 82)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            HStack {
                if let problem { Text(problem).foregroundStyle(.red).lineLimit(2) }
                else if deliveryReset { Text("末步应用已更改，已切回手动复制。需要预填请重新选择。").foregroundStyle(.orange) }
                else { Text("拖动序号调整顺序，累计等待最多 120 秒。").foregroundStyle(Color.secondaryInk) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存场景", action: save).buttonStyle(StudioButton(primary: true))
            }
        }.padding(22).frame(width: 800, height: 580)
            .sheet(isPresented: $graph) { AutomationGraph(steps: draft.recipe.steps) { draft.recipe.steps = $0 } }
            .sheet(item: $trial) { request in
                WorkflowRunPanel(draft: trialDraft, library: model.plugins, request: request)
            }
            .onChange(of: draft) { old, new in
                problem = nil
                if old.delivery == .prefill, let slot = old.lastAppSlot,
                   slot != new.lastAppSlot || (old.bindings[slot] != nil && old.bindings[slot] != new.bindings[slot]) {
                    deliveryReset = true
                    draft.delivery = .manual
                } else if new.delivery != .manual {
                    deliveryReset = false
                }
            }
    }
}
