import AppKit
import ServiceManagement

enum ToolSection: String, CaseIterable, Identifiable {
    case favorites, recent, clipboard
    var id: String { rawValue }
    var title: String {
        switch self {
        case .favorites: return "收藏夹"
        case .recent: return "最近文件"
        case .clipboard: return "剪贴板历史"
        }
    }
    var icon: String {
        switch self {
        case .favorites: return "star"
        case .recent: return "clock"
        case .clipboard: return "list.clipboard"
        }
    }
}

enum ToolEntry: Equatable, Identifiable {
    case file(URL)
    case clip(Clip)
    var id: String {
        switch self {
        case .file(let url): return url.absoluteString
        case .clip(let clip): return clip.id.uuidString
        }
    }
    var title: String {
        switch self {
        case .file(let url):
            if url.isFileURL {
                if url.pathExtension.lowercased() == "app" { return url.deletingPathExtension().lastPathComponent }
                return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
            }
            return url.host ?? url.absoluteString
        case .clip(let clip):
            return String(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
                .components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: "  ")
        }
    }
    var detail: String {
        switch self {
        case .file(let url): return url.isFileURL ? (url.path as NSString).abbreviatingWithTildeInPath : url.absoluteString
        case .clip(let clip):
            let size = clip.image.map { ByteCountFormatter.string(fromByteCount: Int64($0.data.count), countStyle: .file) }
                ?? "\(clip.text.count) 字符"
            return "\(clip.kind.rawValue) · \(clip.date.formatted(date: .omitted, time: .shortened))  ·  \(size)"
        }
    }
    var button: String {
        switch self {
        case .file: return "打开"
        case .clip: return "复制"
        }
    }
    func matches(_ text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        switch self {
        case .file: return title.localizedCaseInsensitiveContains(query) || detail.localizedCaseInsensitiveContains(query)
        case .clip(let clip): return clip.text.localizedCaseInsensitiveContains(query) || detail.localizedCaseInsensitiveContains(query)
        }
    }
}

struct FavoriteList: Equatable {
    private(set) var urls: [URL] = []
    static let key = "orbit.favorites.v1"
    static let limit = 100

    init(defaults: UserDefaults? = nil) {
        let values = defaults?.stringArray(forKey: Self.key) ?? []
        for value in values.reversed() {
            if let url = URL(string: value) { _ = add(url) }
        }
    }

    func save(_ defaults: UserDefaults?) { defaults?.set(urls.map(\.absoluteString), forKey: Self.key) }

    static func normalize(_ url: URL) -> URL? {
        if url.isFileURL {
            guard url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
            return url.standardizedFileURL
        }
        return RingAction(kind: .website, target: url.absoluteString).websiteURL
    }

    mutating func add(_ url: URL) -> Bool {
        guard let url = Self.normalize(url), urls.count < Self.limit, !urls.contains(url) else { return false }
        urls.insert(url, at: 0)
        return true
    }
    mutating func remove(_ url: URL) { urls.removeAll { $0 == url } }
    mutating func pin(_ url: URL) {
        guard let index = urls.firstIndex(of: url) else { return }
        let item = urls.remove(at: index)
        urls.insert(item, at: 0)
    }
}

struct RecentDocument {
    let url: URL
    let lastUsed: Date
    static let roots = [URL.desktopDirectory, URL.documentsDirectory, URL.downloadsDirectory]
    static let maximum = 30

    static func makeQuery(roots: [URL] = roots, now: Date = Date()) -> NSMetadataQuery {
        let search = NSMetadataQuery()
        search.searchScopes = roots.map(\.path)
        let cutoff = now.addingTimeInterval(-30 * 86400)
        search.predicate = NSPredicate(format:
            "kMDItemLastUsedDate >= %@ AND (kMDItemContentTypeTree == 'public.content' OR kMDItemContentTypeTree == 'com.adobe.pdf') AND NOT (kMDItemContentTypeTree == 'public.folder')",
            cutoff as NSDate)
        search.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        return search
    }

    static func select(_ entries: [Self], roots: [URL] = roots, now: Date = Date()) -> [URL] {
        var seen = Set<URL>()
        let cutoff = now.addingTimeInterval(-30 * 86400)
        let folders = roots.map { $0.standardizedFileURL.path + "/" }
        let sorted = entries.filter { $0.lastUsed >= cutoff && $0.lastUsed <= now }.sorted { $0.lastUsed > $1.lastUsed }
        return Array(sorted.compactMap { entry -> URL? in
            let url = entry.url.standardizedFileURL
            guard url.isFileURL, folders.contains(where: { url.path.hasPrefix($0) }),
                  !url.pathComponents.contains(where: { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".app") }),
                  !url.hasDirectoryPath, seen.insert(url).inserted else { return nil }
            return url
        }.prefix(maximum))
    }
}

