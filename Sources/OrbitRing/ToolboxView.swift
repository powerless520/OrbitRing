import SwiftUI
import Combine

struct ToolboxView: View {
    @ObservedObject var store: Toolbox
    @ObservedObject var history: ClipboardHistory
    @State private var options = false

    @MainActor init(store: Toolbox) {
        self.store = store
        self.history = store.clipboard
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Keep the sidebar's ideal height from pushing the studio toolbar
            // up when help text wraps or the window is short.
            GeometryReader { space in
                ScrollView {
                    sidebar.padding(24)
                        .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
                }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(width: 270).background(Color(hex: 0xf7f7fc))
            Color.line.frame(width: 1)
            Group {
                if store.showingText {
                    TextWorkbench(store: store)
                } else {
                    ToolBrowser(store: store, section: $store.section)
                }
            }.padding(.horizontal, 27).padding(.vertical, 24)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("效率工具").font(.system(size: 20, weight: .bold)).frame(height: 35)
            VStack(spacing: 5) {
                sectionButton("划词工具", icon: "text.cursor", selected: store.showingText,
                              badge: store.automaticSelection ? "已开启" : nil) {
                    store.showingText = true
                }
                ForEach(ToolSection.allCases) { tab in
                    sectionButton(tab.title, icon: tab.icon, selected: !store.showingText && store.section == tab,
                                  badge: badge(for: tab)) {
                        store.section = tab
                        store.showingText = false
                    }
                }
            }
            Text(store.showingText ? "启用划词轮盘后，在其他应用选中文字再按住触发键。也可直接在右侧输入。" :
                 "在「轮盘方案」中新建「日常效率」，或给现有分区指定这些动作。")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Color.line.frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                ClipboardRecordingToggle(history: history)
                Button("图片记录、排除应用与取色…") { options = true }
                    .buttonStyle(.link).foregroundStyle(Color.accent)
                    .popover(isPresented: $options) { ClipboardOptions(history: history) }
                Text("仅保留本次会话的记录。关闭即清空，不影响系统剪贴板。")
                    .font(.system(size: 12)).lineSpacing(3).foregroundStyle(Color.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Color.line.frame(height: 1)
            LoginSettings(store: store)
        }
    }

    private func badge(for tab: ToolSection) -> String? {
        switch tab {
        case .favorites: return String(store.favorites.urls.count)
        case .clipboard: return history.enabled ? String(history.buffer.items.count) : nil
        case .recent: return store.recent.isEmpty ? nil : String(store.recent.count)
        }
    }

    private func sectionButton(_ title: String, icon: String, selected: Bool, badge: String?,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 20)
                Text(title).font(.system(size: 14, weight: .medium))
                Spacer(minLength: 4)
                if let badge {
                    Text(badge).font(.system(size: 12, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 8).frame(height: 21).background(.white.opacity(0.8), in: Capsule())
                }
            }
            .foregroundStyle(selected ? Color.accent : Color.ink)
            .padding(.horizontal, 13).frame(height: 44)
            .background(selected ? Color.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ToolBrowser: View {
    @ObservedObject var store: Toolbox
    @ObservedObject var history: ClipboardHistory
    @Binding var section: ToolSection
    let arrows: AnyPublisher<Int, Never>
    let dismissPanel: (() -> Void)?
    let manage: (() -> Void)?
    @State private var search = ""
    @State private var selection: String?
    @State private var showURL = false
    @State private var link = ""
    @State private var confirmClear = false
    @State private var filter: ClipKind?
    @State private var pinsOnly = false
    @State private var feedback: String?
    @FocusState private var focused: Bool

    @MainActor init(store: Toolbox, section: Binding<ToolSection>,
                    arrows: AnyPublisher<Int, Never> = Empty().eraseToAnyPublisher(),
                    dismissPanel: (() -> Void)? = nil, manage: (() -> Void)? = nil) {
        self.store = store
        self.arrows = arrows
        self._section = section
        self.history = store.clipboard
        self.dismissPanel = dismissPanel
        self.manage = manage
    }

    private var quick: Bool { dismissPanel != nil }
    private var rows: [ToolEntry] {
        let entries: [ToolEntry]
        switch section {
        case .clipboard:
            entries = history.buffer.items.filter { clip in
                (!pinsOnly || clip.pinned) && (filter == nil || (filter == .text ? clip.image == nil : clip.kind == filter))
            }.map(ToolEntry.clip)
        case .favorites: entries = store.favorites.urls.map(ToolEntry.file)
        case .recent: entries = store.recent.map(ToolEntry.file)
        }
        return entries.filter { $0.matches(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if quick { quickHeader } else { header }
            if section == .clipboard, let reason = history.restriction {
                Text(reason).foregroundStyle(Color(hex: 0xa25714)).font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if section == .clipboard && history.enabled {
                HStack {
                    Picker("类型", selection: $filter) {
                        Text("全部").tag(ClipKind?.none)
                        ForEach(ClipKind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
                    Toggle("置顶", isOn: $pinsOnly).toggleStyle(.button).controlSize(.small)
                }
                .onChange(of: filter) { _, _ in selection = nil }
                .onChange(of: pinsOnly) { _, _ in selection = nil }
            }
            if section != .clipboard || history.enabled { searchField }
            results
            HStack {
                if let feedback {
                    Label(feedback, systemImage: "checkmark.circle.fill").foregroundStyle(Color.accent)
                } else if quick {
                    Text("↑ ↓ 选择    ↩ 确认    Esc 关闭").foregroundStyle(Color.secondaryInk)
                } else {
                    Text(footer).foregroundStyle(Color.secondaryInk)
                }
                Spacer()
                if let manage {
                    Button("管理工具") { manage() }.buttonStyle(.link)
                } else if section == .recent {
                    Button("刷新") { store.refreshRecent() }.buttonStyle(.link).disabled(store.loading)
                }
            }.font(.system(size: 12))
        }
        .onAppear { prepare() }
        .onReceive(arrows) { move($0) }
        .onChange(of: section) { previous, _ in
            if previous == .recent { store.cancelQuery() }
            prepare()
        }
        .onChange(of: search) { _, _ in selection = nil; feedback = nil }
        .onChange(of: history.enabled) { _, _ in search = ""; selection = nil }
        .onDisappear { if section == .recent { store.cancelQuery() } }
        .sheet(isPresented: $showURL) { linkEditor }
        .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private var header: some View {
        HStack {
            Text(section.title).font(.system(size: 20, weight: .bold))
            Spacer()
            switch section {
            case .favorites:
                Button { link = ""; showURL = true } label: {
                    Label("添加网址", systemImage: "link")
                }.buttonStyle(StudioButton())
                Button { store.chooseFiles() } label: {
                    Label("收藏文件或目录", systemImage: "plus")
                }.buttonStyle(StudioButton(primary: true))
            case .recent:
                if store.loading { ProgressView().controlSize(.small) }
            case .clipboard:
                if history.enabled {
                    Button("清空历史") { confirmClear = true }
                        .buttonStyle(StudioButton()).disabled(history.buffer.items.isEmpty)
                        .alert("清空 Vekori 的全部记录？", isPresented: $confirmClear) {
                            Button("取消", role: .cancel) {}
                            Button("清空", role: .destructive) { history.clear(); search = "" }
                        } message: { Text("系统剪贴板不受影响。") }
                }
            }
        }.frame(height: 35)
    }

    private var quickHeader: some View {
        HStack(spacing: 13) {
            OrbitMark().frame(width: 23, height: 23)
            Picker("效率工具", selection: $section) {
                ForEach(ToolSection.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Button { dismissPanel?() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryInk).font(.system(size: 17))
            }.buttonStyle(.plain).accessibilityLabel("关闭")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.secondaryInk)
            TextField("搜索\(section.title)", text: $search)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit {
                    if let entry = rows.first(where: { $0.id == selection }) ?? rows.first { activate(entry) }
                }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Color.secondaryInk)
            }
        }.inputFrame(focused)
    }

    private var results: some View {
        let entries = rows
        return ZStack {
            if entries.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(entries) { entry in
                                ToolRow(entry: entry, selected: entry.id == (selection ?? entries.first?.id),
                                        isFavorite: isFavorite(entry), section: section, quick: quick,
                                        activate: { activate(entry) },
                                        toggleFavorite: { toggleFavorite(entry) },
                                        remove: { remove(entry) },
                                        pin: {
                                            switch entry {
                                            case .file(let url): store.pin(url)
                                            case .clip(let clip): history.togglePin(clip.id)
                                            }
                                        })
                                .id(entry.id)
                            }
                        }.padding(6)
                    }
                    .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.faint, in: RoundedRectangle(cornerRadius: 13))
        .dropDestination(for: URL.self) { urls, _ in
            guard section == .favorites else { return false }
            return store.collect(urls)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            if section == .recent && store.loading {
                ProgressView()
                Text("正在获取最近文件…").foregroundStyle(Color.secondaryInk)
            } else {
                Image(systemName: search.isEmpty ? section.icon : "magnifyingglass")
                    .font(.system(size: 31, weight: .light)).foregroundStyle(Color.accent)
                    .frame(width: 67, height: 67).background(Color.accent.opacity(0.075), in: Circle())
                Text(emptyTitle).font(.system(size: 15, weight: .semibold))
                Text(emptyDetail).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                    .lineSpacing(3).multilineTextAlignment(.center).frame(maxWidth: 320)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12)
    }

    private var emptyTitle: String {
        if !search.isEmpty { return "没有匹配结果" }
        switch section {
        case .favorites: return "把常用项目放在这里"
        case .recent: return "暂无最近文件"
        case .clipboard: return history.enabled ? "暂无匹配的记录" : "剪贴板历史未开启"
        }
    }

    private var emptyDetail: String {
        if !search.isEmpty { return "试试其他关键词，或清空搜索框。" }
        switch section {
        case .favorites: return quick ? "拖入文件、文件夹或应用。网址可在管理工具中添加。" : "拖入文件、文件夹或应用，也可以点击上方按钮添加网址。"
        case .recent: return store.recentError ?? "仅显示最近 30 天在桌面、文稿和下载目录中使用过的 Spotlight 索引文件。"
        case .clipboard:
            if !history.enabled { return quick ? "前往管理工具，开启记录剪贴板历史。" : "开启左侧的「记录剪贴板历史」后，将在内存中保留新复制的纯文本。" }
            return "复制新内容或切换筛选。图片记录需在管理工具中单独开启。"
        }
    }

    private var footer: String {
        switch section {
        case .favorites: return "支持拖入文件、文件夹与应用  ·  \(store.favorites.urls.count) / \(FavoriteList.limit)"
        case .recent: return "近 30 天 · 桌面、文稿、下载 · 最多 30 项"
        case .clipboard: return "最多 20 条，文字限 16 KiB，图片限 16 MiB。关闭历史即清空。"
        }
    }

    private var linkEditor: some View {
        let validated = RingAction(kind: .website, target: link).websiteURL
        return VStack(alignment: .leading, spacing: 16) {
            Text("收藏网址").font(.system(size: 18, weight: .bold))
            TextField("https://example.com", text: $link).textFieldStyle(.plain).inputFrame()
            Text("仅支持完整的 HTTP 或 HTTPS 网址。").font(.caption).foregroundStyle(Color.secondaryInk)
            HStack {
                Spacer()
                Button("取消") { showURL = false }.keyboardShortcut(.cancelAction)
                Button("添加") {
                    guard let url = validated else { return }
                    showURL = false
                    store.collect([url])
                }.keyboardShortcut(.defaultAction).disabled(validated == nil)
            }
        }.padding(25).frame(width: 420)
    }

    private func prepare() {
        selection = nil
        search = ""
        feedback = nil
        if section == .recent { store.refreshRecent() }
        if quick { DispatchQueue.main.async { focused = true } }
    }

    private func move(_ delta: Int) {
        let values = rows
        guard !values.isEmpty else { return }
        let current = values.firstIndex { $0.id == selection } ?? 0
        selection = values[(current + delta + values.count) % values.count].id
    }

    private func activate(_ item: ToolEntry) {
        switch item {
        case .clip(let clip):
            if history.copy(clip) {
                feedback = "已复制到系统剪贴板"
                dismissPanel?()
            } else { store.error = "无法复制这条记录。" }
        case .file(let url): store.open(url) { dismissPanel?() }
        }
    }

    private func isFavorite(_ item: ToolEntry) -> Bool {
        if case .file(let url) = item { return store.favorites.urls.contains(url) }
        return false
    }
    private func toggleFavorite(_ item: ToolEntry) {
        guard case .file(let url) = item else { return }
        if store.favorites.urls.contains(url) { store.remove(url) }
        else { store.collect([url]) }
    }
    private func remove(_ item: ToolEntry) {
        selection = nil
        feedback = nil
        switch item {
        case .clip(let clip): history.remove(clip.id)
        case .file(let url): store.remove(url)
        }
    }
}

private struct ToolRow: View {
    let entry: ToolEntry
    let selected: Bool
    let isFavorite: Bool
    let section: ToolSection
    let quick: Bool
    let activate: () -> Void
    let toggleFavorite: () -> Void
    let remove: () -> Void
    let pin: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: activate) {
                HStack(spacing: 11) {
                    icon.frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: entry.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(verbatim: entry.detail).foregroundStyle(Color.secondaryInk)
                            .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Text(entry.button).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accent)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if section == .recent {
                Button(action: toggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .foregroundStyle(isFavorite ? Color.accent : Color.secondaryInk)
                }.buttonStyle(.plain).help(isFavorite ? "取消收藏" : "收藏")
            } else if case .clip(let clip) = entry {
                if let color = ClipColor(clip.trimmed) {
                    Button(clip.trimmed.hasPrefix("#") ? "RGB" : "HEX") {
                        _ = NSPasteboard.general.writeText(clip.trimmed.hasPrefix("#") ? color.rgb : color.hex)
                    }.buttonStyle(.link).help("转换颜色并复制")
                } else if clip.kind == .link, let url = URL(string: clip.trimmed) {
                    Button("打开") { NSWorkspace.shared.open(url) }.buttonStyle(.link)
                } else if clip.kind == .path {
                    Button("定位") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (clip.trimmed as NSString).expandingTildeInPath)])
                    }.buttonStyle(.link)
                }
                Button(action: pin) { Image(systemName: clip.pinned ? "pin.fill" : "pin") }
                    .buttonStyle(.plain).help(clip.pinned ? "取消置顶" : "置顶")
                if !quick {
                    Button(action: remove) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).help("删除此条记录")
                }
            } else if !quick {
                if section == .favorites {
                    Button(action: pin) {
                        Image(systemName: "arrow.up.to.line").foregroundStyle(Color.secondaryInk)
                    }.buttonStyle(.plain).help("移到最前")
                }
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryInk)
                }.buttonStyle(.plain).help(section == .favorites ? "移出收藏，不删除原文件" : "删除此条记录")
            }
        }
        .padding(.horizontal, 13).frame(height: quick ? 53 : 59)
        .background(selected || hovered ? Color.accent.opacity(0.085) : Color.white, in: RoundedRectangle(cornerRadius: 9))
        .onHover { hovered = $0 }
    }

    @ViewBuilder private var icon: some View {
        switch entry {
        case .clip(let clip):
            if let image = clip.image {
                Image(decorative: image.thumbnail, scale: 1).resizable().scaledToFit().frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else if let color = ClipColor(clip.trimmed) {
                RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: color.swatch)).frame(width: 29, height: 29)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
            } else {
                Image(systemName: clip.kind == .link ? "link" : clip.kind == .path ? "folder" : "text.alignleft")
                    .foregroundStyle(Color.accent).font(.system(size: 17))
                    .frame(width: 32, height: 32).background(Color.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        case .file(let url):
            if url.isFileURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                    .frame(width: 31, height: 31)
            } else {
                Image(systemName: "globe").foregroundStyle(Color.accent).font(.system(size: 22))
            }
        }
    }
}

