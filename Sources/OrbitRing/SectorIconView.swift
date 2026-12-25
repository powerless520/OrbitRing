import SwiftUI

/// NSCache can evict under pressure. A view only holds the thumbnail it is currently showing.
@MainActor
final class SectorIconCache: ObservableObject {
    static let shared = SectorIconCache()

    private final class Entry {
        let image: CGImage?
        let expires: TimeInterval
        init(image: CGImage?, lifetime: TimeInterval) {
            self.image = image
            expires = ProcessInfo.processInfo.systemUptime + lifetime
        }
    }

    private let memory = NSCache<NSString, Entry>()
    private let load: @Sendable (SectorIconSource) -> CGImage?
    private var requests: [SectorIconSource: Task<CGImage?, Never>] = [:]
    @Published private(set) var revision = 0

    init(load: @escaping @Sendable (SectorIconSource) -> CGImage? = { SectorIconLibrary.standard.image(for: $0) }) {
        self.load = load
        memory.countLimit = 48
        memory.totalCostLimit = 2 * 1024 * 1024
    }

    private func key(_ source: SectorIconSource) -> NSString {
        switch source {
        case .terminal(let id): return "terminal:\(id)" as NSString
        case .custom(let id): return "image:\(id)" as NSString
        case .app(let path): return "app:\(path)" as NSString
        case .folder(let path): return "folder:\(path)" as NSString
        case .browser(let id): return "web:\(id ?? "")" as NSString
        }
    }

    func cached(_ source: SectorIconSource) -> CGImage? {
        guard let entry = memory.object(forKey: key(source)),
              entry.expires > ProcessInfo.processInfo.systemUptime else { return nil }
        return entry.image
    }

    func image(_ source: SectorIconSource) async -> CGImage? {
        if let entry = memory.object(forKey: key(source)),
           entry.expires > ProcessInfo.processInfo.systemUptime { return entry.image }
        if let request = requests[source] { return await request.value }
        let request = Task.detached(priority: .userInitiated) { [load] in
            autoreleasepool { load(source) }
        }
        requests[source] = request
        let image = await request.value
        guard requests[source] == request else { return nil }
        requests[source] = nil
        let entry = Entry(image: image, lifetime: image == nil ? 5 : 60)
        memory.setObject(entry, forKey: key(source), cost: image.map { $0.bytesPerRow * $0.height } ?? 0)
        return image
    }

    func refresh(_ source: SectorIconSource) {
        guard requests[source] != nil || memory.object(forKey: key(source)) != nil else { return }
        requests.removeValue(forKey: source)?.cancel()
        memory.removeObject(forKey: key(source))
        revision &+= 1
    }
}

struct SectorIconView: View {
    let action: RingAction
    let size: CGFloat
    let tint: Color
    var weight: Font.Weight = .medium

    var body: some View {
        if let source = action.iconSource {
            LoadedIcon(source: source, side: size * 1.38) { fallback }
                .id(source)
        } else { fallback }
    }

    private var fallback: some View {
        Image(systemName: action.displaySymbol)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(tint)
    }
}

private struct LoadedIcon<Fallback: View>: View {
    let source: SectorIconSource
    let side: CGFloat
    @ViewBuilder let fallback: () -> Fallback
    @ObservedObject private var cache = SectorIconCache.shared
    @State private var loaded: CGImage?

    var body: some View {
        Group {
            if let image = loaded ?? cache.cached(source) {
                Image(decorative: image, scale: 1)
                    .renderingMode(.original)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: side, height: side)
            } else { fallback() }
        }
        .task(id: cache.revision) {
            let image = await cache.image(source)
            if !Task.isCancelled { loaded = image }
        }
    }
}
