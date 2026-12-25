import SwiftUI

struct PreferencesEditor: View {
    @ObservedObject var model: AppModel
    @AppStorage(TerminalApp.followFinderKey) private var followFinder = true
    @AppStorage(TerminalApp.openHomeKey) private var openHome = false
    @AppStorage(PortableImport.enabledKey) private var acceptLinks = false
    @State private var confirmRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("触发设置").font(.system(size: 19, weight: .bold))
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
            HStack {
                fieldTitle("快速划选")
                Spacer()
                Toggle("快速划选", isOn: $model.config.quickFlick).labelsHidden()
            }.toggleStyle(.switch).controlSize(.small)
            Text("开启后，按住触发键迅速划出即可松键执行，无需等满按住时长。")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            slider("分组停留", value: $model.config.gestures.dwellMs, range: 100...600, step: 10,
                   label: "\(Int(model.config.gestures.dwellMs)) ms")
            if GestureEngine.rust {
                Toggle("连续划选", isOn: $model.config.gestures.continuous).toggleStyle(.switch).controlSize(.small)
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
            slider("轮盘直径", value: $model.config.size, range: 260...440, step: 10,
                   label: "\(Int(model.config.size)) pt")
            HStack {
                fieldTitle("默认终端")
                Spacer()
                TerminalPicker().frame(width: 188)
            }
            Toggle("跟随访达当前目录", isOn: $followFinder).toggleStyle(.switch).controlSize(.small)
            Toggle("没有目录时打开主目录", isOn: $openHome).toggleStyle(.switch).controlSize(.small)
            Text("终端分区未填工作目录时，从访达划选会打开当前文件夹。首次使用需允许访问访达。新窗口或标签页由终端决定。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            FinderSettings()
            Toggle("允许从链接预览场景或轮盘", isOn: $acceptLinks).toggleStyle(.switch).controlSize(.small)
            Text("仅接受 orbitring:// 导入链接。预览后手动确认保存，关闭后仍可粘贴链接。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            UndoImportButton(model: model)
            ContextSettings(model: model)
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
            Color.line.frame(height: 1)
            HStack {
                Text("音效").font(.system(size: 17, weight: .semibold))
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
            Spacer(minLength: 0)
            Color.line.frame(height: 1)
            HStack {
                Button("恢复默认轮盘") { confirmRestore = true }
                    .buttonStyle(.plain).foregroundStyle(Color.secondaryInk)
                    .alert("恢复五个默认分区？", isPresented: $confirmRestore) {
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
            fieldTitle(title).frame(width: 55, alignment: .leading)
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
