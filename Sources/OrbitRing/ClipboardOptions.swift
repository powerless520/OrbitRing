import SwiftUI
import UniformTypeIdentifiers

struct ClipboardOptions: View {
    @ObservedObject var history: ClipboardHistory
    var width: CGFloat? = 352
    @AppStorage("orbit.clipboard.wheel") private var wheel = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsToggle("在默认终端外圈显示剪贴板与取色", isOn: $wheel)
            SettingsToggle("同时记录新复制的图片", isOn: Binding(get: { history.images }, set: history.setImages))
                .disabled(!history.enabled)
            Text("图片与文字共用 20 条记录。单张限 16 MiB，图片总计最多 48 MiB。置顶项也只在内存中保留，关闭图片记录会清除图片。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text("排除应用").font(.headline)
                Spacer()
                Button("添加应用…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.application]
                    if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
                        history.exclude(id, active: true)
                    }
                }
            }
            Text("跳过排除应用在前台时的内容和可识别的来源。系统密码、1Password 和 Bitwarden 默认排除。未标记的敏感信息仍可能被记录。")
                .font(.caption).foregroundStyle(.secondary)
            if history.exclusions.isEmpty {
                Text("未添加额外的排除应用").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(history.exclusions, id: \.self) { id in
                            HStack {
                                Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                                    .deletingPathExtension().lastPathComponent ?? id).lineLimit(1)
                                Spacer()
                                Button("移除") { history.exclude(id, active: false) }
                            }
                        }
                    }
                }.frame(height: 94)
            }
        }.toggleStyle(.switch).controlSize(.small).padding(width == nil ? 0 : 18).frame(width: width)
    }
}
