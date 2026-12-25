import SwiftUI

struct SceneEditor: View {
    @ObservedObject var model: AppModel
    private let importing: Bool
    @State private var draft: SavedScene
    @State private var preview: Bool
    @State private var problem: String?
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

    private func save() {
        do {
            if importing { try model.importCopy(.scene(draft)) }
            else { try model.saveScene(draft) }
            dismiss()
        }
        catch { preview = false; problem = error.localizedDescription }
    }

    private var editor: some View {
        let editing = model.config.scenes.contains { $0.id == draft.id }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(editing ? "编辑场景" : "新增场景").font(.system(size: 19, weight: .bold))
                Spacer()
                Text("保存不会运行步骤或复制文本。").foregroundStyle(Color.secondaryInk)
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
            StepEditor(steps: $draft.recipe.steps)
            if !draft.recipe.slots.isEmpty {
                HStack {
                    Toggle("优先使用已打开的应用", isOn: Binding(get: { draft.reuseApps ?? true },
                                                           set: { draft.reuseApps = $0 }))
                        .help("关闭后会请求 macOS 新开应用实例，部分应用只支持一个实例。")
                    Spacer()
                    Text("相同代号共用一个应用，保存后在场景详情绑定。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                }
            }
            HStack {
                Text("文本模板").fontWeight(.semibold)
                Toggle("运行完成后替换剪贴板内容", isOn: Binding(get: { draft.copyText ?? false },
                                                        set: { draft.copyText = $0 }))
                    .disabled(draft.recipe.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                Text("\(draft.recipe.text.utf16.count) / 4000").foregroundStyle(Color.secondaryInk)
            }
            TextEditor(text: $draft.recipe.text).font(.body).padding(6).frame(height: 82)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            HStack {
                if let problem { Text(problem).foregroundStyle(.red).lineLimit(2) }
                else { Text("拖动序号调整顺序，累计等待最多 5 秒。").foregroundStyle(Color.secondaryInk) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存场景", action: save).buttonStyle(StudioButton(primary: true))
            }
        }.padding(22).frame(width: 720, height: 560)
            .onChange(of: draft) { _, _ in problem = nil }
    }
}
