import SwiftUI
import UniformTypeIdentifiers

struct WorkflowEditor: View {
    @State private var draft: WorkflowDraft
    @ObservedObject var library: PluginLibrary
    let initial: WorkflowDraft
    let close: () -> Void
    let review: (PluginManifest) -> Void
    @State private var source: String?
    @State private var beforeSource = ""
    @State private var issue: String?
    @State private var confirmRemove = false
    @State private var confirmClose = false
    @State private var confirmRestore = false
    @State private var trial = false

    init(initial: WorkflowDraft, library: PluginLibrary, close: @escaping () -> Void, review: @escaping (PluginManifest) -> Void) {
        self.initial = initial
        self.library = library
        self.close = close
        self.review = review
        _draft = State(initialValue: initial)
    }

    var body: some View {
        let problem = source == nil ? draft.problem : nil
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.3.group").foregroundStyle(Color.accent).font(.system(size: 18))
                Text("工作流编辑器").font(.system(size: 18, weight: .bold))
                Text("修订 \(draft.file.revision)").foregroundStyle(Color.secondaryInk)
                Spacer()
                if source != nil {
                    Button("放弃源码修改") { confirmRestore = true }.buttonStyle(.link)
                }
                Button(source == nil ? "编辑 JSON" : "返回表单") { toggleSource() }
                    .buttonStyle(StudioButton()).disabled(problem != nil)
                Button("返回") {
                    if draft.file != initial.file || (source != nil && source != beforeSource) { confirmClose = true }
                    else { close() }
                }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 21).frame(height: 58)
            Color.line.frame(height: 1)
            if source != nil {
                PluginSourceEditor(source: Binding(get: { source ?? "" }, set: { source = $0 }))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line)).padding(15)
            } else {
                HStack(spacing: 0) {
                    sidebar
                    Color.line.frame(width: 1)
                    steps.id(draft.current.id)
                }
            }
            Color.line.frame(height: 1)
            HStack(spacing: 11) {
                if let source {
                    Text("\(source.utf8.count) / 65536 B").foregroundStyle(Color.secondaryInk)
                } else if let problem {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                    Text(problem).foregroundStyle(Color(hex: 0xb9314d)).lineLimit(2)
                } else {
                    Text(verbatim: "\(draft.current.steps.count) 个步骤    ·    等待 \(draft.total) / 5000 毫秒    ·    拖动左侧序号排序")
                        .foregroundStyle(Color.secondaryInk)
                }
                Spacer()
                if source == nil {
                    Button("逐步试运行") { trial = true }.buttonStyle(StudioButton())
                        .disabled(problem != nil || library.running != nil)
                }
                Button("预览步骤") {
                    do {
                        let file = try source.map { try PluginManifest.decode(Data($0.utf8)) } ?? draft.file
                        _ = try file.encoded()
                        review(file)
                    } catch { issue = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: true)).disabled(problem != nil)
            }.font(.system(size: 12)).padding(.horizontal, 20).frame(height: 60)
        }
        .frame(width: 816, height: 508).background(.white)
        .alert("请检查插件", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
        .alert("放弃尚未保存的修改？", isPresented: $confirmClose) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive) { close() }
        }
        .alert("恢复到进入 JSON 前的表单？", isPresented: $confirmRestore) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃源码修改", role: .destructive) { source = nil }
        }
        .alert("删除「\(draft.current.name)」及全部步骤？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("删除动作", role: .destructive) { draft.removeCommand() }
        }
        .sheet(isPresented: $trial) {
            WorkflowTrial(draft: draft, library: library).environment(\.colorScheme, .light)
        }
    }

    private func toggleSource() {
        do {
            if let source {
                try draft.apply(source: source)
                self.source = nil
            } else {
                beforeSource = String(decoding: try draft.file.encoded(), as: UTF8.self)
                source = beforeSource
            }
        } catch { issue = error.localizedDescription }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("插件名称").fontWeight(.medium).foregroundStyle(Color.secondaryInk)
            TextField("插件名称", text: $draft.file.name).textFieldStyle(.roundedBorder)
                .controlSize(.large).accessibilityLabel("插件名称")
            Text("动作    \(draft.file.commands.count) / 12").foregroundStyle(Color.secondaryInk).padding(.top, 8)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(Array(draft.file.commands.enumerated()), id: \.element.id) { i, command in
                            let selected = i == draft.selected
                            Button { draft.select(i) } label: {
                                HStack {
                                    Text(command.name.isEmpty ? "未命名" : command.name).fontWeight(.medium).lineLimit(1)
                                    Spacer()
                                    Text("\(command.steps.count) 步").font(.caption).foregroundStyle(Color.secondaryInk)
                                }.padding(.horizontal, 11).frame(height: 41)
                                    .foregroundStyle(selected ? Color.accent : .ink)
                                    .background(selected ? Color.accent.opacity(0.10) : .white, in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(command.id)
                        }
                    }
                }
                .onChange(of: draft.current.id, initial: true) { _, id in reader.scrollTo(id) }
            }
            Button { draft.addCommand() } label: {
                Label("添加动作", systemImage: "plus").frame(maxWidth: .infinity)
            }.buttonStyle(StudioButton()).disabled(draft.file.commands.count >= 12)
        }.padding(16).frame(width: 204).background(Color.faint)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("动作名称").fontWeight(.semibold)
                TextField("动作名称", text: $draft.current.name).textFieldStyle(.roundedBorder).controlSize(.large)
                    .frame(width: 262).accessibilityLabel("动作名称")
                Spacer()
                Button("删除动作") { confirmRemove = true }.buttonStyle(.link)
                    .disabled(draft.file.commands.count <= 1)
            }
            StepEditor(steps: $draft.current.steps)
        }.padding(.horizontal, 19).padding(.top, 17).padding(.bottom, 10)
    }
}

