import SwiftUI
import UniformTypeIdentifiers

struct SectorIconPicker: View {
    @Binding var action: RingAction
    @State private var choosingCustom = false
    @State private var targeted = false
    @State private var importing = false
    @State private var issue: String?
    @State private var missing = false
    @State private var job: Task<Void, Never>?
    @ObservedObject private var cache = SectorIconCache.shared

    private let symbols = [
        "camera.viewfinder", "folder", "terminal", "safari", "doc.on.clipboard", "tray.and.arrow.down",
        "app", "globe", "square.stack.3d.up", "trash", "house", "star",
        "bolt", "paperplane", "music.note", "pencil", "message", "gearshape"
    ]

    private var mode: SectorIconMode { choosingCustom ? .custom : action.effectiveIconMode }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldTitle("图标模式")
                Spacer()
                if action.iconMode != nil || !action.symbol.isEmpty || action.customIconID != nil || choosingCustom {
                    Button("恢复默认") {
                        choosingCustom = false
                        action.resetIcon()
                    }.buttonStyle(.link).font(.system(size: 12))
                }
            }
            HStack(spacing: 2) {
                ForEach(SectorIconMode.allCases, id: \.self) { choice in
                    let active = choice == mode
                    let disabled = choice == .native && !action.supportsNativeIcon
                    Button {
                        choosingCustom = choice == .custom && action.customIconID == nil
                        if !choosingCustom { action.iconMode = choice }
                    } label: {
                        Text(choice.title).font(.system(size: 13, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? Color.accent : Color.secondaryInk)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(active ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .shadow(color: active ? Color.ink.opacity(0.08) : .clear, radius: 2, y: 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
                    .help(disabled ? "此动作没有关联应用。可在「自定义」里从应用提取图标。" : choice.title + "图标")
                    .accessibilityLabel(choice.title + "图标")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(3).background(Color(hex: 0xeeeef6), in: RoundedRectangle(cornerRadius: 9))

            if mode == .minimal {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 6) {
                    ForEach(symbols, id: \.self) { symbol in
                        let chosen = action.displaySymbol == symbol
                        Button { action.useMinimalIcon(symbol) } label: {
                            Image(systemName: symbol).font(.system(size: 16))
                                .foregroundStyle(chosen ? Color.accent : Color(hex: 0x52536a))
                                .frame(maxWidth: .infinity).frame(height: 31)
                                .background(chosen ? Color.accent.opacity(0.10) : Color.faint,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    if chosen { RoundedRectangle(cornerRadius: 8).stroke(Color.accent, lineWidth: 1.5) }
                                }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(symbol)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            } else {
                imagePanel
            }
        }
        .disabled(importing)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard !importing, urls.count == 1, let url = urls.first else { return false }
            importIcon(url)
            return true
        } isTargeted: { targeted = $0 }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 10).stroke(Color.accent, style: StrokeStyle(lineWidth: 2, dash: [4]))
                    .allowsHitTesting(false)
            }
        }
        .onDisappear { job?.cancel() }
        .alert("无法导入图标", isPresented: Binding(get: { issue != nil }, set: { _ in issue = nil })) {
            Button("好") { issue = nil }
        } message: { Text(issue ?? "") }
    }

    private var imagePanel: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(.white).frame(width: 60, height: 60)
                if importing {
                    ProgressView().controlSize(.small)
                } else if choosingCustom {
                    Image(systemName: "photo.badge.plus").font(.system(size: 23)).foregroundStyle(Color.accent)
                } else {
                    SectorIconView(action: action, size: 36, tint: Color.secondaryInk)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if mode == .native {
                    Text(nativeTitle).fontWeight(.semibold).lineLimit(1)
                    Text(action.iconSource == nil ? "先选择目标，图标会自动更新。" :
                         missing ? "图标不可用，已显示极简图标。" : "图标随目标更新，保留原色。")
                        .foregroundStyle(Color.secondaryInk).font(.system(size: 11)).lineLimit(2)
                    if let source = action.iconSource {
                        Button("刷新图标") { cache.refresh(source) }.buttonStyle(.link).foregroundStyle(Color.accent)
                    }
                } else {
                    Text(choosingCustom ? "拖入 PNG、ICNS 或 .app" : missing ? "图片不可用，已使用极简图标" : "本机自定义图标")
                        .fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.82)
                    Text("只更换图标，不改变分区动作。")
                        .foregroundStyle(Color.secondaryInk).font(.system(size: 11))
                    HStack(spacing: 14) {
                        Button(choosingCustom ? "选择文件…" : "替换…") { chooseFile() }
                            .buttonStyle(.link).foregroundStyle(Color.accent)
                        if action.customIconID != nil {
                            Button("移除") {
                                var next = action
                                next.customIconID = nil
                                next.iconMode = nil
                                action = next
                            }.buttonStyle(.link).foregroundStyle(.red)
                        }
                    }
                }
            }.font(.system(size: 12))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13).frame(maxWidth: .infinity).frame(height: 99)
        .background(Color.faint, in: RoundedRectangle(cornerRadius: 11))
        .task(id: action.iconSource) { await checkAvailability() }
        .onChange(of: cache.revision) { _, _ in Task { await checkAvailability() } }
    }

    private var nativeTitle: String {
        if action.kind.usesBrowser {
            return action.browserID == nil ? "系统默认浏览器" : "跟随所选浏览器"
        }
        switch action.kind {
        case .application: return "跟随所选应用"
        case .folder: return "跟随文件夹"
        default: return "系统原生图标"
        }
    }

    private func checkAvailability() async {
        guard let source = action.iconSource else { missing = true; return }
        let image = await cache.image(source)
        if !Task.isCancelled && source == action.iconSource { missing = image == nil }
    }

    private func chooseFile() {
        let picker = NSOpenPanel()
        picker.title = "选择图标或应用"
        picker.message = "支持 PNG、ICNS（不超过 8 MB）和 Mac 应用。只保存图标缩略图。"
        picker.allowedContentTypes = [.png, .icns, .applicationBundle]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.treatsFilePackagesAsDirectories = false
        picker.prompt = "使用图标"
        if picker.runModal() == .OK, let url = picker.url { importIcon(url) }
    }

    private func importIcon(_ url: URL) {
        guard !importing else { return }
        importing = true
        let original = action
        let library = SectorIconLibrary.standard
        job = Task { @MainActor in
            defer { importing = false; job = nil }
            do {
                let id = try await Task.detached(priority: .userInitiated) { try library.store(url) }.value
                guard !Task.isCancelled, action == original else {
                    Task.detached(priority: .utility) { library.remove(id) }
                    return
                }
                action.useCustomIcon(id)
                choosingCustom = false
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
