import SwiftUI
import UniformTypeIdentifiers

enum ContextWheel {
    static let enabledKey = "orbit.context.enabled"
    static let actionsKey = "orbit.context.actions"
    static let dragKey = "orbit.context.drag"

    static func preset(for id: String) -> [RingAction] {
        func key(_ name: String, _ symbol: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) -> RingAction {
            RingAction(kind: .keyPress, name: name, symbol: symbol, chord: KeyChord(code: code, flags: flags))
        }
        switch id {
        case "com.apple.finder":
            return [key("前往目录", "folder", 5, [.command,.shift]), key("新建目录", "folder.badge.plus", 45, [.command,.shift]),
                    key("显示简介", "info.circle", 34)]
        case "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
             "org.mozilla.firefox", "com.citrolabs.ego.lite", "company.thebrowser.Browser":
            return [key("地址栏", "link", 37), key("重开标签", "arrow.uturn.backward", 17, [.command,.shift]),
                    key("页内查找", "magnifyingglass", 3)]
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf":
            return [key("快速打开", "doc.text.magnifyingglass", 35), key("命令面板", "command", 35, [.command,.shift]),
                    key("全局搜索", "magnifyingglass", 3, [.command,.shift])]
        case "com.apple.dt.Xcode":
            return [key("快速打开", "doc.text.magnifyingglass", 31, [.command,.shift]),
                    key("构建", "hammer", 11), key("全局搜索", "magnifyingglass", 3, [.command,.shift])]
        case "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2":
            return [key("新标签页", "plus.square", 17), key("新建窗口", "macwindow.badge.plus", 45),
                    key("查找", "magnifyingglass", 3)]
        default: return []
        }
    }

    static func extras(_ id: String, defaults: UserDefaults = .standard) -> [RingAction] {
        if let data = defaults.data(forKey: actionsKey),
           let map = try? JSONDecoder().decode([String: [RingAction]].self, from: data), let entries = map[id] {
            return Array(entries.filter { $0.kind == .keyPress && $0.chord?.isValid == true && $0.children == nil }.prefix(3))
        }
        return preset(for: id)
    }

    // Project shortcuts into the stock window menu only. Never write transient bindings to a profile.
    static func applying(_ config: Configuration, to profile: WheelProfile, bundle: String?,
                         displays: Int, defaults: UserDefaults = .standard) -> WheelProfile {
        guard defaults.object(forKey: enabledKey) as? Bool != false,
              let bundle, config.ruleMode(for: bundle) == .inherit, profile.id == config.defaultID,
              let index = profile.actions.firstIndex(where: { item in
                  guard item.kind == .group, item.name == "窗口管理", item.hasSubmenu,
                        let children = item.children,
                        children.allSatisfy({ $0.kind == .window && $0.placement != nil }) else { return false }
                  let order = children.compactMap(\.placement)
                  return order == RingAction.dailyWindows || order == RingAction.legacyWindows
              }),
              var children = profile.actions[index].forPresentation(plan: nil, displays: displays).children else { return profile }
        let actions = extras(bundle, defaults: defaults).prefix(Configuration.capacity.upperBound - children.count)
        guard !actions.isEmpty else { return profile }
        var result = profile
        // Keep left/right adjacent to the parent axis as the fan grows.
        children.insert(contentsOf: actions, at: children.count - 2)
        result.actions[index].children = children
        result.actions[index].name = "窗口与应用"
        return result
    }
}

struct ContextSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(ContextWheel.enabledKey) private var enabled = true
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsToggle("应用专属快捷操作", isOn: $enabled)
            Button("管理应用操作…") { editing = true }.buttonStyle(.link)
                .sheet(isPresented: $editing) { ContextEditor(model: model) }
            Text("默认「窗口管理」按顺序显示前台应用的快捷键，单屏最多两个，多屏最多一个。已绑定方案或停用轮盘的应用不受影响。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }.toggleStyle(.switch).controlSize(.small)
    }
}

struct DragWheelSettings: View {
    @AppStorage(ContextWheel.dragKey) private var drag = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsToggle("文件拖拽轮盘", isOn: $drag)
            Text("在访达拖动文件后按住 ⌥，滑向目标并松开鼠标。回圆心松开鼠标取消，先松开 ⌥ 则返回访达拖拽。开启后会占用这组拖拽手势。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }.toggleStyle(.switch).controlSize(.small)
    }
}

private struct ContextEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var bundle = "com.apple.finder"
    @State private var entries = ContextWheel.extras("com.apple.finder")
    @State private var map: [String: [RingAction]] = {
        guard let data = UserDefaults.standard.data(forKey: ContextWheel.actionsKey) else { return [:] }
        return (try? JSONDecoder().decode([String: [RingAction]].self, from: data)) ?? [:]
    }()

    private var ids: [String] {
        let known = ["com.apple.finder","com.apple.Safari","com.microsoft.VSCode","com.mitchellh.ghostty",
                     "com.apple.Terminal","com.apple.dt.Xcode","com.google.Chrome","com.citrolabs.ego.lite"]
        return Set(known + Array(map.keys) + [bundle]).sorted()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(map) else { return }
        UserDefaults.standard.set(data, forKey: ContextWheel.actionsKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("应用专属快捷操作").font(.title2.bold())
            Text("每个应用最多 3 项，保存在本机。保存当前应用后再切换。清空并保存可关闭该应用的预设。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Picker("应用", selection: $bundle) {
                    ForEach(ids, id: \.self) { id in
                        Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?
                            .deletingPathExtension().lastPathComponent ?? id).tag(id)
                    }
                }.onChange(of: bundle) { _, id in entries = ContextWheel.extras(id) }
                Button("选择应用…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.application]
                    if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier { bundle = id }
                }
            }
            ScrollView {
                VStack(spacing: 14) {
                    ForEach($entries) { $action in
                        VStack {
                            HStack {
                                TextField("操作名称", text: $action.name)
                                Button("移除") { let id = action.id; entries.removeAll { $0.id == id } }
                            }
                            ChordField(action: $action, recordingChanged: model.pauseForLocalInput)
                        }.padding(10).background(Color.faint, in: RoundedRectangle(cornerRadius: 10))
                    }
                    Button("添加快捷操作") {
                        entries.append(RingAction(kind: .keyPress, symbol: "command"))
                    }.disabled(entries.count >= 3)
                }
            }.frame(height: 340)
            HStack {
                Button("恢复此应用预设") {
                    map.removeValue(forKey: bundle)
                    persist()
                    entries = ContextWheel.preset(for: bundle)
                }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") { map[bundle] = entries; persist(); dismiss() }
                    .disabled(entries.contains { $0.chord?.isValid != true || $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    .buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 460)
    }
}