@MainActor
final class Toolbox: NSObject, ObservableObject {
    let clipboard: ClipboardHistory
    private let defaults: UserDefaults?
    @Published var section: ToolSection = .favorites
    @Published var showingText = false
    @Published private(set) var automaticSelection: Bool
    var previewText: ((@escaping (TextOperation) -> Void) -> Void)?

    func setAutomaticSelection(_ active: Bool) {
        automaticSelection = active
        defaults?.set(active, forKey: "orbit.text.automatic")
    }
    @Published private(set) var favorites: FavoriteList {
        didSet { favorites.save(defaults) }
    }
    @Published private(set) var recent: [URL] = []
    @Published private(set) var loading = false
    @Published private(set) var recentError: String?
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published var loginError: String?
    @Published var error: String?
    private var query: NSMetadataQuery?
    private var timeout: DispatchWorkItem?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        self.automaticSelection = defaults?.bool(forKey: "orbit.text.automatic") ?? false
        self.clipboard = ClipboardHistory(defaults: defaults)
        self.favorites = FavoriteList(defaults: defaults)
        super.init()
    }

    func start() {
        guard defaults != nil else { return }
        clipboard.start()
        refreshLogin()
    }

    func stop() {
        clipboard.stop()
        cancelQuery()
    }

    func refreshLogin() {
        guard defaults != nil else { return }
        loginStatus = SMAppService.mainApp.status
    }

    func setLogin(_ enabled: Bool) {
        guard defaults != nil else { return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "请将 OrbitRing 放入「应用程序」后再试。\n\(error.localizedDescription)"
        }
        refreshLogin()
    }

    func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    @discardableResult
    func collect(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        var next = favorites
        var added = 0
        for url in urls.reversed() {
            if next.add(url) { added += 1 }
        }
        if next != favorites { favorites = next }
        if added < urls.count {
            if next.urls.count >= FavoriteList.limit {
                error = "收藏夹最多可保存 \(FavoriteList.limit) 项，未添加超出上限的内容。"
            } else if added == 0 {
                error = "所选项目已收藏或地址无效。网址仅支持 HTTP 和 HTTPS。"
            }
        }
        return added > 0
    }

    func remove(_ url: URL) { favorites.remove(url) }
    func pin(_ url: URL) { favorites.pin(url) }

    func chooseFiles() {
        let picker = NSOpenPanel()
        picker.prompt = "收藏"
        picker.allowsMultipleSelection = true
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        if picker.runModal() == .OK { collect(picker.urls) }
    }

    func open(_ url: URL, completion: @escaping () -> Void) {
        guard let target = FavoriteList.normalize(url), favorites.urls.contains(target) || recent.contains(target) else {
            error = "项目已失效，请刷新列表。"
            return
        }
        Task {
            do {
                try await NSWorkspace.shared.open(target, configuration: NSWorkspace.OpenConfiguration())
                completion()
            } catch {
                self.error = "打不开「\(ToolEntry.file(url).title)」。文件可能已移动，或当前应用没有访问权限。"
            }
        }
    }

    func cancelQuery() {
        timeout?.cancel()
        timeout = nil
        if let query {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
            query.stop()
        }
        query = nil
        loading = false
    }

    func refreshRecent() {
        // Only an explicit visit to Recent Files triggers a Spotlight metadata query.
        guard defaults != nil else { return }
        cancelQuery()
        recentError = nil
        loading = true
        let search = RecentDocument.makeQuery()
        query = search
        NotificationCenter.default.addObserver(self, selector: #selector(finished(_:)),
            name: .NSMetadataQueryDidFinishGathering, object: search)
        if !search.start() { failedQuery(); return }
        guard search === query else { return }
        let limit = DispatchWorkItem { [weak self, weak search] in
            guard let self, let search, search === self.query else { return }
            if search.resultCount > 0 { self.takeResults(search) } else { self.failedQuery() }
        }
        timeout = limit
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: limit)
    }

    @objc private func finished(_ note: Notification) {
        guard let found = note.object as? NSMetadataQuery, found === query else { return }
        takeResults(found)
    }

    private func takeResults(_ search: NSMetadataQuery) {
        search.disableUpdates()
        let rows = (0..<min(search.resultCount, 300)).compactMap { index -> RecentDocument? in
            guard let item = search.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                  let date = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date else { return nil }
            return RecentDocument(url: URL(fileURLWithPath: path, isDirectory: false), lastUsed: date)
        }
        recent = RecentDocument.select(rows)
        cancelQuery()
    }

    private func failedQuery() {
        cancelQuery()
        recent = []
        recentError = "未能获取 Spotlight 结果，请检查索引或文件访问权限后重试。"
    }
}
