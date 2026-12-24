import SwiftUI

struct BrowserPicker: View {
    @Binding var action: RingAction
    var compact = false
    @State private var catalog = BrowserCatalog()
    @State private var presented = false

    private var selection: String? { action.browserID }
    private var chosen: InstalledBrowser? { catalog.browser(id: selection) }
    private var missing: Bool { selection != nil && chosen == nil }
    private var title: String {
        if let selection { return chosen?.name ?? "未安装 · \(selection)" }
        return catalog.systemDescription
    }

    var body: some View {
        Button {
            catalog = .discover()
            presented = true
        } label: {
            if compact {
                label.frame(maxWidth: 222, alignment: .trailing)
            } else {
                label.inputFrame()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("使用浏览器，\(title)")
        .help(missing ? "这台 Mac 没有可用的「\(selection ?? "")」，请重新选择浏览器。" : "使用 \(title) 打开，只影响此分区。")
        .onAppear { catalog = .discover() }
        .onChange(of: catalog.system?.url) { old, _ in
            if old != nil { SectorIconCache.shared.refresh(.browser(nil)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            catalog = .discover()
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("使用浏览器").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        catalog = .discover()
                    } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 24, height: 22)
                    }.buttonStyle(.plain).help("刷新已安装的浏览器")
                }.padding(.horizontal, 8)
                row(id: nil, title: catalog.systemDescription, browser: nil)
                Divider()
                if catalog.installed.isEmpty {
                    Text("暂未找到已注册的浏览器，请安装并打开浏览器后刷新。")
                        .foregroundStyle(Color.secondaryInk).font(.caption)
                        .fixedSize(horizontal: false, vertical: true).padding(8)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(catalog.installed) { browser in
                                row(id: browser.id, title: browser.name, browser: browser)
                            }
                        }
                    }
                    .frame(height: min(228, CGFloat(catalog.installed.count) * 38))
                }
                Divider()
                Text("仅用于当前分区，不更改系统默认浏览器。")
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryInk)
                    .padding(.horizontal, 8).padding(.vertical, 5)
            }
            .padding(10).frame(width: 288)
            .foregroundStyle(Color.ink)
            .background(Color.white)
        }
    }

    private var label: some View {
        HStack(spacing: compact ? 5 : 9) {
            if missing {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else { icon(chosen, size: compact ? 16 : 22) }
            Text(title)
                .font(.system(size: compact ? 12 : 14, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
            if !compact { Spacer() }
            Image(systemName: compact ? "chevron.down" : "chevron.up.chevron.down")
                .font(.system(size: compact ? 9 : 11, weight: .semibold))
                .foregroundStyle(compact ? Color.accent : Color.secondaryInk)
        }
        .foregroundStyle(compact ? Color.accent : Color.ink)
        .contentShape(Rectangle())
    }

    private func icon(_ item: InstalledBrowser?, size: CGFloat) -> some View {
        Group {
            if let item {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable()
            } else {
                Image(systemName: "globe").resizable().foregroundStyle(Color.accent)
            }
        }
        .scaledToFit().frame(width: size, height: size)
    }

    private func row(id: String?, title: String, browser: InstalledBrowser?) -> some View {
        Button {
            action.selectBrowser(browser, previous: chosen)
            presented = false
        } label: {
            HStack(spacing: 10) {
                icon(browser, size: 22)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer()
                if id == selection {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accent)
                }
            }
            .padding(.horizontal, 9).frame(height: 36)
            .background(id == selection ? Color.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(OptionStyle())
        .accessibilityAddTraits(id == selection ? .isSelected : [])
        .help(browser?.url.path ?? "跟随 macOS 默认浏览器")
    }
}
