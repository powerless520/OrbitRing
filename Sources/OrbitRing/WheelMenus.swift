import AppKit

extension RingAction {
    var hasBuiltInMenu: Bool {
        kind == .color || kind == .clipboard || kind == .browser || (kind == .captureClipboard && captureCommand == nil) ||
            (kind == .search && (searchScope ?? .all) == .all)
    }

    private var builtInEntries: [RingAction]? {
        guard hasBuiltInMenu else { return nil }
        if kind == .color {
            return [ActionKind.colorHex, .colorRGB, .colorHSL, .recentColors].map { RingAction(kind: $0) }
        }
        if kind == .clipboard {
            return [ActionKind.pastePlain, .clipboardHistory, .pasteSmart].map { RingAction(kind: $0) }
        }
        if kind == .browser { return BrowserWheel.children(of: self) }
        if kind == .search {
            return [SearchScope.apps, .actions, .files, .favorites, .clips].map { scope in
                var item = RingAction(kind: .search)
                item.searchScope = scope
                return item
            }
        }
        return CaptureCommand.allCases.map(\.action)
    }

    var primaryAction: RingAction? {
        // Search and color retain their own release action without duplicating it in the fan.
        if (kind == .search || kind == .color), hasSubmenu {
            var action = self
            action.children = nil
            return action
        }
        guard kind == .group || hasBuiltInMenu, let primaryID else { return nil }
        return children?.first { $0.id == primaryID && $0.kind != .unassigned && $0.kind != .group }
    }

    var hasSubmenu: Bool {
        if hasBuiltInMenu { return children != nil }
        return kind == .group && (submenuDisabled != true || primaryAction == nil)
    }

    private static func menu(id: UUID, name: String, symbol: String, entries: [RingAction],
                             primary: RingAction) -> RingAction {
        var group = RingAction(id: id, kind: .group, name: name, symbol: symbol)
        group.children = entries
        group.primaryID = primary.id
        return group
    }

    static let dailyWindows: [WindowPlacement] = [
        .maximize, .right, .nextDisplay, .minimize, .toggleTopmost, .center, .left
    ]
    static let legacyWindows: [WindowPlacement] = [.maximize, .right, .nextDisplay, .center, .left]

    fileprivate static func windowAction(_ placement: WindowPlacement) -> RingAction {
        var action = RingAction(kind: .window, placement: placement)
        if placement == .maximize { action.togglesMaximize = true }
        return action
    }

    // Keep the portable five-sector template unchanged.
    static let dailyDefaults: [RingAction] = {
        var entries = previousDailyDefaults
        entries.insert(RingAction(id: UUID(uuidString: "133566E0-EAFC-4D89-8648-1869531BB107")!, kind: .search), at: 3)
        return entries
    }()

    // Keep the six-slot layout available for existing profiles and the previous migrations.
    static let eightDefaults: [RingAction] = {
        var entries = dailyDefaults
        entries.insert(RingAction(kind: .color), at: 3)
        entries.insert(RingAction(kind: .clipboard), at: 6)
        return entries
    }()

    fileprivate static let previousDailyDefaults: [RingAction] = {
        var entries = defaults
        let finder = RingAction(kind: .folder, name: "打开访达", symbol: "house", target: "~")
        let files = Array(utilities.prefix(3)) + [RingAction(kind: .recentFiles), RingAction(kind: .favorites), finder]
        entries[3] = menu(id: defaults[3].id, name: "文件", symbol: "folder", entries: files, primary: finder)

        let windows = dailyWindows.map(windowAction)
        entries[4] = menu(id: defaults[4].id, name: "窗口管理", symbol: "macwindow",
                          entries: windows, primary: windows[0])
        return entries
    }()

    private func releaseAction(in entries: [RingAction]) -> RingAction {
        if kind == .clipboard { return entries[1] }
        if kind == .browser {
            return entries.first { $0.browserCommand == (browserCommand ?? .newTab) } ?? entries[0]
        }
        return entries.first { $0.captureCommand == .copy } ?? entries[0]
    }

    func addingMenu(includeColor: Bool = false) -> RingAction {
        guard kind != .group, kind != .unassigned else { return self }
        var entries = builtInEntries ??
            [duplicate(), RingAction(kind: .unassigned), RingAction(kind: .unassigned)]
        if includeColor && kind == .captureClipboard && hasBuiltInMenu {
            entries.append(RingAction(kind: .color))
        }
        // Editable groups store the release action as a real child.
        if (kind == .search || kind == .color) && hasBuiltInMenu { entries.insert(duplicate(), at: 0) }
        var group = Self.menu(id: id, name: displayName, symbol: displaySymbol,
                              entries: entries, primary: releaseAction(in: entries))
        group.iconMode = iconMode == .native ? nil : iconMode
        group.customIconID = customIconID
        return group
    }

    // Resolve the preview and the release against the same snapshot. Never persist
    // display availability or the current zoom state into the user's profile.
    func forPresentation(plan: WindowPlan?, displays: Int) -> RingAction {
        if let entries = builtInEntries {
            var root = self
            root.children = entries
            if kind != .search && kind != .color {
                root.primaryID = releaseAction(in: entries).id
            }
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
    mutating func upgradeWindowMenu() -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == WheelProfile.originalID && $0.name == "通用轮盘" }),
              (5...6).contains(profiles[index].actions.count),
              var group = profiles[index].actions.last, group.kind == .group, group.name == "窗口管理",
              group.hasSubmenu, var children = group.children, children.count == RingAction.legacyWindows.count,
              group.primaryID == children[0].id else { return false }
        for (i, placement) in RingAction.legacyWindows.enumerated() {
            var expected = RingAction.windowAction(placement)
            expected.id = children[i].id
            guard children[i] == expected else { return false }
        }
        children.insert(contentsOf: RingAction.dailyWindows[3...4].map(RingAction.windowAction), at: 3)
        group.children = children
        let slot = profiles[index].actions.count - 1
        profiles[index].actions[slot] = group
        return true
    }

    mutating func upgradeSearchSlot() -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == WheelProfile.originalID }) else { return false }
        let current = profiles[index].actions
        var expected = RingAction.previousDailyDefaults
        guard current.count == expected.count else { return false }
        for i in expected.indices {
            // Cosmetic choices survive the insertion. Actions and ordering must still match.
            expected[i].iconMode = current[i].iconMode
            expected[i].customIconID = current[i].customIconID
            expected[i].symbol = current[i].symbol
            if var children = expected[i].children {
                guard let saved = current[i].children, saved.count == children.count,
                      let primary = children.firstIndex(where: { $0.id == expected[i].primaryID }) else { return false }
                for j in children.indices { children[j].id = saved[j].id }
                expected[i].children = children
                expected[i].primaryID = children[primary].id
            }
        }
        guard current == expected else { return false }
        profiles[index].actions.insert(RingAction.dailyDefaults[3], at: 3)
        return true
    }

    mutating func upgradeFileSlots() -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == WheelProfile.originalID }),
              profiles[index].actions.count == RingAction.defaults.count,
              profiles[index].actions.suffix(2) == RingAction.defaults.suffix(2) else { return false }
        profiles[index].actions.replaceSubrange(3...4, with: RingAction.dailyDefaults.suffix(2))
        return true
    }
}
