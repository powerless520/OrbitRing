import SwiftUI
import ApplicationServices
#if canImport(Translation)
import Translation
#endif

struct SelectionWheelToggle: View {
    @ObservedObject var store: Toolbox
    @State private var showConsent = false

    var body: some View {
        Toggle("启用划词轮盘", isOn: Binding(get: { store.automaticSelection }, set: { value in
            if value { showConsent = true } else { store.setAutomaticSelection(false) }
        })).labelsHidden().toggleStyle(.switch).controlSize(.small)
        .alert("启用划词轮盘？", isPresented: $showConsent) {
            Button("取消", role: .cancel) {}
            Button("启用") {
                store.setAutomaticSelection(true)
                if !AXIsProcessTrusted() { SelectionReader.requestPermission() }
            }
        } message: {
            Text("需要辅助功能权限。只在你唤出轮盘时读取其他应用中选中的文字，最多 64 KB。不会模拟复制。使用网页服务前仍需点击对应按钮。")
        }
    }
}

struct TextWorkbench: View {
    @ObservedObject var store: Toolbox
    let close: (() -> Void)?
    let changedTranslation: (Bool) -> Void
    @State private var source: String
    @State private var operation: TextOperation
    @State private var compact = false
    @State private var unit = EpochUnit.auto
    @State private var search = SearchProvider.google
    @State private var language = TranslationLanguage.simplifiedChinese
    @State private var translating = false
    @State private var translation = ""
    @State private var copied = false
    @State private var trusted = false
    @State private var externalError: String?
    @FocusState private var inputFocused: Bool

    init(store: Toolbox, request: TextRequest = .manual, close: (() -> Void)? = nil,
         changedTranslation: @escaping (Bool) -> Void = { _ in }) {
        self.store = store
        self.close = close
        self.changedTranslation = changedTranslation
        _source = State(initialValue: request.source)
        _operation = State(initialValue: request.operation)
        #if DEBUG
        if request == .manual && close == nil && CommandLine.arguments.contains("--render-ui") {
            _source = State(initialValue: TextOperation.json.sample)
        }
        #endif
    }

    private var panel: Bool { close != nil }
    private var external: Bool { operation == .search || operation == .translate }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(spacing: 6) {
                ForEach(TextOperation.allCases) { op in
                    let selected = operation == op
                    Button { operation = op } label: {
                        VStack(spacing: 5) {
                            Image(systemName: op.icon).font(.system(size: 17, weight: .medium)).frame(height: 21)
                            Text(op.title).font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(selected ? Color.accent : Color.secondaryInk)
                        .frame(maxWidth: .infinity).frame(height: 59)
                        .background(selected ? Color.accent.opacity(0.10) : Color.faint,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            if selected { RoundedRectangle(cornerRadius: 10).stroke(Color.accent, lineWidth: 1.25) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(op.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            input
            if external { externalTools } else { localTools }
            if !panel {
                HStack {
                    if store.automaticSelection && !trusted {
                        Button("前往辅助功能授权…") { SelectionReader.requestPermission() }.buttonStyle(.link)
                    } else {
                        Text(store.automaticSelection ? "唤出时读取选区，无选区时保留普通轮盘。" : "手动输入无需授权。自动读取选区默认关闭。")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                    }
                    Spacer()
                    Button {
                        inputFocused = false
                        store.previewText? { next in operation = next }
                    } label: {
                        Label("试用划词轮盘", systemImage: "cursorarrow.motionlines")
                    }.buttonStyle(StudioButton(primary: true))
                }
            }
        }
        .onAppear {
            trusted = AXIsProcessTrusted()
            if panel && source.isEmpty { DispatchQueue.main.async { inputFocused = true } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            source = ""
            close?()
        }
        .onChange(of: source) { _, _ in resetFeedback() }
        .onChange(of: operation) { _, _ in resetFeedback() }
        .onChange(of: compact) { _, _ in copied = false }
        .onChange(of: unit) { _, _ in copied = false }
        .onChange(of: translating) { _, active in changedTranslation(active) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("划词工具").font(.system(size: 20, weight: .bold))
            Spacer()
            if let close {
                Text("仅供预览，不会改写原文").font(.caption).foregroundStyle(Color.secondaryInk)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.secondaryInk)
                }.buttonStyle(.plain).accessibilityLabel("关闭")
            } else {
                fieldTitle("选中文字时使用划词轮盘")
                SelectionWheelToggle(store: store)
            }
        }.frame(height: 33)
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                fieldTitle("原文")
                Text("\(source.utf8.count) B").font(.caption.monospacedDigit()).foregroundStyle(Color.secondaryInk)
                Spacer()
                if operation == .timestamp {
                    Button("现在") {
                        source = String(Int64(Date().timeIntervalSince1970 * 1000))
                        unit = .milliseconds
                    }.buttonStyle(.link)
                }
                Button("示例") { source = operation.sample; unit = .auto }.buttonStyle(.link)
                Button("清空") { source = ""; inputFocused = true }.buttonStyle(.link).disabled(source.isEmpty)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $source)
                    .focused($inputFocused).font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden).disableAutocorrection(true)
                    .padding(.horizontal, 7).padding(.vertical, 10)
                if source.isEmpty {
                    Text("输入或粘贴文字，也可以点击「示例」")
                        .foregroundStyle(Color.secondaryInk.opacity(0.73)).padding(12)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: panel ? 100 : 113)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(inputFocused ? Color.accent : Color.line))
        }
    }

