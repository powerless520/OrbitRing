import SwiftUI

struct PreferencesEditor: View {
    @ObservedObject var model: AppModel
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
