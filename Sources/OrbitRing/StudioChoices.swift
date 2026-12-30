import SwiftUI

/// Keep the editor's fixed sets of controls in one host per group. Each item
/// remains a real button with keyboard focus and an accessibility label.
struct StudioChoices: NSViewRepresentable {
    enum Layout { case tabs, symbols }

    static let tabs: [(page: Page, label: String, symbol: String)] = [
        (.wheel, "轮盘编辑", "circle.grid.2x2"), (.profiles, "轮盘方案", "square.stack"),
        (.scenes, "场景", "play.rectangle"), (.scripts, "脚本", "terminal"),
        (.tools, "效率工具", "tray.2"), (.appearance, "外观动效", "paintpalette"),
        (.preferences, "偏好设置", "slider.horizontal.3")
    ]
    static let tabGap: CGFloat = 4
    static let tabWidths: [CGFloat] = tabs.map { CGFloat($0.label.count) * 13 + 30 }
    static let minimumTabWidth = tabWidths.reduce(0, +) + CGFloat(tabs.count - 1) * tabGap
    static let symbols = [
        "camera.viewfinder", "folder", "terminal", "safari", "doc.on.clipboard", "tray.and.arrow.down",
        "app", "globe", "square.stack.3d.up", "trash", "house", "star",
        "bolt", "paperplane", "music.note", "pencil", "message", "gearshape"
    ]

    let layout: Layout
    let selected: Int?
    let choose: (Int) -> Void

    func makeNSView(context: Context) -> Buttons { Buttons(layout) }

    func updateNSView(_ view: Buttons, context: Context) {
        view.update(selected: selected, enabled: context.environment.isEnabled, choose: choose)
    }

    static func dismantleNSView(_ view: Buttons, coordinator: ()) {
        view.choose = nil
    }

    final class Buttons: NSView {
        private let group: Layout
        private var selection: Int?
        private var active: Bool?
        fileprivate var choose: ((Int) -> Void)?
        override var isFlipped: Bool { true }

        init(_ group: Layout) {
            self.group = group
            super.init(frame: .zero)
            let tab = group == .tabs
            let style = NSImage.SymbolConfiguration(pointSize: tab ? 13 : 16, weight: tab ? .semibold : .regular)
            for index in (tab ? tabs.indices : symbols.indices) {
                let symbol = tab ? tabs[index].symbol : symbols[index]
                let title = tab ? tabs[index].label : ""
                let button = NSButton(title: title, target: self, action: #selector(selectButton(_:)))
                button.tag = index
                button.isBordered = false
                button.bezelStyle = .regularSquare
                button.imagePosition = tab ? .imageLeading : .imageOnly
                button.imageHugsTitle = tab
                button.font = .systemFont(ofSize: 13, weight: .semibold)
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(style)
                button.setAccessibilityLabel(tab ? title : symbol)
                button.wantsLayer = true
                button.layer?.cornerRadius = 8
                addSubview(button)
            }
        }

        required init?(coder: NSCoder) { nil }

        @objc private func selectButton(_ sender: NSButton) {
            guard sender.isEnabled else { return }
            choose?(sender.tag)
        }

        override func layout() {
            super.layout()
            let extra = max(0, bounds.width - minimumTabWidth) / CGFloat(tabs.count)
            var x: CGFloat = 0
            for case let button as NSButton in subviews {
                let index = button.tag
                if group == .tabs {
                    let end = x + tabWidths[index] + extra
                    button.frame = NSRect(x: x.rounded(), y: 0, width: end.rounded() - x.rounded(), height: 30)
                    x = end + tabGap
                } else {
                    let width = max(0, (bounds.width - 5 * 8) / 6)
                    button.frame = NSRect(x: CGFloat(index % 6) * (width + 8),
                                          y: CGFloat(index / 6) * 37, width: width, height: 31)
                }
            }
        }

        func update(selected: Int?, enabled: Bool, choose: @escaping (Int) -> Void) {
            self.choose = choose
            guard selected != selection || active != enabled else { return }
            selection = selected
            active = enabled
            for case let button as NSButton in subviews {
                let chosen = button.tag == selected
                button.isEnabled = enabled
                button.setAccessibilitySelected(chosen)
                if group == .tabs {
                    button.contentTintColor = NSColor(chosen ? Color.ink : .secondaryInk)
                    button.layer?.backgroundColor = chosen ? NSColor.white.cgColor : nil
                    button.layer?.shadowColor = NSColor(Color.ink).cgColor
                    button.layer?.shadowRadius = 3
                    button.layer?.shadowOffset = .zero
                    button.layer?.shadowOpacity = chosen ? 0.12 : 0
                } else {
                    button.contentTintColor = NSColor(chosen ? Color.accent : Color(hex: 0x52536a))
                    button.layer?.backgroundColor = NSColor(chosen ? Color.accent.opacity(0.1) : .faint).cgColor
                    button.layer?.borderColor = NSColor(Color.accent).cgColor
                    button.layer?.borderWidth = chosen ? 1.5 : 0
                }
            }
        }
    }
}