struct ClipboardRecordingToggle: View {
    @ObservedObject var history: ClipboardHistory
    @State private var consent = false

    var body: some View {
        SettingsToggle("记录剪贴板历史", isOn: Binding(get: { history.enabled }, set: { active in
            if active { consent = true } else { history.setEnabled(false) }
        }))
        .alert("开启剪贴板历史？", isPresented: $consent) {
            Button("取消", role: .cancel) {}
            Button("开启") { history.setEnabled(true) }
        } message: {
            Text("从开启后开始，最多在内存中保留 20 条文字或已启用的图片。标记为保密或临时的内容会被跳过，未标记的敏感文字仍可能被记录。关闭功能、休眠或退出应用会清空记录。")
        }
    }
}

struct LoginSettings: View {
    @ObservedObject var store: Toolbox

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsToggle("登录时启动", isOn: Binding(get: {
                store.loginStatus == .enabled || store.loginStatus == .requiresApproval
            }, set: store.setLogin))
            if store.loginStatus == .requiresApproval {
                Button("等待系统批准，前往登录项…") { store.openLoginSettings() }
                    .buttonStyle(.link).font(.system(size: 12))
            } else {
                Text("登录 Mac 后从菜单栏使用。").font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
            }
        }
        .alert("登录项未更新", isPresented: Binding(get: { store.loginError != nil }, set: { _ in store.loginError = nil })) {
            Button("好") { store.loginError = nil }
        } message: { Text(store.loginError ?? "") }
        .onAppear { store.refreshLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshLogin()
        }
    }
}
