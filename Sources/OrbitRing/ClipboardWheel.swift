import AppKit
import Carbon.HIToolbox

struct RecentColors {
    private(set) var items: [ClipColor] = []

    mutating func add(_ color: ClipColor) {
        items.removeAll { $0 == color }
        items.insert(color, at: 0)
        if items.count > 12 { items.removeLast() }
    }
}

@MainActor
final class ClipboardWheel: NSObject {
    private static let sampler = NSColorSampler()
    private static let menuTarget = ClipboardWheel()
    private static var recent = RecentColors()

    static func clearColors() { recent = RecentColors() }

    static func pickColor(_ kind: ActionKind, notice: @escaping (String) -> Void) {
        let format: String
        switch kind {
        case .colorHex: format = "HEX"
        case .colorRGB: format = "RGB"
        case .colorHSL: format = "HSL"
        default: format = UserDefaults.standard.string(forKey: "orbit.color.format") ?? "HEX"
        }
        if kind == .recentColors {
            guard !recent.items.isEmpty else { notice("暂无颜色，请先在屏幕上取色"); return }
            let menu = NSMenu()
            for color in recent.items {
                let item = menu.addItem(withTitle: color.formatted(format), action: #selector(copyColor(_:)), keyEquivalent: "")
                item.target = menuTarget
                item.image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { rect in
                    color.swatch.setFill()
                    let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
                    path.fill()
                    NSColor.separatorColor.setStroke()
                    path.stroke()
                    return true
                }
                item.representedObject = { accept(color, format: format, notice: notice) } as () -> Void
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "清空最近颜色", action: #selector(clearRecent), keyEquivalent: "").target = menuTarget
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        sampler.show { color in
            guard let color, let value = ClipColor(color) else { return }
            Task { @MainActor in accept(value, format: format, notice: notice) }
        }
    }

    @objc private func copyColor(_ item: NSMenuItem) { (item.representedObject as? () -> Void)?() }
    @objc private func clearRecent() { Self.clearColors() }

    private static func accept(_ color: ClipColor, format: String, notice: (String) -> Void) {
        let result = color.formatted(format)
        guard NSPasteboard.general.writeText(result) else { notice("颜色复制失败"); return }
        recent.add(color)
        notice("已复制 " + result)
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
