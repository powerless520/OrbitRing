import SwiftUI

/// Only preferences the user typed or picked, plus a built-in example. No saved targets.
struct AssistantRequest {
    enum Task: String, CaseIterable {
        case practice = "入门练习", scene = "设计场景", wheel = "设计轮盘", improve = "优化轮盘"
    }

    var task = Task.scene
    var purpose = "通用"
    var notes = ""
    var ask = true
    var tools: Set<String> = []
    static let choices = ["浏览器", "文件夹", "终端", "笔记", "编辑器", "AI 助手"]

    func prompt(trigger: TriggerKey, delay: Double, profile: WheelProfile) throws -> String {
        let selected = Self.choices.filter { tools.contains($0) }.joined(separator: "、")
        var lines = [
            "请用中文帮我使用 OrbitRing 3.1 macOS。我的目标是「\(task.rawValue)」，主要用途是\(purpose)。",
            selected.isEmpty ? "请按用途推荐常用工具。" : "常用工具有\(selected)。",
            "按住\(trigger.title) 约 \(Int((delay * 1000).rounded())) 毫秒可以唤出轮盘，移动选择后松开执行。",
            "无需访问我的电脑、修改文件或索取密码、令牌、本机路径和私人网址。"
        ]
        let detail = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !detail.isEmpty { lines.append(detail) }
        lines.append(ask ? "若支持可点击选项，可以先问一到三个选择题，每次一题。否则请直接按推荐值完成。"
                         : "请直接给出结果，未指定的细节采用推荐值。")
        switch task {
        case .practice:
            lines.append("请给我一个一分钟内能完成的练习，从试用轮盘开始。只需说明操作和预期结果。")
        case .scene:
            lines += [
                "只返回一份 OrbitRingScene v1 JSON，严格沿用示例字段。name 最多 32 字，text 为手动复制的纯文本，最多 4000 字，可留空。",
                "steps 包含 1–32 步，每步仅有 kind 和 value 两个字符串。website 用公开 HTTPS 地址，browser 用空串。",
                "application 用小写字母开头的代号，最多 32 位，仅小写字母、数字、短横线和下划线，我会在本机绑定。",
                "wait 为 1–30000 毫秒的数字字符串，合计不超过 120000，末步不能等待。不要添加命令、路径、热键或授权。"
            ]
        case .wheel, .improve:
            if task == .improve {
                lines.append("当前主分区按顺时针排列为" + profile.actions.map { $0.kind.title }.joined(separator: "、") + "。")
            }
            lines += [
                "只返回一份 OrbitRing v7 跨平台轮盘 JSON，沿用示例结构，每个 id 使用独立 UUID。轮盘名最多 24 字，每层 3–8 个分区，最多两层。",
                "使用 browser、website、folder、terminal、captureClipboard、group 或 unassigned。仅 group 含 children。应用和场景用 unassigned 占位。",
                "website 的 target 为公开 HTTPS 地址。除网址和目录外，target 都留空。"
            ]
        }
        if task != .practice {
            lines.append("folder 和 terminal 仅可使用 ~、~/Desktop、~/Documents、~/Downloads。参考以下示例。")
            let example = task == .scene ? try SceneRecipe.templates[1].encoded()
                : try ProfileArchive.encode(.original(), crossPlatform: true)
            lines.append(String(decoding: example, as: UTF8.self))
        }
        return lines.joined(separator: "\n")
    }
}

