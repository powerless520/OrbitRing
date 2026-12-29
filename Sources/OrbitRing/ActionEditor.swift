import SwiftUI
import UniformTypeIdentifiers

struct ActionEditor: View {
    @ObservedObject var model: AppModel
    @State private var confirmRemoval = false

    private var selected: RingAction {
        model.items[model.selected]
    }

    private var binding: Binding<RingAction> {
        let action = selected
        let profile = model.editingID, parent = model.parentID
        // A text field may commit on focus loss after a different wedge has been selected.
        return Binding {
            model.items.first { $0.id == action.id } ?? action
        } set: { value in
            guard profile == model.editingID, parent == model.parentID,
                  let index = model.items.firstIndex(where: { $0.id == action.id }) else { return }
            model.items[index] = value
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(model.parent == nil ? "编辑分区" : "编辑二级分区")
                    .font(.system(size: 19, weight: .bold))
                Text(String(format: "%02d", model.selected + 1))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.accent)
                    .padding(.horizontal, 7).frame(height: 22)
                    .background(Color.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                Spacer()
                HStack(spacing: 0) {
                    historyButton(redo: false)
                    Color.line.frame(width: 1, height: 14)
                    historyButton(redo: true)
                }
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                HStack(spacing: 0) {
                    moveButton(-1, icon: "arrow.counterclockwise", title: "逆时针移动一个分区")
                    Color.line.frame(width: 1, height: 14)
                    moveButton(1, icon: "arrow.clockwise", title: "顺时针移动一个分区")
                }
                .padding(2)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            }
            ActionFields(action: binding, allowGroup: model.parent == nil, recordingChanged: model.pauseForLocalInput,
                         scenes: model.config.scenes, showScenes: { model.page = .scenes },
                         plugins: model.plugins, showPlugins: { model.showsPlugins = true }, endTyping: model.endTyping)
                .id(selected.id)
                .padding(.top, 24)
            Spacer(minLength: 12)
            Color.line.frame(height: 1)
            HStack {
                Button { confirmRemoval = true } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.secondaryInk).frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("移除此分区（最少保留 3 个）")
                .disabled(model.items.count <= Configuration.capacity.lowerBound)
                .alert("移除「\(selected.displayName)」？", isPresented: $confirmRemoval) {
                    Button("取消", role: .cancel) { }
                    Button("移除", role: .destructive) { model.removeAction() }
                } message: { Text(selected.kind == .group ? "将同时移除全部子分区。" : "只会从轮盘中移除这个分区。") }
                Button {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    model.duplicateAction()
                } label: {
                    Image(systemName: "plus.square.on.square")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.secondaryInk).frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制分区")
                .help("复制分区和子分区（⌘D，每层最多 8 个）")
                .disabled(model.items.count >= Configuration.capacity.upperBound)
                Spacer()
                if selected.kind == .unassigned {
                    Text("请先选择本机动作").foregroundStyle(Color.secondaryInk)
                } else if selected.kind == .group {
                    Button { model.enterGroup() } label: {
                        Label("编辑二级轮盘", systemImage: "circle.grid.2x2")
                    }.buttonStyle(StudioButton(primary: true))
                } else if selected.kind == .keyPress || selected.kind.isPaste {
                    Text("在目标应用中唤出轮盘使用")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                } else if selected.kind == .window {
                    Button { model.preview() } label: {
                        Label("试用布局", systemImage: "macwindow")
                    }.buttonStyle(StudioButton()).help("预览目标区域，不移动真实窗口。")
                } else {
                    Button {
                        if selected.kind == .browser {
                            model.runBrowser(selected, command: selected.browserCommand ?? (model.parent == nil ? .newTab : .activate))
                        } else { model.run(selected) }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 11))
                            Text("运行此动作")
                        }
                    }.buttonStyle(StudioButton())
                        .disabled(selected.validationMessage != nil)
                }
            }
            .padding(.top, 17)
        }
    }

    private func historyButton(redo: Bool) -> some View {
        let title = redo ? "重做分区编辑 (⇧⌘Z)" : "撤销分区编辑 (⌘Z)"
        let enabled = redo ? model.canRedoEdit : model.canUndoEdit
        return Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.restoreEdit(redo: redo)
        } label: {
            Image(systemName: redo ? "arrow.uturn.forward" : "arrow.uturn.backward")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondaryInk)
                .frame(width: 31, height: 25).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
        .disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }

    private func moveButton(_ offset: Int, icon: String, title: String) -> some View {
        Button { model.reorder(by: offset) } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondaryInk)
                .frame(width: 31, height: 25).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct ActionFields: View {
    @Binding var action: RingAction
    let allowGroup: Bool
    let recordingChanged: (Bool) -> Void
    let scenes: [SavedScene]
    let showScenes: () -> Void
    let plugins: PluginLibrary
    let showPlugins: () -> Void
    let endTyping: () -> Void
    @FocusState private var focused: Field?
    @State private var choosingKind = false
    @State private var choosingIcon = false
    @State private var replaceWith: ActionKind?
    enum Field { case name, target }

    var body: some View {
        VStack(alignment: .leading, spacing: action.kind == .window ? 14 : 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    fieldTitle("动作类型")
                    Spacer()
                    if allowGroup && action.kind != .group && action.kind != .unassigned {
                        Button(action.hasBuiltInMenu ? "自定义二级菜单" : "添加二级菜单") {
                            focused = nil
                            action = action.addingMenu()
                        }
                        .buttonStyle(.link).font(.system(size: 12))
                        .help("保留当前松键动作，再编辑子分区。可按 ⌘Z 撤销。")
                    }
                }
                Button { choosingKind = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: action.kind.symbol)
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accent)
                            .frame(width: 21)
                        Text(action.kind.title).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.secondaryInk)
                    }
                    .inputFrame()
                }
                .buttonStyle(.plain)
                .popover(isPresented: $choosingKind, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(ActionKind.allCases.filter { $0 != .unassigned && (allowGroup || $0 != .group) }) { kind in
                                Button {
                                    choosingKind = false
                                    if action.kind != kind {
                                        focused = nil
                                        if action.kind == .group {
                                            replaceWith = kind
                                        } else {
                                            let browser = kind.usesBrowser && action.kind.usesBrowser ? action.browserID : nil
                                            action = action.rebound(to: RingAction(id: action.id, kind: kind, browserID: browser))
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: kind.symbol).frame(width: 22)
                                        Text(kind.title)
                                        Spacer()
                                        if kind == action.kind { Image(systemName: "checkmark") }
                                    }
                                    .foregroundStyle(action.kind == kind ? Color.accent : Color.ink)
                                    .padding(.horizontal, 10)
                                    .frame(width: 222, height: 33).contentShape(Rectangle())
                                }.buttonStyle(OptionStyle())
                            }
                        }
                    }.frame(width: 230, height: 342)
                    .padding(7)
                    .background(Color.white)
                }
                .alert(item: $replaceWith) { kind in
                    Alert(title: Text("移除当前二级轮盘？"), message: Text("改为「\(kind.title)」会同时移除全部子分区。"),
                          primaryButton: .destructive(Text("更换动作")) { action = action.rebound(to: RingAction(id: action.id, kind: kind)) },
                          secondaryButton: .cancel(Text("取消")))
                }
                if allowGroup && action.kind == .captureClipboard && action.hasBuiltInMenu {
                    Button("将屏幕取色加入截图菜单") {
                        focused = nil
                        action = action.addingMenu(includeColor: true)
                    }.buttonStyle(.link)
                }
                if action.kind == .group {
                    menuOptions
                } else if action.kind == .search {
                    Picker("搜索范围", selection: Binding(get: { action.searchScope ?? .all }, set: {
                        action.searchScope = $0 == .all ? nil : $0
                    })) {
                        ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
                    }.controlSize(.small)
                    if allowGroup && action.hasBuiltInMenu {
                        Text("松键搜索全部，停留后向外划选分类。")
                            .font(.caption).foregroundStyle(Color.secondaryInk)
                    }
                } else if action.kind == .captureClipboard && !allowGroup {
                    Picker("截图操作", selection: Binding(get: { action.captureCommand ?? .copy }, set: { command in
                        var item = action
                        let old = item.captureCommand ?? .copy
                        if item.name.isEmpty || item.name == old.title || item.name == "选区截图" { item.name = command.title }
                        if item.symbol.isEmpty || item.symbol == old.symbol { item.symbol = command.symbol }
                        item.captureCommand = command
                        action = item
                    })) {
                        ForEach(CaptureCommand.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.controlSize(.small)
                } else if !action.kind.needsTarget && ![.browser, .keyPress, .window].contains(action.kind) {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if action.kind == .layoutRef {
                LayoutActionPicker(action: $action)
            } else if action.kind == .scriptRef {
                ScriptActionPicker(action: $action)
            } else if action.kind == .scene {
                ScenePicker(action: $action, scenes: scenes, manage: showScenes)
            } else if action.kind == .plugin {
                PluginPicker(action: $action, library: plugins, manage: showPlugins)
            } else if action.kind == .window {
                WindowPicker(action: $action)
            } else if action.kind == .keyPress {
                ChordField(action: $action, recordingChanged: recordingChanged)
            } else if action.kind == .browser {
                VStack(alignment: .leading, spacing: 7) {
                    fieldTitle("浏览器")
                    BrowserPicker(action: $action)
                    Picker(allowGroup ? "松开时" : "浏览器操作", selection: Binding(get: {
                        action.browserCommand ?? (allowGroup ? .newTab : .activate)
                    }, set: { command in
                        var item = action
                        let old = item.browserCommand ?? (allowGroup ? .newTab : .activate)
                        if !allowGroup {
                            if item.name == old.title { item.name = command.title }
                            if item.symbol == old.symbol { item.symbol = command.symbol }
                        }
                        item.browserCommand = allowGroup && command == .newTab ? nil : command
                        action = item
                    })) {
                        ForEach(BrowserWheel.Command.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.controlSize(.small)
                }
            } else if action.kind.needsTarget {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        fieldTitle(targetTitle)
                        if action.kind == .terminal {
                            Spacer()
                            TerminalPicker(overrideID: $action.terminalID)
                                .frame(width: 176).controlSize(.small)
                        } else if action.kind == .website {
                            Spacer()
                            BrowserPicker(action: $action, compact: true)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField(action.kind.placeholder, text: $action.target)
                            .textFieldStyle(.plain)
                            .focused($focused, equals: .target)
                            .lineLimit(1)
                        if [.folder, .application, .terminal].contains(action.kind) {
                            Button("选择…") { chooseTarget() }
                                .buttonStyle(.plain).foregroundStyle(Color.accent)
                        }
                    }.inputFrame(focused == .target)
                    if let message = action.validationMessage {
                        Text(message)
                            .font(.system(size: 11)).foregroundStyle(Color(hex: 0xc24831))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    fieldTitle("显示名称")
                    Spacer()
                    if action.kind == .window {
                        Button { choosingIcon = true } label: {
                            HStack(spacing: 5) {
                                SectorIconView(action: action, size: 13, tint: .accent)
                                Text("更改图标")
                            }
                        }.buttonStyle(.link).font(.system(size: 12))
                            .popover(isPresented: $choosingIcon) { SectorIconPicker(action: $action).frame(width: 290).padding(14) }
                    }
                }
                HStack {
                    TextField(action.displayName, text: $action.name)
                        .font(.system(size: 14))
                        .textFieldStyle(.plain)
                        .lineLimit(1)
                        .focused($focused, equals: .name)
                    if !action.name.isEmpty {
                        Button { action.name = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryInk.opacity(0.6))
                        }.buttonStyle(.plain).help("使用自动名称")
                    }
                }.inputFrame(focused == .name)
            }
            if action.kind != .window { SectorIconPicker(action: $action).id(action.kind) }
        }
        .onChange(of: focused) { _, _ in endTyping() }
    }

    private var menuOptions: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("松键动作", selection: Binding<UUID?>(get: { action.primaryAction?.id }, set: { id in
                var updated = action
                updated.primaryID = id
                if id == nil { updated.submenuDisabled = nil }
                action = updated
            })) {
                Text("无，仅展开菜单").tag(UUID?.none)
                ForEach(action.children ?? []) { child in
                    if child.kind != .unassigned {
                        Text(child.displayName).tag(Optional(child.id))
                    }
                }
            }
            Toggle("停留展开二级菜单", isOn: Binding(get: { action.hasSubmenu }, set: { enabled in
                action.submenuDisabled = enabled ? nil : true
            }))
            .disabled(action.primaryAction == nil)
            .help("选择松键动作后可以关闭菜单，已配置的子分区会保留。")
        }
        .controlSize(.small)
    }

    private var hint: String {
        switch action.kind {
        case .captureClipboard: return "直接松键截图到剪贴板，停留可选贴图、识字、翻译或直接标注。"
        case .color: return allowGroup ? "松键按偏好格式复制颜色，停留可选 HEX、RGB、HSL 或最近颜色。" : "按偏好设置中的默认格式复制颜色。"
        case .colorHex, .colorRGB, .colorHSL: return "在屏幕上点选颜色后复制指定格式，Esc 取消。"
        case .recentColors: return "查看本次运行取过的颜色，点击即可复制。"
        case .clipboard: return allowGroup ? "松键打开历史，停留可选纯文本粘贴或智能粘贴。" : "打开剪贴板历史。"
        case .pastePlain, .pasteSmart: return "仅向唤出轮盘的窗口粘贴，需要辅助功能权限。"
        case .clipboardHistory: return "打开剪贴板历史，选择文字重新复制。需在效率工具中开启。"
        case .favorites: return "打开本机收藏的文件、文件夹、应用和网址。"
        case .textTools: return "打开手动输入面板。在效率工具中可另行启用选中文字后的专属轮盘。"
        case .unassigned: return "原平台的目标无法直接使用。请从上方选择动作并重新绑定，本分区不会自动执行。"
        case .recentFiles: return "查看最近使用的文稿、图片等文件，可一键收藏。"
        case .screenshot: return "框选后将 PNG 保存到桌面，点右下角的缩略图可标注。"
        default: return "在访达中打开废纸篓。"
        }
    }

    private var targetTitle: String {
        switch action.kind {
        case .folder: return "文件夹路径"
        case .application: return "应用路径"
        case .terminal: return "工作目录"
        case .website: return "网址"
        default: return "快捷指令名称"
        }
    }

    private func chooseTarget() {
        let picker = NSOpenPanel()
        let app = action.kind == .application
        picker.canChooseDirectories = !app
        picker.canChooseFiles = app
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.treatsFilePackagesAsDirectories = false
        if app {
            picker.allowedContentTypes = [.applicationBundle]
            picker.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        picker.prompt = "选择"
        if picker.runModal() == .OK, let url = picker.url {
            action.target = url.path
        }
    }
}

