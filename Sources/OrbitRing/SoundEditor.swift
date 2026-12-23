import SwiftUI
import UniformTypeIdentifiers

struct SoundEditor: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var audio: RingAudio
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    @MainActor init(model: AppModel) {
        self.model = model
        self.audio = model.audio
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text("自定义音效").font(.system(size: 20, weight: .bold))
                Spacer()
                Toggle("启用音效", isOn: $model.config.sound).toggleStyle(.switch).controlSize(.small)
            }
            Text("可单独替换每个操作的声音。自定义音效保存在本机，优先于内置音色。")
                .font(.system(size: 13)).foregroundStyle(Color.secondaryInk)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                fieldTitle("内置音色")
                Picker("音色", selection: $model.config.theme) {
                    ForEach(SoundTheme.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            VStack(spacing: 0) {
                ForEach(SoundSlot.allCases) { slot in
                    if slot != .open { Color.line.frame(height: 1).padding(.leading, 60) }
                    row(slot)
                }
            }
            .background(Color.faint, in: RoundedRectangle(cornerRadius: 14))
            HStack {
                Image(systemName: "speaker.fill").foregroundStyle(Color.secondaryInk)
                Slider(value: $model.config.volume, in: 0...1).accessibilityLabel("音量")
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(Color.secondaryInk)
                Text("\(Int((model.config.volume * 100).rounded()))%")
                    .monospacedDigit().frame(width: 42, alignment: .trailing)
            }.disabled(!model.config.sound)
            HStack {
                Text("每个文件最大 2 MB，切换音效最长 0.5 秒，其他最长 2 秒。")
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryInk)
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(StudioButton(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(26).frame(width: 514)
        .foregroundStyle(Color.ink).background(.white)
        .alert("无法更新音效", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func row(_ slot: SoundSlot) -> some View {
        let clip = audio.custom[slot]
        return HStack(spacing: 11) {
            Image(systemName: slot.icon).font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accent)
                .frame(width: 34, height: 34)
                .background(Color.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(slot.title).font(.system(size: 13, weight: .semibold))
                Text(verbatim: clip?.name ?? "内置 · \(model.config.theme.title)")
                    .foregroundStyle(Color.secondaryInk).font(.system(size: 12))
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if clip != nil {
                Button { restore(slot) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 28)
                }.buttonStyle(.plain).help("恢复内置音效").accessibilityLabel("恢复\(slot.title)的内置音效")
            }
            Button { audio.preview(slot) } label: {
                Image(systemName: "play.fill").font(.system(size: 12))
                    .foregroundStyle(Color.accent).frame(width: 27, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!model.config.sound || model.config.volume <= 0)
            .help("试听").accessibilityLabel("试听\(slot.title)")
            Button(clip == nil ? "导入…" : "替换…") { choose(slot) }
                .buttonStyle(StudioButton())
                .accessibilityLabel("为\(slot.title)导入音效")
        }.frame(height: 61).padding(.horizontal, 15)
    }

    private func choose(_ slot: SoundSlot) {
        let picker = NSOpenPanel()
        picker.title = "选择「\(slot.title)」音效"
        picker.prompt = "导入"
        picker.allowedContentTypes = [.audio]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let file = picker.url else { return }
        do { try audio.replace(slot, from: file) }
        catch { self.error = error.localizedDescription }
    }

    private func restore(_ slot: SoundSlot) {
        do { try audio.restore(slot) }
        catch { self.error = error.localizedDescription }
    }
}
