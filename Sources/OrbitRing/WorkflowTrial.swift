import SwiftUI
import UniformTypeIdentifiers

struct WorkflowTrial: View {
    let draft: WorkflowDraft
    @ObservedObject var library: PluginLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var completed = 0
    @State private var selectedApp: URL?
    @State private var message: String?
    @State private var working = false

    var body: some View {
        let steps = draft.current.steps
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("逐步试运行").font(.system(size: 18, weight: .bold))
                Text(draft.current.name).foregroundStyle(Color.secondaryInk).lineLimit(1)
                Spacer()
                Text("已完成 \(completed) / \(steps.count)").foregroundStyle(Color.secondaryInk).fixedSize()
            }
            if index < steps.count {
                let step = steps[index]
                Text("每次只执行当前一步，会实际打开目标。已经打开的窗口将保留。")
                    .foregroundStyle(Color.secondaryInk)
                ProgressView(value: Double(index), total: Double(steps.count)).tint(Color.accent)
                VStack(alignment: .leading, spacing: 10) {
                    Label("第 \(index + 1) 步   ·   \(step.title)", systemImage: step.icon)
                        .foregroundStyle(Color.accent).fontWeight(.semibold)
                    ScrollView {
                        Text(verbatim: step.kind == .browser ? "系统默认浏览器" :
                                step.value + (step.kind == .wait ? " 毫秒" : ""))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.id(index).frame(height: 58)
                    if step.kind == .application {
                        HStack {
                            Button("选择应用…") { choose() }.buttonStyle(StudioButton()).disabled(working)
                            Text(selectedApp?.path ?? "仅用于当前步骤，不会保存。")
                                .foregroundStyle(Color.secondaryInk).lineLimit(2).help(selectedApp?.path ?? "")
                        }
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.faint, in: RoundedRectangle(cornerRadius: 12))
            } else {
                Label("已结束，跳过 \(index - completed) 步。未保存或安装插件。", systemImage: "checkmark.circle")
                    .foregroundStyle(Color.accent)
            }
            Spacer(minLength: 0)
            if let message { Text(message).foregroundStyle(Color(hex: 0xb9314d)).lineLimit(2).help(message) }
            HStack {
                Button("返回编辑") { dismiss() }.buttonStyle(StudioButton()).keyboardShortcut(.cancelAction).disabled(working)
                Spacer()
                if working {
                    Button("停止") { library.cancel() }.buttonStyle(StudioButton())
                } else if index < steps.count {
                    Button("跳过") { advance() }.buttonStyle(StudioButton())
                    Button("运行第 \(index + 1) 步") { run() }.buttonStyle(StudioButton(primary: true))
                        .disabled(library.running != nil || (steps[index].kind == .application && selectedApp == nil))
                }
            }
        }.padding(22).frame(width: 550, height: 365)
            .background(.white).foregroundStyle(Color.ink).interactiveDismissDisabled(working)
            .onDisappear { if working { library.cancel() } }
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.prompt = "仅用于当前步骤"
        if picker.runModal() == .OK { selectedApp = picker.url; message = nil }
    }

    private func advance() { index += 1; selectedApp = nil; message = nil }

    private func run() {
        guard !working else { return }
        do {
            let operation = try draft.trialStep(index, app: selectedApp) {
                Bundle(url: URL(fileURLWithPath: $0))?.bundleIdentifier != nil
            }
            working = true
            message = nil
            library.trial(operation, index: index, open: { try await ActionRunner().open($0) }) { result in
                working = false
                switch result {
                case .success: completed += 1; advance()
                case .failure(let error):
                    message = error is CancellationError ? "已停止，可以重试或返回编辑。" : error.localizedDescription
                }
            }
        } catch { message = error.localizedDescription }
    }
}
