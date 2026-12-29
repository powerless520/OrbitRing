import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @ObservedObject var model: AppModel
    @State private var editingName = false
    @State private var creating = false
    @State private var name = ""
    @State private var preset: Preset = .copy
    @State private var confirmDelete = false
    @State private var choosingApp = false
    @State private var error: String?
    @State private var exportOptions = false
    @State private var candidates: [AppRule] = []

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("我的轮盘").font(.system(size: 19, weight: .bold))
                    Spacer()
                    Button { editName(new: true) } label: {
                        Label("新建", systemImage: "plus")
                    }.buttonStyle(StudioButton(primary: true))
                }
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(model.config.profiles) { profile in
                            row(profile)
                        }
                    }.padding(2)
                }
                HStack {
                    Button { importLayout() } label: {
                        Label("导入方案", systemImage: "square.and.arrow.down")
                    }
                    Spacer()
                    Button { exportOptions = true } label: {
                        Label("导出方案", systemImage: "square.and.arrow.up")
                    }
                    .confirmationDialog("选择导出格式", isPresented: $exportOptions, titleVisibility: .visible) {
                        Button("跨平台 · macOS 与 Windows") { exportLayout(portable: true) }
                        Button("macOS 完整方案") { exportLayout(portable: false) }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("跨平台格式保留分区、网址和通用动作。专用程序、快捷键与非通用目录会转为待配置。")
                    }
                }.buttonStyle(StudioButton())
                HStack {
                    Button("粘贴并预览") {
                        do {
                            let text = NSPasteboard.general.string(forType: .string) ?? ""
                            model.pendingImport = try PortableImport.preview(text, config: model.config)
                        } catch { self.error = error.localizedDescription }
                    }.help("粘贴场景、跨平台轮盘 JSON 或 orbitring:// 导入链接")
                    Spacer()
                    Button("复制导入链接") {
                        do {
                            let link = try PortableImport.link(for: model.editingProfile)
                            NSPasteboard.general.clearContents()
                            if NSPasteboard.general.setString(link, forType: .string) {
                                model.showToast("已复制跨平台轮盘链接，请勿分享敏感网址。")
                            } else { error = "无法写入剪贴板，请稍后重试。" }
                        } catch { self.error = error.localizedDescription }
                    }.help("链接会保留网址和名称，请勿分享敏感内容")
                }.buttonStyle(.link)
                HStack {
                    Button("导入场景包…") { scenePack(exporting: false) }
                    Spacer()
                    Button("导出场景包…") { scenePack(exporting: true) }
                }.buttonStyle(.link)
                UndoImportButton(model: model)
                Button("用 AI 助手设计轮盘") {
                    model.assistant.task = .wheel
                    model.page = .assistant
                }.buttonStyle(.link)
                Text("选择要编辑的方案。未设置应用规则时，跨应用操作使用默认轮盘。")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryInk).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24).frame(width: 306).background(Color(hex: 0xf7f7fc))
            Color.line.frame(width: 1)
            VStack(alignment: .leading, spacing: 19) {
                summary
                Color.line.frame(height: 1)
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("应用规则").font(.system(size: 17, weight: .semibold))
                        Text("切换到指定应用时，使用专属轮盘或暂停快捷键。")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                    }
                    Spacer()
                    Button {
                        candidates = runningApps()
                        choosingApp = true
                    } label: {
                        Label("添加应用", systemImage: "plus")
                    }.buttonStyle(StudioButton())
                        .popover(isPresented: $choosingApp) { appPicker }
                }
                if model.config.rules.isEmpty {
                    VStack(spacing: 11) {
                        Image(systemName: "macwindow.on.rectangle")
                            .font(.system(size: 32, weight: .light)).foregroundStyle(Color.accent)
                        Text("所有应用都在使用默认轮盘").fontWeight(.medium)
                        Text("例如，为代码编辑器绑定开发工具，或在游戏中停用轮盘。")
                            .foregroundStyle(Color.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.faint, in: RoundedRectangle(cornerRadius: 15))
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.config.rules) { rule in
                                ruleRow(rule)
                                Color.line.frame(height: 1)
                            }
                        }
                    }
                }
            }.padding(28)
        }
        .sheet(isPresented: $editingName) { nameEditor }
        .alert("删除「\(model.editingProfile.name)」？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.deleteProfile() }
        } message: { Text("绑定它的应用将改用默认轮盘。") }
        .alert("无法完成操作", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func scenePack(exporting: Bool) {
        do {
            let before = model.config
            let data: Data
            if exporting {
                data = try ScenePack.export(model.editingProfile, config: before, plugins: model.plugins.installed)
            } else {
                let open = NSOpenPanel()
                open.allowedContentTypes = [.json]
                open.prompt = "预览场景包"
                guard open.runModal() == .OK, let url = open.url else { return }
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true, (info.fileSize ?? 0) <= ScenePack.limit else { throw ScenePack.Issue() }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                data = try file.read(upToCount: ScenePack.limit + 1) ?? Data()
            }
            var context = before
            if exporting { context.profiles = []; context.scenes = [] }
            let draft = try ScenePack.preview(data, config: context, installed: exporting ? [] : model.plugins.installed)
            let alert = NSAlert()
            alert.messageText = exporting ? "导出场景包 · 请检查名称和内网网址" : "导入场景包 · 新建独立副本"
            alert.informativeText = exporting ?
                "包含轮盘引用的可移植场景和工作流，项目只保留步骤。跳过本机脚本、绑定、文本模板和含查询或片段的网址，相关分区可能变为待配置。" :
                "不会自动运行或替换默认轮盘。请在「我的场景」绑定应用，项目工作流需在「插件管理」重新绑定并启用。导入后可整体撤销。"
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 470, height: 300))
            scroll.hasVerticalScroller = true
            let view = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
            view.autoresizingMask = [.width]
            view.isVerticallyResizable = true
            view.textContainer?.widthTracksTextView = true
            view.font = .systemFont(ofSize: 13)
            view.isEditable = false
            view.string = draft.summary
            scroll.documentView = view
            alert.accessoryView = scroll
            if !exporting {
                alert.showsSuppressionButton = true
                alert.suppressionButton?.title = "同时应用包内主题到全部轮盘"
                alert.suppressionButton?.state = .off
            }
            alert.addButton(withTitle: exporting ? "选择保存位置…" : "导入副本")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if exporting {
                let save = NSSavePanel()
                save.allowedContentTypes = [.json]
                save.nameFieldStringValue = "OrbitRing-pack.json"
                guard save.runModal() == .OK, let url = save.url else { return }
                try data.write(to: url, options: .atomic)
                model.showToast("场景包已导出")
            } else {
                try model.importPack(draft, before: before, applyTheme: alert.suppressionButton?.state == .on)
                model.showToast("已导入轮盘与 \(draft.scenes.count) 个场景，可撤销")
            }
        } catch { self.error = error.localizedDescription }
    }

    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "预览方案"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { model.pendingImport = .wheel(try ProfileArchive.read(from: url, existing: model.config.profiles)) }
        catch { self.error = error.localizedDescription }
    }

    private func exportLayout(portable: Bool) {
        let current = model.editingProfile
        do {
            let data = try ProfileArchive.encode(current, crossPlatform: portable)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            let safe = current.name.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
            panel.nameFieldStringValue = portable ? "OrbitRing-\(safe)-portable.json" : "OrbitRing-\(safe).json"
            panel.prompt = "导出"
            panel.message = portable ? "只导出通用动作，不含自定义图片。分享前请检查名称和网址。" :
                "自定义图片仅保存在本机。请检查动作路径、网址和快捷指令名称。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
        } catch { self.error = error.localizedDescription }
    }

    private func row(_ profile: WheelProfile) -> some View {
        let selected = profile.id == model.editingID
        return Button { model.edit(profile.id) } label: {
            HStack(spacing: 11) {
                Image(systemName: "circle.grid.2x2").font(.system(size: 18))
                Text(profile.name).lineLimit(1).fontWeight(.medium)
                Spacer()
                if !profile.pending.isEmpty {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Color(hex: 0xd48927)).help("有待配置的分区")
                }
                if profile.id == model.config.defaultID {
                    Text("默认").font(.caption).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.white.opacity(0.8), in: Capsule())
                }
            }.padding(.horizontal, 14).frame(height: 48)
                .foregroundStyle(selected ? Color.accent : Color.ink)
                .background(selected ? Color.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var summary: some View {
        let profile = model.editingProfile
        let preferred = profile.id == model.config.defaultID
        return HStack(spacing: 27) {
            MiniWheel(config: model.config, theme: model.config.look.theme, items: profile.actions, size: 160)
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text(profile.name).font(.system(size: 21, weight: .bold)).lineLimit(1)
                    Button { editName(new: false) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.plain).help("重命名")
                    Spacer()
                    if !preferred {
                        Button { confirmDelete = true } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain).help("删除方案")
                    }
                }
                HStack {
                    Text("\(profile.actions.count) 个分区  ·  \(profile.actions.filter { $0.kind == .group }.count) 个二级轮盘")
                        .foregroundStyle(Color.secondaryInk)
                    if !profile.pending.isEmpty {
                        Button("定位待配置（\(profile.pending.count)）") { model.locatePending() }
                            .buttonStyle(.link)
                    }
                }
                HStack {
                    Button("编辑分区") { model.page = .wheel }.buttonStyle(StudioButton(primary: true))
                    if !preferred {
                        Button("设为默认") { model.chooseDefault(profile.id) }.buttonStyle(StudioButton())
                    }
                    Button("试用") { model.preview() }.buttonStyle(StudioButton())
                }
            }
        }
    }

    private func editName(new: Bool) {
        creating = new
        name = new ? "" : model.editingProfile.name
        preset = .eight
        editingName = true
    }

    private var nameEditor: some View {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = ProfileArchive.fits(value, limit: ProfileArchive.nameLimit)
        let duplicate = model.config.profiles.contains {
            (creating || $0.id != model.editingID) && ProfileArchive.sameName($0.name, value)
        }
        return VStack(alignment: .leading, spacing: 18) {
            Text(creating ? "新建轮盘" : "重命名轮盘").font(.system(size: 19, weight: .bold))
            TextField("轮盘名称", text: $name).textFieldStyle(.plain).inputFrame()
            if creating {
                Picker("起始布局", selection: $preset) {
                    ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            if duplicate || !valid {
                Text(duplicate ? "此名称已被使用" : "请输入有效的方案名，最多 24 个字符。组合表情可能占多个字符。").foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { editingName = false }.keyboardShortcut(.cancelAction)
                Button(creating ? "新建" : "保存") {
                    if creating { model.addProfile(name: value, preset: preset) }
                    else {
                        let index = model.profileIndex
                        model.config.profiles[index].name = value
                    }
                    editingName = false
                }.keyboardShortcut(.defaultAction)
                    .disabled(value.isEmpty || duplicate || !valid)
            }
        }.padding(25).frame(width: 380)
    }

    private func ruleRow(_ rule: AppRule) -> some View {
        HStack(spacing: 13) {
            appIcon(rule)
            Text(rule.name).lineLimit(1)
            Spacer()
            Picker("", selection: Binding<UUID?>(get: { rule.profileID }, set: { target in
                model.chooseRule(AppRule(id: rule.id, name: rule.name, profileID: target))
            })) {
                ForEach(model.config.profiles) { Text($0.name).tag(Optional($0.id)) }
                Divider()
                Text("在此应用中停用").tag(nil as UUID?)
            }.labelsHidden().frame(width: 185)
            Button { model.chooseRule(for: rule.id, name: rule.name, mode: .inherit) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryInk)
            }.buttonStyle(.plain).help("移除规则")
        }.padding(.vertical, 10).padding(.trailing, 3)
    }

    private func appIcon(_ rule: AppRule) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.id)
        let image = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()
        return Image(nsImage: image).resizable().frame(width: 26, height: 26)
    }

    private func runningApps() -> [AppRule] {
        var known = Set(model.config.rules.map(\.id))
        return NSWorkspace.shared.runningApplications.compactMap { app -> AppRule? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, known.insert(id).inserted else { return nil }
            return AppRule(id: id, name: app.localizedName ?? id, profileID: model.editingID)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var appPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("绑定到「\(model.editingProfile.name)」").fontWeight(.semibold).lineLimit(1)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(candidates) { app in
                        Button {
                            model.chooseRule(app)
                            choosingApp = false
                        } label: {
                            HStack {
                                appIcon(app)
                                Text(app.name).lineLimit(1)
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(height: min(250, CGFloat(candidates.count) * 34))
            Divider()
            Button("从访达选择其他应用…") {
                choosingApp = false
                DispatchQueue.main.async { chooseApp() }
            }.buttonStyle(.link)
        }.padding(14).frame(width: 260)
    }

    private func chooseApp() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else {
            error = "请选择其他有效的 macOS 应用。"
            return
        }
        if model.config.rules.contains(where: { $0.id == id }) {
            error = "该应用已添加，请直接修改列表中的规则。"
            return
        }
        model.chooseRule(AppRule(id: id, name: url.deletingPathExtension().lastPathComponent, profileID: model.editingID))
    }
}

struct ImportReview: View {
    let profile: WheelProfile
    let confirm: () throws -> Void
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    @State private var browsers = BrowserCatalog()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("导入「\(profile.name)」").font(.system(size: 19, weight: .bold)).lineLimit(2)
            Text("请核对目标地址、组合键和快捷指令。导入会新增独立方案，不会执行动作、绑定应用或替换默认轮盘。")
                .foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            let missing = profile.pending.count
            if missing > 0 {
                Label("\(missing) 个分区需重新配置，已保留原位置。", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Color(hex: 0xa65210))
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(profile.actions) { action in
                        row(action)
                        ForEach(action.children ?? []) { child in row(child).padding(.leading, 25) }
                    }
                }.padding(12)
            }.frame(height: 270).background(Color.faint, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("导入新方案") {
                    do { try confirm() } catch { problem = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: true))
            }
            if let problem { Text(problem).foregroundStyle(.red) }
        }.padding(24).frame(width: 480)
            .onAppear { browsers = .discover() }
    }

    private func row(_ item: RingAction) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: item.kind.symbol).foregroundStyle(Color.accent).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName).fontWeight(.medium)
                Text(item.kind.title).font(.caption).foregroundStyle(Color.secondaryInk)
                if item.kind == .window, let placement = item.placement {
                    Label(placement.title, systemImage: placement.symbol).foregroundStyle(Color.accent)
                }
                if item.kind == .keyPress, let chord = item.chord {
                    Text(chord.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accent)
                }
                if item.kind.usesBrowser {
                    if let id = item.browserID {
                        if let app = browsers.browser(id: id) {
                            Text("\(app.name) · \(id)").font(.caption)
                        } else {
                            Text("本机未安装 · \(id)").font(.caption).foregroundStyle(Color.orange)
                        }
                    } else { Text(browsers.systemDescription).font(.caption) }
                }
                if !item.target.isEmpty {
                    Text(verbatim: item.target).font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
        }
    }
}
