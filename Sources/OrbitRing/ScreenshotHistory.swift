import AppKit
import SwiftUI

/// Only successful ordinary captures are eligible. Never read the system clipboard.
@MainActor final class ScreenshotHistory: NSObject, ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let image: CGImage
        let date = Date()
        var cost: Int { image.bytesPerRow * image.height }
    }

    @Published private(set) var entries: [Entry] = []
    @Published var enabled = UserDefaults.standard.bool(forKey: "orbit.recentScreenshots") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "orbit.recentScreenshots")
            if !enabled { clear() }
        }
    }

    override init() {
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clear),
                                                              name: name, object: nil)
        }
    }

    @objc func clear() { entries = [] }

    func remember(_ image: CGImage) {
        guard enabled else { return }
        let entry = Entry(image: image)
        let limit = 64 * 1024 * 1024
        guard entry.cost <= limit else { return }
        var next = [entry] + entries.prefix(5)
        while next.reduce(0, { $0 + $1.cost }) > limit { next.removeLast() }
        entries = Array(next)
    }
}

struct RecentScreenshots: View {
    @ObservedObject var history: ScreenshotHistory
    let open: (CGImage) -> Void
    let pin: (CGImage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("保留最近截图", isOn: $history.enabled).toggleStyle(.switch)
                Spacer()
                Button("清空") { history.clear() }.disabled(history.entries.isEmpty)
            }
            Text("只在内存中保留开启后复制到剪贴板或存到桌面的普通截图，最多 6 张、64 MB。休眠、切换用户或退出时清空。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            if history.entries.isEmpty {
                ContentUnavailableView("暂无截图", systemImage: "photo.on.rectangle",
                                       description: Text(history.enabled ? "直接划选相机后可在这里再次标注" : "开启后开始记录"))
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200))], spacing: 14) {
                        ForEach(history.entries) { entry in
                            VStack(spacing: 6) {
                                Button { open(entry.image) } label: {
                                    Image(decorative: entry.image, scale: 1).resizable().scaledToFit()
                                        .frame(maxWidth: .infinity).frame(height: 118)
                                        .background(.black.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(.plain).help("打开标注")
                                HStack {
                                    Text(entry.date, style: .time).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("贴图") { pin(entry.image) }
                                    Button("标注") { open(entry.image) }
                                }.controlSize(.small)
                            }
                        }
                    }
                }
            }
        }.padding(18)
    }
}
