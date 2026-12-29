import AppKit

enum SearchScope: String, Codable, CaseIterable, Identifiable {
    case all, actions, apps, favorites, files, clips
    var id: Self { self }

    var title: String {
        switch self {
        case .all: return "全部"
        case .actions: return "动作"
        case .apps: return "应用"
        case .favorites: return "收藏"
        case .files: return "文件"
        case .clips: return "剪贴板"
        }
    }

    var wheelTitle: String {
        switch self {
        case .all: return "超级搜索"
        case .favorites: return "收藏夹"
        case .clips: return title
        default: return title + "搜索"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "magnifyingglass"
        case .actions: return "bolt"
        case .apps: return "square.grid.2x2"
        case .favorites: return "star"
        case .files: return "doc.text.magnifyingglass"
        case .clips: return "list.clipboard"
        }
    }

    var hint: String {
        switch self {
        case .all: return "搜索应用、动作、场景和收藏"
        case .actions: return "搜索轮盘、窗口布局、场景和插件"
        case .apps: return "输入应用名称或拼音"
        case .favorites: return "搜索收藏的文件、文件夹和网址"
        case .files: return "输入文件名，搜索桌面、文稿和下载"
        case .clips: return "搜索已记录的文字和图片"
        }
    }
}

struct SearchItem: Identifiable {
    enum Destination {
        case action(RingAction)
        case page(Page)
        case url(URL)
        case clip(UUID)
    }

    let id: String
    let title: String
    let detail: String
    let icon: String
    let scope: SearchScope
    let destination: Destination
    private let name: String
    private let aliases: String
    private let spelling: String
    private let initials: String

