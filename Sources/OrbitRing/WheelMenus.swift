import AppKit

extension RingAction {
    var primaryAction: RingAction? {
        guard kind == .group || kind == .browser, let primaryID else { return nil }
        return children?.first { $0.id == primaryID && $0.kind != .unassigned && $0.kind != .group }
    }

    var hasSubmenu: Bool {
        if kind == .browser { return children != nil }
        return kind == .group && (submenuDisabled != true || primaryAction == nil)
    }

    private static func menu(id: UUID, name: String, symbol: String, entries: [RingAction],
                             primary: RingAction) -> RingAction {
        var group = RingAction(id: id, kind: .group, name: name, symbol: symbol)
        group.children = entries
        group.primaryID = primary.id
        return group
    }

    // Keep the portable five-sector template unchanged. Only the Mac preset adds these menus.
    static let dailyDefaults: [RingAction] = {
        var entries = defaults
        let finder = RingAction(kind: .folder, name: "打开访达", symbol: "house", target: "~")
        let files = Array(utilities.prefix(3)) + [RingAction(kind: .recentFiles), RingAction(kind: .favorites), finder]
        entries[3] = menu(id: defaults[3].id, name: "文件", symbol: "folder", entries: files, primary: finder)

        var zoom = RingAction(kind: .window, placement: .maximize)
        zoom.togglesMaximize = true
        let windows = [zoom, RingAction(kind: .window, placement: .right),
                       RingAction(kind: .window, placement: .nextDisplay),
                       RingAction(kind: .window, placement: .center),
                       RingAction(kind: .window, placement: .left)]
        entries[4] = menu(id: defaults[4].id, name: "窗口管理", symbol: "macwindow",
                          entries: windows, primary: zoom)
        return entries
    }()

    func addingMenu() -> RingAction {
        guard kind != .group, kind != .unassigned else { return self }
        let entries = kind == .browser ? BrowserWheel.children(of: self) :
            [duplicate(), RingAction(kind: .unassigned), RingAction(kind: .unassigned)]
        var group = Self.menu(id: id, name: displayName, symbol: displaySymbol,
                              entries: entries, primary: entries[0])
        group.iconMode = iconMode == .native ? nil : iconMode
        group.customIconID = customIconID
        return group
    }

    // Resolve the preview and the release against the same snapshot. Never persist
    // display availability or the current zoom state into the user's profile.
    func forPresentation(plan: WindowPlan?, displays: Int) -> RingAction {
        if kind == .browser {
            // Preserve the native browser icon and bundle binding on the live wheel.
            var root = self
            root.children = BrowserWheel.children(of: self)
            root.primaryID = root.children?.first?.id
            return root
        }
        if kind == .window { return resolvingZoom(plan) }
        guard kind == .group, let children else { return self }
        var group = self
        var entries = children
        if displays == 1 {
            let available = entries.filter {
                $0.id == primaryID || $0.kind != .window || $0.placement?.changesDisplay != true
            }
            if Configuration.capacity.contains(available.count) { entries = available }
        }
        group.children = entries.map { $0.resolvingZoom(plan) }
        return group
    }

    private func resolvingZoom(_ plan: WindowPlan?) -> RingAction {
        guard kind == .window, togglesMaximize == true, placement == .maximize,
              let plan, plan.original != nil, plan.maximized else { return self }
        var item = self
        item.placement = .restore
        return item
    }
}

extension Configuration {
    mutating func upgradeFileSlots() -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == WheelProfile.originalID }),
              profiles[index].actions.count == RingAction.defaults.count,
              profiles[index].actions.suffix(2) == RingAction.defaults.suffix(2) else { return false }
        profiles[index].actions.replaceSubrange(3...4, with: RingAction.dailyDefaults.suffix(2))
        return true
    }
}