    private var localTools: some View {
        let result = Result { try TextProcessor.convert(source, operation: operation, compact: compact, unit: unit) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                fieldTitle("转换结果")
                if operation == .json {
                    Picker("JSON 格式", selection: $compact) {
                        Text("格式化").tag(false)
                        Text("压缩").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 125)
                } else if operation == .timestamp {
                    Picker("输入单位", selection: $unit) {
                        ForEach(EpochUnit.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 165)
                }
                Spacer()
                Button {
                    if case let .success(output) = result { copy(output) }
                } label: {
                    Label(copied ? "已复制" : "复制结果", systemImage: copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(.link).disabled((try? result.get()) == nil)
            }.frame(height: 24)
            ScrollView {
                Group {
                    switch result {
                    case .success(let output):
                        Text(verbatim: output).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            .foregroundStyle(Color.ink).lineSpacing(3)
                    case .failure(let error):
                        Text(error.localizedDescription)
                            .foregroundStyle(source.isEmpty ? Color.secondaryInk : Color(hex: 0xad4627))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(13)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.faint, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var externalTools: some View {
        let isSearch = operation == .search
        let provider = isSearch ? search.rawValue : "Google 翻译"
        let destination = Result { try isSearch ? search.link(for: source) : language.link(for: source) }
        return VStack(alignment: .leading, spacing: 13) {
            if !isSearch {
                systemTranslation
            }
            HStack {
                if isSearch {
                    fieldTitle("搜索引擎")
                    Picker("搜索引擎", selection: $search) {
                        ForEach(SearchProvider.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 134)
                } else {
                    fieldTitle("网页翻译目标")
                    Picker("目标语言", selection: $language) {
                        ForEach(TranslationLanguage.allCases) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 124)
                }
                Spacer()
                Button {
                    if case let .success(url) = destination {
                        if NSWorkspace.shared.open(url) { close?() }
                        else { externalError = "无法打开浏览器，请检查系统默认浏览器。" }
                    }
                } label: {
                    Label(isSearch ? "用 \(provider) 搜索" : "打开 Google 翻译",
                          systemImage: "arrow.up.right.square")
                }.buttonStyle(StudioButton(primary: true)).disabled((try? destination.get()) == nil)
            }
            if let externalError {
                Text(externalError).foregroundStyle(.red)
            } else if case let .failure(error) = destination, !source.isEmpty {
                Text(error.localizedDescription).foregroundStyle(Color(hex: 0xad4627))
            } else {
                Text("点击网页按钮后，原文将通过浏览器发送给 \(provider)，并可能保留在浏览记录中。请勿提交敏感信息。")
                    .foregroundStyle(Color.secondaryInk).font(.system(size: 12)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.faint, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var systemTranslation: some View {
        #if canImport(Translation) && compiler(>=6.0)
        if #available(macOS 14.4, *) {
            HStack {
                Button { translating = true } label: {
                    Label("使用系统翻译", systemImage: "character.bubble")
                }
                .buttonStyle(StudioButton())
                .disabled((try? TextProcessor.validate(source)) == nil)
                .translationPresentation(isPresented: $translating, text: source) { result in
                    translation = result
                    copied = false
                }
                if !translation.isEmpty {
                    Text(verbatim: translation).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    Button(copied ? "已复制" : "复制译文") { copy(translation) }.buttonStyle(.link)
                } else {
                    Text("由 macOS 处理，可在系统面板选择语言。")
                        .foregroundStyle(Color.secondaryInk).font(.caption)
                }
            }
            Divider()
        }
        #endif
    }

    private func resetFeedback() {
        copied = false
        externalError = nil
        translating = false
        translation = ""
    }

    private func copy(_ result: String) {
        let item = NSPasteboardItem()
        item.setString(result, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.writeObjects([item])
    }
}