struct AssistantView: View {
    @ObservedObject var model: AppModel
    @State private var source = ""
    @State private var message = ""
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 0) {
            builder
                .padding(26).frame(width: 480).frame(maxHeight: .infinity).background(Color.faint)
            Color.line.frame(width: 1)
            VStack(alignment: .leading, spacing: 15) {
                Text("本地草稿与导入预览").font(.system(size: 19, weight: .bold))
                Text("输入中文步骤，例如「\(SceneTools.example)」。也可粘贴 AI 返回的 JSON 或导入链接。")
                    .foregroundStyle(Color.secondaryInk).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $source).font(.system(size: 12, design: .monospaced)).padding(8)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                    .accessibilityLabel("中文步骤、场景、轮盘 JSON 或链接")
                Button("从中文步骤生成场景 · 仅本机") {
                    do {
                        let recipe = try SceneTools.draft(source)
                        model.pendingImport = try PortableImport.preview(String(decoding: recipe.encoded(), as: UTF8.self), config: model.config)
                        message = ""
                    } catch { problem = error.localizedDescription }
                }.buttonStyle(.link).disabled(source.isEmpty)
                HStack {
                    Button("粘贴并预览") {
                        preview(NSPasteboard.general.string(forType: .string) ?? "")
                    }.buttonStyle(StudioButton(primary: true))
                    Button("校验并预览") { preview(source) }.buttonStyle(StudioButton()).disabled(source.isEmpty)
                    Button("清空") { source = ""; message = "" }.buttonStyle(.link)
                }
                HStack {
                    Button("复制导入链接") { copyLink() }.disabled(source.isEmpty)
                    UndoImportButton(model: model)
                    Spacer()
                    Button("导入链接设置") { model.openSettings(.plugins) }
                }.buttonStyle(.link)
                Text(message.isEmpty ? "仅在本机校验。确认前不写入配置，保存不会运行任何步骤。" : message)
                    .foregroundStyle(Color.secondaryInk).font(.caption).frame(minHeight: 30)
            }.padding(26)
        }
        .alert("请检查配置", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private var builder: some View {
        let prompt = try? model.assistant.prompt(trigger: model.config.trigger, delay: model.config.delay, profile: model.editingProfile)
        return VStack(alignment: .leading, spacing: 15) {
            Text("AI 助手").font(.system(size: 19, weight: .bold))
            Picker("目标", selection: $model.assistant.task) {
                ForEach(AssistantRequest.Task.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Picker("主要用途", selection: $model.assistant.purpose) {
                ForEach(["通用", "办公", "学习", "编程", "设计", "AI 协作"], id: \.self) { Text($0).tag($0) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3)) {
                ForEach(AssistantRequest.choices, id: \.self) { tool in
                    Toggle(tool, isOn: Binding(get: { model.assistant.tools.contains(tool) }, set: { on in
                        if on { model.assistant.tools.insert(tool) } else { model.assistant.tools.remove(tool) }
                    }))
                }
            }
            TextField("补充偏好（可选）", text: $model.assistant.notes).textFieldStyle(.roundedBorder)
            Toggle("请 AI 用可点击的选项继续细化", isOn: $model.assistant.ask)
            Text("提示词预览").fontWeight(.semibold)
            ScrollView {
                Text(verbatim: prompt ?? "无法生成示例，请重新选择目标。")
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).lineSpacing(4).padding(12)
            }.background(.white, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("复制提示词") { if let prompt { copy(prompt, "已复制提示词，请粘贴到 AI 对话。") } }
                    .buttonStyle(StudioButton(primary: true)).disabled(prompt == nil)
                Text("不会自动发送。复制前请检查私人信息。").font(.caption).foregroundStyle(Color.secondaryInk)
            }
        }
    }

    private func preview(_ text: String) {
        do {
            guard text.utf8.count <= ProfileArchive.limit else { throw ProfileArchive.Issue.tooLarge }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                problem = "请先复制一份场景、轮盘 JSON 或导入链接。"
                return
            }
            source = text
            model.pendingImport = try PortableImport.preview(text, config: model.config)
            message = ""
        } catch { problem = error.localizedDescription }
    }

    private func copyLink() {
        do {
            let link: String
            switch try PortableImport.preview(source, config: nil) {
            case .wheel(let wheel): link = try PortableImport.link(for: wheel)
            case .scene(let scene): link = try PortableImport.link(for: scene.recipe)
            }
            copy(link, "已复制链接。分享前请检查名称、网址和文本模板。")
        } catch { problem = error.localizedDescription }
    }

    private func copy(_ text: String, _ success: String) {
        NSPasteboard.general.clearContents()
        message = NSPasteboard.general.setString(text, forType: .string) ? success : "无法写入剪贴板。"
    }
}
