import SwiftUI

struct PreferencesEditor: View {
    @ObservedObject var model: AppModel
    @AppStorage(TerminalApp.followFinderKey) private var followFinder = true
    @AppStorage(TerminalApp.openHomeKey) private var openHome = false
    @AppStorage(PortableImport.enabledKey) private var acceptLinks = false
    @State private var confirmRestore = false

    @AppStorage(WindowGuide.previewKey) private var windowPreview = true
    @AppStorage(ScreenshotPreview.timeoutKey) private var seconds = 8
    @AppStorage(CaptureOptions.system) private var systemCapture = false
    @AppStorage(CaptureOptions.single) private var singleDisplay = false
    @AppStorage(CaptureOptions.cursor) private var captureCursor = false
    @AppStorage(CaptureOptions.delay) private var captureDelay = 0
    @State private var recordingCapture = false
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let matches = SettingsCategory.matches(query)
        let current = matches.contains(model.settingsCategory) ? model.settingsCategory : matches.first
        HStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.secondaryInk)
                    TextField("搜索设置", text: $query)
                        .textFieldStyle(.plain).focused($searching)
                        .onSubmit { if let current { choose(current) } }
                        .onExitCommand { query = ""; searching = false }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("清除搜索")
                    }
                    Button("⌘F") { searching = true }
                        .keyboardShortcut("f", modifiers: .command)
                        .font(.caption).foregroundStyle(Color.secondaryInk).buttonStyle(.plain)
                        .accessibilityLabel("搜索设置")
                }
                .padding(.horizontal, 11).frame(height: 35)
                .background(.white, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(searching ? Color.accent : Color.line))
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(matches) { category in
                            let chosen = category == current
                            Button { choose(category) } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: category.symbol).frame(width: 20)
                                        .foregroundStyle(chosen ? Color.accent : Color.secondaryInk)
                                    Text(category.rawValue).fontWeight(chosen ? .semibold : .medium)
                                    Spacer()
                                }
                                .padding(.horizontal, 12).frame(height: 39)
                                .foregroundStyle(chosen ? Color.accent : Color.ink)
                                .background(chosen ? Color.accent.opacity(0.10) : .clear,
                                            in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                }
            }.padding(20).frame(width: 234).background(Color(hex: 0xf7f7fc))
            Color.line.frame(width: 1)
            if let current {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(current.rawValue).font(.system(size: 22, weight: .bold))
                                Text(current.summary).foregroundStyle(Color.secondaryInk)
                            }
                            Spacer()
                            if current == .gestures {
                                Button("试用轮盘") { model.preview() }.buttonStyle(StudioButton(primary: true))
                            }
                        }
                        controls(current)
                    }.padding(.horizontal, 32).padding(.vertical, 24)
                }.id(current)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(Color.secondaryInk)
                    Text("没有找到相关设置").font(.headline)
                    Button("显示全部设置") { query = "" }.buttonStyle(.link)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: current) { _, result in
            if let result, result != model.settingsCategory { model.settingsCategory = result }
        }
    }

    private func choose(_ category: SettingsCategory) {
        model.settingsCategory = category
        query = ""
        searching = false
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 15, weight: .semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(17)
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.line))
    }

    @ViewBuilder private func controls(_ category: SettingsCategory) -> some View {
        switch category {
        case .gestures:
            gestureControls
        case .appearance:
            appearanceControls
        case .rules:
            card("轮盘方案") {
                Text("已设置 \(model.config.rules.count) 条应用规则。可为应用指定方案或停用轮盘。")
                Button("管理方案与应用规则…") { model.page = .profiles }.buttonStyle(.link)
            }
            card("前台应用") { ContextSettings(model: model) }
        case .windows:
            card("组合布局") { LayoutPreferences(plugins: model.plugins) }
            card("布局与预览") {
                SettingsToggle("划选时预览窗口位置", isOn: $windowPreview)
                Text("关闭后仍会在松键时调整窗口。试用轮盘时始终保留预览。")
                    .font(.caption).foregroundStyle(Color.secondaryInk)
                editAction([.window], title: "窗口管理")
            }
            card("辅助功能") {
                Text("移动和调整其他应用的窗口需要辅助功能权限。")
                Button("打开辅助功能设置…") { KeySender.openPrivacySettings() }.buttonStyle(.link)
            }
        case .textTools:
            card("选中文字时") {
                HStack {
                    fieldTitle("启用划词轮盘")
                    Spacer()
                    SelectionWheelToggle(store: model.tools)
                }
                Text("需要辅助功能权限。关闭后仍可在划词工具中手动输入，进行翻译、搜索、大小写、JSON 和时间戳转换。")
                    .font(.caption).foregroundStyle(Color.secondaryInk)
                Button("打开划词工具…") {
                    model.tools.showingText = true
                    model.page = .tools
                }.buttonStyle(.link)
            }
        case .screenshots:
            card("选区截图") {
                Picker("截图方式", selection: $systemCapture) {
                    Text("冻结画面后框选").tag(false)
                    Text("系统截图").tag(true)
                }.pickerStyle(.segmented)
                if systemCapture {
                    Text("使用系统工具，按空格切换窗口截图。").font(.caption)
                } else {
                    SettingsToggle("冻结所有显示器", isOn: Binding(get: { !singleDisplay }, set: { singleDisplay = !$0 }))
                    SettingsToggle("包含鼠标指针", isOn: $captureCursor)
                    Picker("延时截图", selection: $captureDelay) {
                        ForEach(CaptureOptions.delays, id: \.self) { Text($0 == 0 ? "立即" : "\($0) 秒").tag($0) }
                    }.pickerStyle(.segmented)
                    Text("在一块屏幕内拖选，松开完成。按 Esc 取消。").font(.caption)
                }
                HStack {
                    fieldTitle("截图到剪贴板")
                    Spacer()
                    Button(model.captureShortcut?.title ?? "录制快捷键…") {
                        model.pauseForLocalInput(true)
                        recordingCapture = true
                    }
                    if model.captureShortcut != nil { Button("清除") { model.captureShortcut = nil } }
                }.sheet(isPresented: $recordingCapture, onDismiss: { model.pauseForLocalInput(false) }) {
                    ChordRecorder(original: model.captureShortcut, global: true) { model.captureShortcut = $0 }
                }
                if model.unavailableShortcuts.contains(SceneShortcuts.captureID) {
                    Text("截图快捷键已被占用，请重新录制。").foregroundStyle(.orange)
                }
            }
            card("截图完成后") {
                HStack {
                    fieldTitle("缩略图停留时间")
                    Spacer()
                    Picker("缩略图停留时间", selection: Binding(get: {
                        ScreenshotPreview.durations.contains(seconds) ? seconds : 8
                    }, set: { seconds = $0 })) {
                        ForEach(ScreenshotPreview.durations, id: \.self) { Text("\($0) 秒").tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 275)
                }
                Text("点缩略图打开标注编辑器，也可识别文字、翻译或将截图贴在屏幕上。")
                    .font(.caption).foregroundStyle(Color.secondaryInk)
                editAction([.captureClipboard, .screenshot], title: "截图")
            }
            card("最近截图") {
                ScreenshotStorageSettings(history: model.screenshotHistory, open: model.openRecentScreenshots)
            }
            Button("打开屏幕录制设置…") { model.openPrivacy(screen: true) }.buttonStyle(.link)
        case .clipboard:
            card("历史与隐私") {
                ClipboardRecordingToggle(history: model.tools.clipboard)
                ClipboardOptions(history: model.tools.clipboard, width: nil)
            }
            Button("打开剪贴板历史…") {
                model.tools.showingText = false
                model.tools.section = .clipboard
                model.page = .tools
            }.buttonStyle(.link)
        case .files:
            fileControls
        case .plugins:
            card("动作与场景") {
                Button("管理插件与工作流…") { model.showsPlugins = true }.buttonStyle(.link)
                Button("编辑场景…") { model.page = .scenes }.buttonStyle(.link)
            }
            importControls
        case .shortcuts:
            card("超级搜索") {
                editAction([.search], title: "超级搜索")
                SettingsToggle("全局快捷键 · ⌃ ⇧ 空格", isOn: $model.searchShortcut)
                if model.unavailableShortcuts.contains(SceneShortcuts.searchID) {
                    Text("全局快捷键已被占用，请从菜单栏打开超级搜索。").font(.caption).foregroundStyle(.orange)
                } else {
                    Text("在编辑器按 ⌘K 搜索。开启后也可在其他应用中唤出，暂停监听时停用。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                }
            }
            card("编辑器快捷键") {
                Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 12) {
                    GridRow { Text("打开偏好设置"); Text("⌘ ,") }
                    GridRow { Text("搜索设置"); Text("⌘ F") }
                    GridRow { Text("复制当前分区"); Text("⌘ D") }
                    GridRow { Text("撤销 / 重做分区编辑"); Text("⌘ Z  /  ⇧ ⌘ Z") }
                }
            }
            card("快捷键动作") {
                editAction([.keyPress], title: "发送快捷键")
                Button("管理场景快捷键…") { model.page = .scenes }.buttonStyle(.link)
                Button("更改轮盘触发键…") { choose(.gestures) }.buttonStyle(.link)
            }
        case .general:
            card("启动") { LoginSettings(store: model.tools) }
            card("系统权限") {
                Button("输入监控…") { model.openPrivacy() }.buttonStyle(.link)
                Button("辅助功能…") { KeySender.openPrivacySettings() }.buttonStyle(.link)
                Button("屏幕录制…") { model.openPrivacy(screen: true) }.buttonStyle(.link)
            }
            maintenanceControls
        }
    }

    @ViewBuilder private func editAction(_ kinds: [ActionKind], title: String) -> some View {
        if let kind = kinds.first(where: { model.actionLocation($0) != nil }) {
            Button("编辑「\(model.editingProfile.name)」中的\(title)分区…") {
                model.revealAction(kind)
            }.buttonStyle(.link)
        } else {
            Text("「\(model.editingProfile.name)」尚无\(title)分区。可在轮盘编辑中添加。")
                .foregroundStyle(Color.secondaryInk)
            Button("打开轮盘编辑…") { model.page = .wheel }.buttonStyle(.link)
        }
    }

    private var gestureControls: some View {
        Group {
            card("唤出轮盘") {
                HStack {
                    fieldTitle("触发键")
                    Spacer()
                    Picker("触发键", selection: $model.config.trigger) {
                        ForEach(TriggerKey.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 188)
                }
                if model.config.trigger.button != nil {
                    Text("启用时独占此键，包括短按。按住修饰键再点击可透传，暂停监听可恢复原功能。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                    Button("鼠标触发需要辅助功能权限…") { KeySender.openPrivacySettings() }.buttonStyle(.link)
                } else if model.config.trigger.glyph.count > 1 {
                    Text("组合键可能与系统或应用快捷键冲突，建议先试用。")
                        .font(.caption).foregroundStyle(Color.secondaryInk)
                }
                slider("按住时长", value: $model.config.delay, range: 0.10...0.60, step: 0.02,
                       label: "\(Int((model.config.delay * 1000).rounded())) ms")
            }
            card(GestureEngine.rust ? "划选 · Rust 引擎" : "划选 · Swift 引擎") {
                SettingsToggle("快速划选", isOn: $model.config.quickFlick)
                Text(Flick.hint(size: model.config.size, delay: model.config.delay))
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                slider("分组停留", value: $model.config.gestures.dwellMs, range: 100...600, step: 10,
                       label: "\(Int(model.config.gestures.dwellMs)) ms")
                if GestureEngine.rust {
                    SettingsToggle("连续划选", isOn: $model.config.gestures.continuous)
                    if model.config.gestures.continuous {
                        Text("划向分组后转弯选择子项，松开执行。回到圆心取消。靠近屏幕边缘时请停留展开。")
                            .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        slider("最小转角", value: $model.config.gestures.turnAngle, range: 35...90, step: 5,
                               label: "\(Int(model.config.gestures.turnAngle))°")
                        slider("转向距离", value: $model.config.gestures.turnDistance, range: 24...80, step: 2,
                               label: "\(Int(model.config.gestures.turnDistance)) pt")
                    }
                } else {
                    Text("连续划选需要 Rust 版本。当前使用停留展开。").font(.caption).foregroundStyle(Color.secondaryInk)
                }
            }
            practiceControls
        }
    }

    private var practiceControls: some View {
        Group {
            card("方向练习与边界保护") {
                Picker("一级分区边界保护", selection: Binding(get: { model.config.boundaryDegrees ?? 0 },
                    set: { model.config.boundaryDegrees = $0 == 0 ? nil : $0 })) {
                    ForEach(GesturePractice.thresholds, id: \.self) { n in
                        Text(n == 0 ? "关闭" : "\(n)°").tag(n)
                    }
                }.pickerStyle(.segmented)
                Text("在一级分区交界两侧指定角度内松开会取消，快速划选也适用。练习使用原始方向，不改变轮盘位置。")
                    .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("练习八个方向") { model.practiceBoundaries() }.disabled(model.diagnosing)
                    Button("关闭并清除练习") { model.practice = GesturePractice(); model.config.boundaryDegrees = nil }
                }
                if model.practice.total > 0 { Text(model.practice.summary).font(.caption).fixedSize(horizontal: false, vertical: true) }
            }
            card("本机诊断") {
                SettingsToggle("本次会话统计划选耗时", isOn: $model.timingEnabled)
                if model.timingEnabled {
                    Text("唤起总耗时从检测到按下计到轮盘开始绘制，包含长按等待。未显示轮盘的快划不计入。")
                        .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                Text(model.diagnosticReport).font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(model.diagnosing ? "取消试按" : "试按触发键") { model.diagnoseTrigger() }
                    Button("应用规则") { model.page = .profiles }
                    if model.access == .needsPermission { Button("输入监控") { model.openPrivacy() } }
                    if model.access == .needsAccessibility { Button("辅助功能") { KeySender.openPrivacySettings() } }
                }
                HStack {
                    Button("复制诊断摘要") {
                        NSPasteboard.general.clearContents()
                        if NSPasteboard.general.setString(model.diagnosticReport, forType: .string) { model.showToast("已复制诊断摘要") }
                    }
                    Button("重新检测") { model.refreshDiagnostics() }
                    Button("清除记录") { model.clearDiagnostics() }.disabled(model.diagnosing)
                }
                Text("重新检测会检查权限和监听连接，不会自动开启已暂停的监听。仅保留本次试按、练习计数及每段最近 256 次耗时，不记录按键内容、轨迹或路径。")
                    .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var appearanceControls: some View {
        card("轮盘外观") {
            slider("轮盘直径", value: $model.config.size, range: 260...440, step: 10,
                   label: "\(Int(model.config.size)) pt")
            Button { model.page = .appearance } label: {
                HStack {
                    Image(systemName: "paintpalette").foregroundStyle(Color.accent)
                    fieldTitle("外观动效")
                    Spacer()
                    Text("\(model.config.look.theme.title) · \(model.config.look.motion.title)")
                        .foregroundStyle(Color.secondaryInk)
                    Image(systemName: "chevron.right").foregroundStyle(Color.secondaryInk).font(.caption)
                }.inputFrame()
            }.buttonStyle(.plain)
        }
        card("声音与触觉") {
            HStack {
                fieldTitle("启用音效")
                Spacer()
                Toggle("启用音效", isOn: $model.config.sound).labelsHidden().toggleStyle(.switch)
                    .controlSize(.small)
            }
            Group {
                HStack {
                    Picker("音色", selection: $model.config.theme) {
                        ForEach(SoundTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    Button {
                        model.audio.preview()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "speaker.wave.2")
                            Text("试听")
                        }
                    }.buttonStyle(StudioButton())
                }
                slider("音量", value: $model.config.volume, range: 0...1, step: 0.01,
                       label: "\(Int((model.config.volume * 100).rounded()))%")
            }.disabled(!model.config.sound)
            Button { model.showsSounds = true } label: {
                HStack {
                    Image(systemName: "waveform").foregroundStyle(Color.accent)
                    fieldTitle("自定义音效")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.secondaryInk)
                }.inputFrame()
            }.buttonStyle(.plain)
            HStack {
                fieldTitle("触控板触觉反馈")
                Spacer()
                Toggle("触觉反馈", isOn: $model.config.haptics).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .help("移动到新分区时轻触反馈，需要支持触觉反馈的触控板。")
        }
    }

    @ViewBuilder private var fileControls: some View {
        card("终端") {
            HStack {
                fieldTitle("默认终端")
                Spacer()
                TerminalPicker().frame(width: 188)
            }
            SettingsToggle("跟随访达当前目录", isOn: $followFinder)
            SettingsToggle("没有目录时打开主目录", isOn: $openHome)
            Text("终端分区未填工作目录时，从访达划选会打开当前文件夹。首次使用需允许访问访达。新窗口或标签页由终端决定。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }
        card("访达") {
            FinderSettings()
            Divider()
            DragWheelSettings()
        }
    }

    private var importControls: some View {
        card("方案导入") {
            SettingsToggle("允许从链接预览场景或轮盘", isOn: $acceptLinks)
            Text("仅接受 orbitring:// 导入链接。预览后手动确认保存，关闭后仍可粘贴链接。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            UndoImportButton(model: model)
        }
    }

    private var maintenanceControls: some View {
        card("版本与恢复") {
            HStack {
                Button("恢复默认轮盘") { confirmRestore = true }
                    .buttonStyle(.plain).foregroundStyle(Color.secondaryInk)
                    .alert("恢复六个默认分区？", isPresented: $confirmRestore) {
                        Button("取消", role: .cancel) { }
                        Button("恢复", role: .destructive) { model.restoreWheel() }
                    } message: {
                        Text("「\(model.editingProfile.name)」的所有分区和子分区将被替换，其他方案和设置保留。")
                    }
                Spacer()
                UpdateButton(checker: model.updates)
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, label: String) -> some View {
        HStack(spacing: 12) {
            fieldTitle(title).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { proposed in
                value.wrappedValue = (proposed / step).rounded() * step
            }), in: range).controlSize(.small).accessibilityLabel(title)
            Text(label).font(.system(size: 12, weight: .medium, design: .rounded))
                .monospacedDigit().foregroundStyle(Color.secondaryInk)
                .frame(width: 54, alignment: .trailing)
        }
    }
}

private struct UpdateButton: View {
    @ObservedObject var checker: UpdateChecker
    var body: some View {
        Button(checker.checking ? "检查中…" : "v\(checker.version) · 检查更新") { checker.check() }
            .buttonStyle(.link).font(.system(size: 12))
            .disabled(checker.checking)
            .help("手动查询 GitHub 的最新正式版本，不自动下载或安装。")
    }
}

private struct ScreenshotStorageSettings: View {
    @ObservedObject var history: ScreenshotHistory
    let open: () -> Void

    var body: some View {
        SettingsToggle("保留最近截图", isOn: $history.enabled)
        Button("管理最近截图…", action: open).buttonStyle(.link).disabled(!history.enabled)
        Text("仅在内存中保留最多 6 张普通截图，共计最多 64 MiB。关闭、休眠或退出时清空。")
            .font(.caption).foregroundStyle(Color.secondaryInk)
    }
}

struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        HStack {
            fieldTitle(title)
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
