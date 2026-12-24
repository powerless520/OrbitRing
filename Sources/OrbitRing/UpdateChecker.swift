import AppKit

struct ReleaseVersion: Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ value: String) {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]),
              "\(a).\(b).\(c)" == value else { return nil }
        (major, minor, patch) = (a, b, c)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    static let releases = "https://github.com/powerless520/OrbitRing/releases/"
    static func from(tag url: URL) -> ReleaseVersion? {
        let prefix = releases + "tag/v"
        guard url.absoluteString.hasPrefix(prefix) else { return nil }
        return ReleaseVersion(String(url.absoluteString.dropFirst(prefix.count)))
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var checking = false
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.6.0" }

    func check() {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            let alert = NSAlert()
            let page = URL(string: ReleaseVersion.releases + "latest")!
            var target: URL?
            do {
                guard let current = ReleaseVersion(version) else { throw URLError(.cannotParseResponse) }
                let latest = try await Self.query(page)
                if latest > current {
                    alert.messageText = "发现 OrbitRing \(latest)"
                    alert.informativeText = "当前版本 \(current)。可以前往 GitHub 查看说明和下载新版。"
                    target = URL(string: ReleaseVersion.releases + "tag/v\(latest)")
                } else {
                    alert.messageText = "已是最新版本"
                    alert.informativeText = "当前使用 OrbitRing \(current)。"
                }
            } catch {
                alert.messageText = "暂时无法检查更新"
                alert.informativeText = "请检查网络，稍后重试，或直接在 GitHub 查看发布版本。"
                target = page
            }
            NSApp.activate(ignoringOtherApps: true)
            if target != nil { alert.addButton(withTitle: "查看发布页") }
            alert.addButton(withTitle: target == nil ? "好" : "关闭")
            if alert.runModal() == .alertFirstButtonReturn, let target { NSWorkspace.shared.open(target) }
        }
    }

    // Use only the first redirect from GitHub. Never load an update payload.
    static func query(_ url: URL) async throws -> ReleaseVersion {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (300...399).contains(http.statusCode),
              let value = http.value(forHTTPHeaderField: "Location"),
              let destination = URL(string: value, relativeTo: url)?.absoluteURL,
              let release = ReleaseVersion.from(tag: destination) else { throw URLError(.badServerResponse) }
        return release
    }
}
