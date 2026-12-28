import Foundation

/// File names only. Each panel owns its query, independently of the Recent Files browser.
@MainActor
final class SearchFiles: NSObject, ObservableObject {
    @Published private(set) var matches: [SearchItem] = []
    @Published private(set) var status = ""
    private(set) var input = ""
    private var current: NSMetadataQuery?
    private var pending: Task<Void, Never>?
    private let roots: [URL]

    init(roots: [URL] = RecentDocument.roots) { self.roots = roots }

    static func allowed(_ url: URL, roots: [URL] = RecentDocument.roots) -> Bool {
        let path = url.standardizedFileURL
        guard path.isFileURL, !path.hasDirectoryPath,
              roots.contains(where: { path.path.hasPrefix($0.standardizedFileURL.path + "/") }) else { return false }
        return !path.pathComponents.contains { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".app") }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        if let current {
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: current)
            current.stop()
        }
        current = nil
    }

    func update(_ input: String) {
        stop()
        self.input = input
        matches = []
        status = ""
        let terms = input.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return }
        status = "正在搜索文件名…"
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            self?.start(terms.map(String.init))
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.finish(timedOut: true)
        }
    }

    private func start(_ terms: [String]) {
        let query = NSMetadataQuery()
        query.searchScopes = roots.map(\.path)
        let filters = terms.map { NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, $0) }
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: filters + [
            NSPredicate(format: "NOT (kMDItemContentTypeTree == 'public.folder')")
        ])
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        current = query
        NotificationCenter.default.addObserver(self, selector: #selector(finished(_:)),
            name: .NSMetadataQueryDidFinishGathering, object: query)
        if !query.start() {
            stop()
            status = "无法查询 Spotlight，请检查索引和文件访问权限。"
        }
    }

    @objc private func finished(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === current else { return }
        finish(timedOut: false)
    }

    private func finish(timedOut: Bool) {
        guard let current else { return }
        current.disableUpdates()
        var seen = Set<URL>()
        var items: [SearchItem] = []
        for i in 0..<min(300, current.resultCount) {
            guard let item = current.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let url = URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
            guard Self.allowed(url, roots: roots), seen.insert(url).inserted else { continue }
            items.append(.file(url, scope: .files))
            if items.count == 60 { break }
        }
        stop()
        matches = items
        status = timedOut && items.isEmpty ? "Spotlight 查询超时，请缩小搜索范围。" : ""
    }
}
