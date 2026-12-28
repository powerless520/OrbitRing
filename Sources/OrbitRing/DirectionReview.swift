import AppKit

enum DirectionReview {
    private static func change(_ old: RingAction, _ next: RingAction) -> String {
        if next.kind == .unassigned { return "待配置" }
        if old.kind != next.kind { return "动作改变" }
        if old.searchScope != next.searchScope || old.target != next.target || old.browserID != next.browserID || old.terminalID != next.terminalID ||
            old.placement != next.placement || old.chord != next.chord ||
            old.captureCommand != next.captureCommand || old.browserCommand != next.browserCommand || old.togglesMaximize != next.togglesMaximize { return "目标改变" }
        if next.kind == .group {
            let a = old.children ?? [], b = next.children ?? []
            if old.hasSubmenu != next.hasSubmenu ||
                a.firstIndex(where: { $0.id == old.primaryID }) != b.firstIndex(where: { $0.id == next.primaryID }) {
                return "二级有变化"
            }
            let changes = zip(a, b).map { change($0.0, $0.1) }
            if a.count != b.count || changes.contains(where: { $0 != "不变" && $0 != "仅外观" }) {
                return "二级有变化"
            }
            if changes.contains("仅外观") { return "仅外观" }
        }
        return old.displayName == next.displayName && old.symbol == next.symbol &&
            old.customIconID == next.customIconID && old.iconMode == next.iconMode ? "不变" : "仅外观"
    }

    private static func describe(_ item: RingAction) -> String {
        let parts: [String?] = [item.displayName, item.kind.title, item.target, item.browserID,
                                item.terminalID, item.placement?.title, item.chord?.title]
        var seen = Set<String>()
        return parts.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " · ")
    }

    struct Row {
        let text: String
        let target: RingAction?

        func matches(_ pick: RingAction) -> Bool {
            guard let target else { return false }
            return target.id == pick.id || target.children?.contains(where: { $0.id == pick.id }) == true
        }
    }

    static func compare(_ before: WheelProfile, _ after: WheelProfile) -> [Row] {
        guard before.id != after.id else { return [] }
        let count = before.actions.count
        return before.actions.enumerated().compactMap { i, old in
            let angle = RingGeometry.angle(i, count: count)
            guard let j = RingGeometry.selection(dx: 118.8 * cos(angle), dy: 118.8 * sin(angle),
                                                  size: 330, count: after.actions.count) else { return nil }
            let next = after.actions[j]
            let status = change(old, next)
            let degrees = String(format: "%.1f", 360 * Double(i) / Double(count))
            var row = "\(degrees)°   ·   \(status)     \(old.displayName)  →  \(next.displayName)"
            if status == "目标改变" || status == "动作改变" {
                row += "\n      " + describe(old) + "\n   → " + describe(next)
            } else if old.kind == .group && next.kind == .group && status != "不变" {
                row += "\n      " + (old.children ?? []).map(describe).joined(separator: " / ")
                row += "\n   → " + (next.children ?? []).map(describe).joined(separator: " / ")
            }
            let practice = ["动作改变", "目标改变", "二级有变化"].contains(status) &&
                (next.kind != .group || next.children?.contains(where: { $0.kind != .unassigned }) == true)
            return Row(text: row, target: practice ? next : nil)
        }
    }

    @MainActor static func confirm(_ before: WheelProfile?, _ after: WheelProfile?, model: AppModel) -> Bool {
        guard let before, let after else { return true }
        let rows = compare(before, after)
        guard !rows.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "\(before.name)  →  \(after.name)"
        alert.informativeText = "按原来的方向划，正上方为 0°，顺时针排列。"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 245))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.font = .systemFont(ofSize: 13)
        text.string = rows.map(\.text).joined(separator: "\n\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "确认切换")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        let tasks = rows.filter { $0.target != nil }
        if !tasks.isEmpty { alert.addButton(withTitle: "切换并练习") }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertThirdButtonReturn:
            DispatchQueue.main.async { model.practiceDirections(after, tasks: tasks) }
            return true
        default: return false
        }
    }
}

extension AppModel {
    @discardableResult
    func chooseDefault(_ id: UUID) -> Bool {
        guard let next = config.profiles.first(where: { $0.id == id }),
              DirectionReview.confirm(config.profiles[config.defaultIndex], next, model: self) else { return false }
        config.defaultID = id
        return true
    }

    func chooseRule(_ rule: AppRule) {
        chooseRule(for: rule.id, name: rule.name, mode: rule.profileID.map(AppRuleMode.bound) ?? .disabled)
    }

    func chooseRule(for id: String, name: String, mode: AppRuleMode) {
        let next: WheelProfile?
        switch mode {
        case .disabled: next = nil
        case .inherit: next = config.profiles[config.defaultIndex]
        case .bound(let target): next = config.profiles.first(where: { $0.id == target })
        }
        guard DirectionReview.confirm(config.profile(for: id), next, model: self) else { return }
        updateRule(for: id, name: name, mode: mode)
    }
}