struct StepEditor: View {
    @Binding var steps: [PluginManifest.Step]
    @State private var session = UUID()
    @State private var highlighted: Int?

    private func newStep(_ kind: PluginManifest.Step.Kind, previous: String = "") -> PluginManifest.Step {
        var step = WorkflowDraft.make(kind, previous: previous)
        if kind == .application {
            let slots = Set(steps.filter { $0.kind == .application }.map(\.value))
            var n = 1
            while slots.contains(step.value) { step.value = "app\(n)"; n += 1 }
        }
        return step
    }

    @discardableResult private func move(_ from: Int, to: Int) -> Bool {
        guard steps.indices.contains(from), steps.indices.contains(to), from != to else { return false }
        var reordered = steps
        let item = reordered.remove(at: from)
        reordered.insert(item, at: to)
        steps = reordered
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollViewReader { reader in
                HStack {
                    Text("执行顺序    \(steps.count) / 8").fontWeight(.semibold)
                    Spacer()
                    Menu {
                        ForEach(PluginManifest.Step.Kind.allCases, id: \.self) { kind in
                            let item = WorkflowDraft.make(kind)
                            Button { if steps.count < 8 { steps.append(newStep(kind)) } } label: {
                                Label(item.title, systemImage: item.icon)
                            }
                        }
                    } label: { Label("添加步骤", systemImage: "plus") }
                    .fixedSize().disabled(steps.count >= 8)
                }
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                            stepRow(index, step: step).id(index)
                        }
                    }
                }
                .onChange(of: steps.count) { old, new in
                    if new > old { reader.scrollTo(new - 1, anchor: .bottom) }
                }
            }
        }
    }

    private func stepRow(_ i: Int, step: PluginManifest.Step) -> some View {
        let token = session.uuidString + "/"
        return HStack(spacing: 10) {
            HStack(spacing: 5) {
                VStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 2) { Circle().frame(width: 3, height: 3); Circle().frame(width: 3, height: 3) }
                    }
                }
                Text(String(format: "%02d", i+1)).fontWeight(.semibold).monospacedDigit()
            }.foregroundStyle(Color.accent).frame(width: 41, height: 32)
                .contentShape(Rectangle()).help("拖到目标行重新排序").draggable(token + String(i))
            Image(systemName: step.icon).frame(width: 18).foregroundStyle(Color.accent)
            Picker("步骤类型", selection: Binding(get: { step.kind }, set: { next in
                guard steps.indices.contains(i), step.kind != next else { return }
                steps[i] = newStep(next, previous: step.value)
            })) {
                ForEach(PluginManifest.Step.Kind.allCases, id: \.self) { kind in
                    Text(WorkflowDraft.make(kind).title).tag(kind)
                }
            }.labelsHidden().frame(width: 134)
            parameter(step, index: i).frame(maxWidth: .infinity, alignment: .leading)
            tool("chevron.up", "上移", enabled: i > 0) { move(i, to: i-1) }
            tool("chevron.down", "下移", enabled: i+1 < steps.count) { move(i, to: i+1) }
            tool("xmark", "删除步骤", enabled: steps.count > 1) {
                if steps.count > 1, steps.indices.contains(i) { steps.remove(at: i) }
            }
        }
        .padding(.horizontal, 12).frame(height: 57)
        .background(highlighted == i ? Color.accent.opacity(0.13) : Color.faint, in: RoundedRectangle(cornerRadius: 11))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard let value = items.first, value.hasPrefix(token), let from = Int(value.dropFirst(token.count)) else { return false }
            return move(from, to: i)
        } isTargeted: { active in
            if active { highlighted = i } else if highlighted == i { highlighted = nil }
        }
    }

    private func tool(_ icon: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 23, height: 27)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).disabled(!enabled)
    }

    @ViewBuilder private func parameter(_ step: PluginManifest.Step, index i: Int) -> some View {
        let value = Binding<String>(get: {
            guard steps.indices.contains(i) else { return "" }
            return steps[i].value
        }, set: { text in
            guard steps.indices.contains(i), steps[i].kind == step.kind else { return }
            steps[i].value = text
        })
        switch step.kind {
        case .folder, .terminal:
            Picker("目录", selection: value) {
                Text("主目录").tag("~")
                Text("桌面").tag("~/Desktop")
                Text("文档").tag("~/Documents")
                Text("下载").tag("~/Downloads")
            }.labelsHidden()
        case .browser: Text("跟随系统默认浏览器").foregroundStyle(Color.secondaryInk)
        case .website:
            TextField("https://", text: value).textFieldStyle(.roundedBorder).accessibilityLabel("HTTPS 网址")
        case .application, .wait:
            let label = step.kind == .wait ? "毫秒" : "应用代号"
            HStack {
                TextField(step.kind == .wait ? "1–3000" : "editor", text: value)
                    .textFieldStyle(.roundedBorder).accessibilityLabel(label)
                Text(label).foregroundStyle(Color.secondaryInk).fixedSize()
            }.help(step.kind == .wait ? "1–3000 毫秒" : "使用小写字母、数字、短横线或下划线，保存后选择本机应用")
        }
    }
}