    init(_ id: String, _ title: String, detail: String, icon: String, scope: SearchScope = .actions,
         keywords: String = "", destination: Destination) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.scope = scope
        self.destination = destination
        name = title.lowercased()
        aliases = (detail + " " + keywords).lowercased()
        // Transliterate titles once, never clipboard text or file contents.
        let latin = scope != .clips && scope != .files && !title.utf8.allSatisfy({ $0 < 128 })
            ? title.applyingTransform(.mandarinToLatin, reverse: false)?
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "zh_CN"))
            : nil
        let words = (latin ?? name).lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        spelling = words.joined()
        initials = String(words.compactMap(\.first))
    }

    private func score(_ term: Substring) -> Int? {
        if name == term { return 0 }
        // Explicit shortcuts take precedence over incidental initials (置顶 and 终端 both match zd).
        if name.hasPrefix(term) || (initials == term && aliases.split(whereSeparator: \.isWhitespace).contains(term)) { return 1 }
        if name.contains(term) || initials == term { return 2 }
        if spelling.hasPrefix(term) || initials.hasPrefix(term) { return 3 }
        if aliases.contains(term) { return 4 }
        if spelling.contains(term) { return 5 }
        return nil
    }

    fileprivate static func candidates(_ items: [Self], scope: SearchScope) -> [Self] {
        items.filter {
            scope == $0.scope || (scope == .all && $0.scope != .clips && $0.scope != .files)
        }
    }

    // Live sources (clipboard and Spotlight) always use the current rows.
    static func results(_ items: [Self], query: String, scope: SearchScope) -> [Self] {
        var encoded: Data?
        return rank(candidates(items, scope: scope), query: query, scope: scope, encoded: &encoded)
    }

    fileprivate static func rank(_ candidates: [Self], query: String, scope: SearchScope,
                                 encoded: inout Data?) -> [Self] {
        guard !candidates.isEmpty else { return [] }
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return Array(candidates.prefix(60)) }
        // ClipBuffer already orders by pin and recency. A query only filters that order.
        if scope == .clips {
            return Array(candidates.lazy.filter { item in terms.allSatisfy { item.score($0) != nil } }.prefix(60))
        }
        #if canImport(OrbitCore)
        if scope != .files && CoreConfig.supportsSearch && terms.count <= 64 && candidates.count <= 20_000 {
            // Operation 11 expects [terms, row1, ...]. Reuse the JSON rows while the panel is open.
            if encoded == nil {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .withoutEscapingSlashes
                let rows = candidates.map { [$0.name, $0.spelling, $0.initials, $0.aliases] }
                encoded = try? encoder.encode(rows)
            }
            if let encoded, let tokens = try? JSONEncoder().encode(terms.map(String.init)),
               encoded.count + tokens.count + 1 <= 4 * 1024 * 1024 {
                var data = Data(capacity: encoded.count + tokens.count + 1)
                data.append(0x5b) // [
                data.append(tokens)
                data.append(0x2c) // ,
                data.append(encoded.dropFirst())
                if let output = try? CoreConfig.transform(.searchRank, data),
                   let ids = try? JSONDecoder().decode([Int].self, from: output),
                   ids.allSatisfy({ candidates.indices.contains($0) }) {
                    return ids.map { candidates[$0] }
                }
            }
        }
        #endif
        let ranked = candidates.enumerated().compactMap { index, item -> (Int, Int)? in
            var rank = 0
            for term in terms {
                guard let value = item.score(term) else { return nil }
                rank += value
            }
            return (rank, index)
        }
        return ranked.sorted { $0 < $1 }.prefix(60).map { candidates[$0.1] }
    }

    static func catalog(profile: WheelProfile?, scenes: [SavedScene], plugins: [InstalledPlugin],
                        favorites: [URL]) -> [Self] {
        var items: [Self] = []
        var covered = Set<String>()
        func append(_ action: RingAction, _ detail: String, _ key: String) {
            guard action.kind != .layoutRef, action.kind != .search, action.kind != .scriptRef, action.kind != .unassigned,
                  action.kind != .group, action.validationMessage == nil else { return }
            if action.kind == .scene || action.kind == .plugin { return } // Listed by current name below.
            let identifier = action.kind.rawValue + (action.placement?.rawValue ?? "")
            covered.insert(identifier)
            let aliases = action.placement == .toggleTopmost ? " 取消置顶 zd qxzd" : action.placement == .minimize ? " zxh" : ""
            items.append(Self(key, action.displayName, detail: detail, icon: action.displaySymbol,
                              keywords: action.kind.title + " " + identifier + aliases, destination: .action(action)))
        }
        if let profile {
            for root in profile.actions where root.kind != .search {
                let key = "wheel:" + root.id.uuidString
                if root.kind != .group {
                    append(root, profile.name + " · " + root.kind.title, key)
                }
                // Use the same built-in commands as the wheel. Their generated UUIDs change
                // each time a menu is expanded, so identify them by their parent and command.
                let menu = root.hasBuiltInMenu ? root.forPresentation(plan: nil, displays: 1) : root
                guard menu.hasSubmenu else { continue }
                for child in menu.children ?? [] {
                    let name = root.hasBuiltInMenu ? (child.browserCommand?.rawValue ?? child.captureCommand?.rawValue ?? child.kind.rawValue) : child.id.uuidString
                    append(child, "\(profile.name) › \(root.displayName)", key + ":" + name)
                }
            }
        }
        for (title, page, icon, tags) in [("偏好设置", Page.preferences, "gearshape", "设置 settings"),
                                            ("编辑轮盘", .wheel, "circle.grid.2x2", "分区"),
                                            ("轮盘方案", .profiles, "square.stack", "应用规则"),
                                            ("我的场景", .scenes, "play.rectangle", "场景管理"),
                                            ("本机脚本", .scripts, "terminal", "脚本库 script python zsh"),
                                            ("效率工具", .tools, "square.grid.2x2", "剪贴板历史 收藏夹 最近文件")] {
            items.append(Self("page:" + title, title, detail: "OrbitRing", icon: icon,
                              keywords: tags, destination: .page(page)))
        }
        for url in favorites {
            items.append(Self.file(url, scope: .favorites))
        }
        for scene in scenes {
            let target = scene.id.uuidString
            items.append(Self("scene:" + target, scene.recipe.name, detail: "启动场景", icon: "play.rectangle",
                              destination: .action(RingAction(kind: .scene, target: target))))
        }
        for plugin in plugins where plugin.enabled {
            for command in plugin.manifest.commands {
                let ref = plugin.id + "/" + command.id
                items.append(Self("plugin:" + ref, command.name, detail: "插件 · " + plugin.manifest.name,
                                  icon: "puzzlepiece.extension", keywords: "工作流",
                                  destination: .action(RingAction(kind: .plugin, target: ref))))
            }
        }
        for kind in [ActionKind.terminal, .browser, .captureClipboard, .screenshot, .textTools,
                     .recentFiles, .favorites, .clipboardHistory, .color, .colorHex, .colorRGB, .colorHSL, .recentColors] where !covered.contains(kind.rawValue) {
            append(RingAction(kind: kind), "效率工具", "tool:" + kind.rawValue)
        }
        for placement in WindowPlacement.allCases where !covered.contains("window" + placement.rawValue) {
            append(RingAction(kind: .window, placement: placement), placement.changesState ? "窗口管理" : "窗口管理 · 分屏", "layout:" + placement.rawValue)
        }
        return items
    }

    static func file(_ url: URL, scope: SearchScope) -> Self {
        let entry = ToolEntry.file(url)
        return Self(scope.rawValue + url.absoluteString, entry.title, detail: entry.detail,
                    icon: scope == .favorites ? "star" : "doc", scope: scope, destination: .url(url))
    }

    static func clip(_ clip: Clip) -> Self {
        let entry = ToolEntry.clip(clip)
        let symbol = clip.image == nil ? "doc.on.doc" : "photo"
        return Self("clip:" + entry.id, entry.title, detail: entry.detail, icon: symbol, scope: .clips,
                    keywords: clip.text, destination: .clip(clip.id))
    }

    static func applications(roots: [URL] = [URL(fileURLWithPath: "/Applications"),
                                               URL(fileURLWithPath: "/System/Applications"),
                                               URL(fileURLWithPath: "/System/Applications/Utilities"),
                                               URL.homeDirectory.appendingPathComponent("Applications")]) -> [Self] {
        let manager = FileManager.default
        var seen = Set<String>()
        var apps: [Self] = []
        for directory in roots {
            let urls = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.localizedNameKey],
                                                        options: [.skipsHiddenFiles])
            for url in urls ?? [] where url.pathExtension.lowercased() == "app" {
                if Task.isCancelled { return [] }
                guard let id = Bundle(url: url)?.bundleIdentifier, id != "com.cyrusidea.OrbitRing",
                      seen.insert(id).inserted else { continue }
                let display = manager.displayName(atPath: url.path)
                let name = display.lowercased().hasSuffix(".app") ? String(display.dropLast(4)) : display
                apps.append(Self("app:" + id, name, detail: "应用 · " + url.deletingPathExtension().lastPathComponent,
                                 icon: "app", scope: .apps, keywords: id, destination: .url(url)))
            }
        }
        return apps.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

/// One immutable catalog per panel. Changing scope drops the previous serialization.
/// Selection, hover and pressing Return must not rank the same list again.
final class SearchIndex {
    let items: [SearchItem]
    private var scope: SearchScope?
    private var rows = [SearchItem]()
    private var encoded: Data?
    private var query: String?
    private var hits = [SearchItem]()

    init(_ items: [SearchItem]) {
        self.items = items
    }

    func results(query: String, scope: SearchScope) -> [SearchItem] {
        if self.scope != scope {
            rows = SearchItem.candidates(items, scope: scope)
            encoded = nil
            self.scope = scope
            self.query = nil
        }
        if self.query?.utf8.elementsEqual(query.utf8) != true {
            hits = SearchItem.rank(rows, query: query, scope: scope, encoded: &encoded)
            self.query = query
        }
        return hits
    }
}
