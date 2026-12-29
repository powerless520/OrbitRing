import SwiftUI
import UniformTypeIdentifiers

struct LayoutActionPicker: View {
    @Binding var action: RingAction
    @ObservedObject private var library = LayoutLibrary.shared

    var body: some View {
        let commands = library.commands
        Picker("组合布局", selection: Binding(get: {
            commands.contains { $0.target == action.target } ? action.target : ""
        }, set: { id in
            guard let choice = commands.first(where: { $0.target == id }) else { return }
            var next = action
            if next.name.isEmpty || next.name == commands.first(where: { $0.target == next.target })?.name {
                next.name = choice.name
            }
            next.target = id
            action = next
        })) {
            Text("选择已保存的布局").tag("")
            ForEach(commands) { Text($0.name).tag($0.target) }
        }
        Text("在偏好设置 → 窗口管理中创建和编辑。").font(.caption).foregroundStyle(.secondary)
    }
}

struct LayoutPreferences: View {
    @ObservedObject var plugins: PluginLibrary
    @ObservedObject private var library = LayoutLibrary.shared
    @State private var draft: LayoutGroup?
    @State private var deleting: LayoutGroup?
    @State private var sessionNote = ""

    private func sessionMenu(_ group: LayoutGroup) -> some View {
        Menu("项目窗口") {
            ForEach([ProjectCommand.backEditor, .backTerminal], id: \.rawValue) { command in
                Button("绑定" + command.role + "窗口…") {
                    do {
                        if try ProjectWindows.shared.bind(group, command) {
                            sessionNote = "已绑定" + command.role + " · " + group.name
                        }
                    } catch { sessionNote = LayoutFailure.describe(error) }
                }
            }
            Divider()
            ForEach(ProjectCommand.allCases, id: \.rawValue) { command in
                Button(command.title) { library.run(command.target(group.id)) }
            }
            Divider()
            Button("解除本次绑定") { ProjectWindows.shared.forget(group.id); sessionNote = "已解除本次绑定。" }
        }.fixedSize()
    }
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("保存一组应用的位置，在轮盘中绑定「组合布局」，或搜索布局名称。可用标题区分同一应用的多个窗口。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let draft {
                LayoutForm(group: draft, plugins: plugins, cancel: { self.draft = nil })
            } else {
                ForEach(library.groups) { group in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name).fontWeight(.semibold)
                            Text(group.slots.map(\.name).joined(separator: " · ")).font(.caption)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        if group.workspace != nil { sessionMenu(group) }
                        if group.automatic { Text("启动时定位").font(.caption).foregroundStyle(Color.accent) }
                        Spacer()
                        Button("应用") { library.run(group.id.uuidString) }
                        Button("编辑") { self.draft = group }
                        Button(role: .destructive) { deleting = group } label: { Image(systemName: "trash") }
                    }.disabled(library.busy)
                }
                HStack {
                    Button("＋ 新建布局") { draft = LayoutGroup() }.disabled(library.busy)
                    Button("还原整组窗口") { library.run("undo") }.disabled(library.busy)
                    if library.busy { Button("停止") { library.cancel() } }
                }
                if !sessionNote.isEmpty { Text(sessionNote).font(.caption) }
                if !library.status.isEmpty { Text(library.status).font(.caption).foregroundStyle(.secondary) }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            }
        }
        .confirmationDialog("删除布局？已绑定的轮盘动作需要重新选择。", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { group in
            Button("删除「\(group.name)」", role: .destructive) {
                do { try library.save(group, delete: true) } catch { problem = error.localizedDescription }
            }
        }
    }
}

private struct LayoutForm: View {
    @State var group: LayoutGroup
    @ObservedObject var plugins: PluginLibrary
    let cancel: () -> Void

    private var choices: [(link: LayoutWorkspace, label: String)] {
        var result: [(LayoutWorkspace, String)] = []
        for item in plugins.installed where item.enabled {
            var draft = WorkflowDraft(saved: item)
            for i in item.manifest.commands.indices {
                draft.select(i)
                if let link = LayoutWorkspace(draft) { result.append((link, draft.current.name)) }
            }
        }
        return result
    }

