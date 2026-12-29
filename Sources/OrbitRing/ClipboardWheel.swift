import AppKit
import Carbon.HIToolbox

@MainActor
struct ClipboardWheel {
    enum Command: String, CaseIterable {
        case history = "剪贴板", plain = "纯文本粘贴", hex = "取色 HEX", rgb = "取色 RGB", smart = "智能粘贴"
        var symbol: String {
            switch self {
            case .history: return "list.clipboard"
            case .plain: return "text.alignleft"
            case .smart: return "doc.on.clipboard"
            case .hex: return "eyedropper"
            case .rgb: return "paintpalette"
            }
        }
    }

    private var commands: [UUID: Command] = [:]
    private static let sampler = NSColorSampler()

    static func eligible(_ item: RingAction) -> Bool {
        item.kind == .terminal && item.name == "终端" && item.target.isEmpty
    }

    init(profile: inout WheelProfile, defaults: UserDefaults = .standard) {
        guard profile.id == WheelProfile.originalID,
              defaults.object(forKey: "orbit.clipboard.wheel") as? Bool != false,
              let index = profile.actions.firstIndex(where: Self.eligible) else { return }
        let root = profile.actions[index]
        let primary = root.duplicate()
        var menu = RingAction(id: root.id, kind: .group, name: root.displayName, symbol: root.displaySymbol)
        menu.customIconID = root.customIconID
        menu.iconMode = root.iconMode
        var children = [RingAction]()
        for command in Command.allCases {
            let paste = command == .plain || command == .smart
            let item = RingAction(kind: paste ? .keyPress : .clipboardHistory, name: command.rawValue,
                                  symbol: command.symbol, chord: paste ? KeyChord(code: 9, flags: .command) : nil)
            commands[item.id] = command
            children.append(item)
        }
        children.insert(primary, at: 3)
        menu.children = children
        menu.primaryID = primary.id
        profile.actions[index] = menu
    }

    func command(for item: RingAction) -> Command? { commands[item.id] }

    static func pickColor(rgb: Bool, notice: @escaping (String) -> Void) {
        sampler.show { color in
            guard let color, let value = ClipColor(color) else { return }
            let result = rgb ? value.rgb : value.hex
            Task { @MainActor in
                notice(NSPasteboard.general.writeText(result) ? "已复制 " + result : "颜色复制失败")
            }
        }
    }

    static func paste(smart: Bool, sender: KeySender, target: KeySender.Destination, trigger: TriggerKey,
                      notice: @escaping (String) -> Void) {
        let board = NSPasteboard.general
        let change = board.changeCount
        guard !IsSecureEventInputEnabled(), !board.automaticReadRestricted else {
            notice("安全输入或剪贴板限制已阻止粘贴"); return
        }
        let types = board.offeredTypes
        let files = types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
        let nonFileTypes = types.filter { $0 != NSPasteboard.PasteboardType.fileURL.rawValue }
        guard ClipBuffer.safe(nonFileTypes) else { notice("已跳过保密或临时内容"); return }
        var replacement: String?
        if files || !smart {
            if files {
                let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
                replacement = urls?.map(\.path).joined(separator: "\n")
            } else { replacement = board.readText() }
            guard replacement?.isEmpty == false else { notice("剪贴板没有可粘贴的文本"); return }
        } else if !ClipBuffer.hasImage(types), let text = board.readText(), !text.isEmpty {
            replacement = text
        } else if !ClipBuffer.hasImage(types) { notice("剪贴板没有可粘贴的内容"); return }
        sender.send(KeyChord(code: 9, flags: .command), to: target, trigger: trigger, prepare: {
            guard !IsSecureEventInputEnabled(), board.changeCount == change else {
                notice("剪贴板或输入状态已变化，已取消粘贴"); return false
            }
            if let replacement, !board.writeText(replacement) { notice("无法写入剪贴板"); return false }
            return true
        }) { notice($0.message) }
    }
}
