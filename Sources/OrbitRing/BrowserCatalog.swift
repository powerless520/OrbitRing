import AppKit

struct InstalledBrowser: Identifiable, Equatable {
    static let safariID = "com.apple.Safari"
    let id: String
    let name: String
    let url: URL

    static func read(_ url: URL) -> Self? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        let types = bundle.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard supportsWeb(schemes) else { return nil }
        let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let name = display ?? url.deletingPathExtension().lastPathComponent
        return Self(id: id, name: name, url: url)
    }

    static func supportsWeb(_ schemes: [String]) -> Bool {
        Set(schemes.map { $0.lowercased() }).isSuperset(of: ["http", "https"])
    }

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 255 &&
            id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || [45, 46, 95].contains($0) }
    }
}

struct BrowserCatalog {
    let installed: [InstalledBrowser]
    let system: InstalledBrowser?
    var systemDescription: String { system.map { "跟随系统 · \($0.name)" } ?? "跟随系统" }

    enum Destination: Equatable {
        case launch(URL)
        case web(URL, using: URL?)
    }

    enum Failure: LocalizedError {
        case unavailable(String)
        case noDefault
        case invalid
        var errorDescription: String? {
            switch self {
            case .unavailable(let id): return "找不到指定的浏览器「\(id)」，请在轮盘编辑器中重新选择。"
            case .noDefault: return "未找到系统默认浏览器，请在轮盘编辑器中指定一个已安装的浏览器。"
            case .invalid: return "此分区的浏览器设置或网址无效。"
            }
        }
    }

    init(candidates: [InstalledBrowser] = [], system: InstalledBrowser? = nil) {
        self.system = system
        var seen = Set<String>()
        let all = (system.map { [$0] } ?? []) + candidates
        installed = all.filter { browser in
            guard InstalledBrowser.validID(browser.id) else { return false }
            if browser.id != system?.id {
                let path = browser.url.path
                // Avoid dev tools' cached test browsers and embedded app helpers.
                guard !path.contains("/Library/Caches/"), !path.contains(".app/Contents/"),
                      !browser.url.pathComponents.contains(where: { $0.hasPrefix(".") }) else { return false }
            }
            return seen.insert(browser.id).inserted
        }.sorted {
            if $0.id == InstalledBrowser.safariID { return $1.id != InstalledBrowser.safariID }
            if $1.id == InstalledBrowser.safariID { return false }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Launch Services only resolves registered handlers. The probe URL is never opened.
    private static let probe = URL(string: "https://example.invalid/")!

    @MainActor private static func candidates() -> [URL] {
        let workspace = NSWorkspace.shared
        var urls = workspace.urlsForApplications(toOpen: probe)
        if let safari = workspace.urlForApplication(withBundleIdentifier: InstalledBrowser.safariID) {
            urls.insert(safari, at: 0)
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    @MainActor static func discover() -> Self {
        let system = NSWorkspace.shared.urlForApplication(toOpen: probe).flatMap(InstalledBrowser.read)
        return Self(candidates: candidates().filter { $0 != system?.url }.compactMap(InstalledBrowser.read), system: system)
    }

    @MainActor static func resolve(_ action: RingAction) async throws -> Destination {
        guard action.kind.usesBrowser, action.validationMessage == nil else { throw Failure.invalid }
        // A system-routed URL needs no browser discovery. Keep bundle I/O off the UI thread.
        if action.browserID == nil, let web = action.websiteURL, action.kind == .website {
            return .web(web, using: nil)
        }
        let systemURL = NSWorkspace.shared.urlForApplication(toOpen: probe)
        let urls = action.browserID == nil ? [] : candidates()
        return try await Task.detached(priority: .userInitiated) {
            try resolve(action, systemURL: systemURL, candidates: urls, read: InstalledBrowser.read)
        }.value
    }

    static func resolve(_ action: RingAction, systemURL: URL?, candidates: [URL],
                        read: (URL) -> InstalledBrowser?) throws -> Destination {
        guard action.kind.usesBrowser, action.validationMessage == nil else { throw Failure.invalid }
        if action.browserID == nil && action.kind == .website { return try Self().destination(for: action) }
        let system = systemURL.flatMap(read)
        if let id = action.browserID, id != system?.id {
            for url in candidates where url != systemURL {
                guard let app = read(url), app.id == id else { continue }
                let match = Self(candidates: [app], system: system)
                if match.browser(id: id) != nil { return try match.destination(for: action) }
            }
            throw Failure.unavailable(id)
        }
        return try Self(system: system).destination(for: action)
    }

    func browser(id: String?) -> InstalledBrowser? {
        guard let id else { return system }
        return installed.first { $0.id == id }
    }

    func destination(for action: RingAction) throws -> Destination {
        guard action.kind.usesBrowser, action.validationMessage == nil else { throw Failure.invalid }
        let selected = browser(id: action.browserID)
        if let id = action.browserID, selected == nil { throw Failure.unavailable(id) }
        if action.kind == .browser {
            guard let selected else { throw Failure.noDefault }
            return .launch(selected.url)
        }
        guard let web = action.websiteURL else { throw Failure.invalid }
        // Pass nil for the system choice so macOS can apply its own URL-specific routing.
        return .web(web, using: action.browserID == nil ? nil : selected?.url)
    }
}