    @ViewBuilder private var workspacePicker: some View {
        let options = choices
        let selected = options.first { $0.link == group.workspace }?.link.reference
        Picker("工作区完成后应用", selection: Binding(get: {
            selected ?? (group.workspace == nil ? "" : "missing")
        }, set: { id in
            let old = group.workspace
            group.workspace = options.first { $0.link.reference == id }?.link
            if let link = group.workspace {
                for i in group.slots.indices where group.slots[i].path == link.editor {
                    let title = group.slots[i].titleRule ?? ""
                    if title.isEmpty || title == old?.projectName { group.slots[i].titleRule = link.projectName }
                }
            }
        })) {
            Text("不关联").tag("")
            ForEach(options, id: \.link.reference) { Text($0.label).tag($0.link.reference) }
            if selected == nil && group.workspace != nil { Text("工作区已变更或停用").tag("missing") }
        }
        if let link = group.workspace {
            Text(link.directory).font(.caption).lineLimit(1).truncationMode(.middle).help(link.directory)
        }
        Text("在插件管理中启用项目工作区后可关联。联动只等待窗口，不重复启动应用。标题填完整名称或独立片段，例如 demo-b。留空时须只有一个普通窗口。")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    @State private var problem = ""
    @State private var screens = LayoutDisplay.all()

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("布局名称，例如开发桌面", text: $group.name).textFieldStyle(.roundedBorder)
            workspacePicker
            ForEach($group.slots) { $slot in
                LayoutSlotRow(slot: $slot, screens: screens) { group.slots.removeAll { $0.id == slot.id } }
            }
            HStack {
                Button("＋ 添加应用…", action: add).disabled(group.slots.count >= 8)
                Button("读取这些窗口的当前位置") {
                    do {
                        screens = LayoutDisplay.all()
                        group = try LayoutLibrary.shared.capture(group)
                        problem = ""
                    } catch { problem = LayoutFailure.describe(error) }
                }.disabled(group.slots.isEmpty)
                Spacer()
                Stepper("等待 \(group.timeout) 秒", value: $group.timeout, in: 2...60)
            }
            Toggle("应用布局时打开尚未运行的应用", isOn: $group.launch)
            Toggle("应用单独启动时也自动定位（只启用这一套）", isOn: $group.automatic)
            Text("仅保存本机应用和位置。读取后请点保存。停止或超时不会关闭已打开的应用。")
                .font(.caption).foregroundStyle(.secondary)
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("取消", action: cancel)
                Button("保存布局") {
                    do { try LayoutLibrary.shared.save(group); cancel() }
                    catch { problem = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = url.resolvingSymlinksInPath().path
            guard group.slots.count < 8, Bundle(url: url)?.bundleIdentifier != Bundle.main.bundleIdentifier,
                  !group.slots.contains(where: { $0.path == path }) else {
                problem = "最多选择 8 个不同的外部应用。"
                continue
            }
            let title = group.workspace.flatMap { $0.editor == path ? $0.projectName : nil }
            group.slots.append(LayoutSlot(path: path, titleRule: title, placement: group.slots.isEmpty ? .left : .right))
        }
    }
}

private struct LayoutSlotRow: View {
    @Binding var slot: LayoutSlot
    let screens: [LayoutDisplay]
    let remove: () -> Void
    @State private var inspection: String?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                GeometryReader { proxy in
                    let rect = slot.valid ? slot.rect(in: CGRect(origin: .zero, size: proxy.size)) : .zero
                    RoundedRectangle(cornerRadius: 4).fill(Color.accent.opacity(0.10))
                    Rectangle().fill(Color.accent.opacity(0.65)).frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }.frame(width: 48, height: 30)
                Text(slot.name).lineLimit(1).help(slot.path)
                Spacer()
                Picker("屏幕", selection: $slot.screen) {
                    Text("所在屏幕").tag("")
                    ForEach(Array(screens.enumerated()), id: \.element.id) { i, screen in
                        Text("\(i + 1) · \(screen.name)").tag(screen.id)
                    }
                    if !slot.screen.isEmpty && !screens.contains(where: { $0.id == slot.screen }) {
                        Text("未连接").tag(slot.screen)
                    }
                }.labelsHidden().frame(width: 162)
                Picker("位置", selection: $slot.placement) {
                    ForEach(LayoutSlot.tiles) { Text($0.title).tag(Optional($0)) }
                    Text("自定义比例").tag(nil as WindowPlacement?)
                }.labelsHidden().frame(width: 123)
                Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain)
            }
            HStack {
                Text("窗口标题").font(.caption)
                TextField("可选，如 demo-b", text: Binding(get: { slot.titleRule ?? "" },
                    set: { slot.titleRule = $0.isEmpty ? nil : $0 })).textFieldStyle(.roundedBorder)
                Button("检查匹配") {
                    do { inspection = try LayoutLibrary.shared.inspect(slot) }
                    catch { inspection = LayoutFailure.describe(error) }
                }
            }
            .alert("窗口匹配", isPresented: Binding(get: { inspection != nil }, set: { if !$0 { inspection = nil } })) {
                Button("好") { inspection = nil }
            } message: { Text(inspection ?? "") }
            if slot.placement == nil {
                HStack {
                    field("左 %", $slot.x)
                    field("上 %", $slot.y)
                    field("宽 %", $slot.width)
                    field("高 %", $slot.height)
                }
            }
        }.padding(9).background(Color.faint, in: RoundedRectangle(cornerRadius: 9))
    }

    private func field(_ label: String, _ value: Binding<Int>) -> some View {
        HStack { Text(label); TextField(label, value: value, format: .number).textFieldStyle(.roundedBorder) }
    }
}