struct OptionStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Self.Configuration) -> some View {
        configuration.label
            .background(hovering ? Color.faint : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovering = $0 }
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

func fieldTitle(_ text: String) -> some View {
    Text(text).foregroundStyle(Color(hex: 0x515168)).font(.system(size: 13, weight: .medium))
}

extension View {
    func inputFrame(_ active: Bool = false) -> some View {
        self.padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 39)
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Color.accent : Color(hex: 0xdbdce7),
                                                             lineWidth: active ? 1.5 : 1))
            .contentShape(Rectangle())
    }
}

private struct ScriptActionPicker: View {
    @Binding var action: RingAction
    @ObservedObject private var shelf = ScriptShelf.shared

    var body: some View {
        let scripts = shelf.items.filter(\.enabled)
        Picker("本机脚本", selection: Binding(get: {
            scripts.first { $0.id.uuidString == action.target }?.id.uuidString ?? ""
        }, set: { id in
            guard let item = scripts.first(where: { $0.id.uuidString == id }) else { return }
            var next = action
            if next.name.isEmpty || next.name == shelf.find(next.target)?.name { next.name = item.name }
            next.target = id
            action = next
        })) {
            Text(scripts.isEmpty ? "请在脚本库启用脚本" : "请选择脚本").tag("")
            ForEach(scripts) { Text($0.name).tag($0.id.uuidString) }
        }
        Text("每次运行前需确认。导出方案时不会分享脚本。").font(.caption).foregroundStyle(Color.secondaryInk)
    }
}
