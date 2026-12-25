import AppKit
import ImageIO
import UniformTypeIdentifiers

enum SectorIconMode: String, Codable, CaseIterable {
    case native, minimal, custom

    var title: String {
        switch self {
        case .native: return "原生"
        case .minimal: return "极简"
        case .custom: return "自定义"
        }
    }
}

enum SectorIconSource: Hashable, Sendable {
    case app(String)
    case folder(String)
    case browser(String?)
    case terminal(String)
    case custom(UUID)
}

extension RingAction {
    var effectiveIconMode: SectorIconMode {
        if let iconMode { return iconMode }
        if symbol.isEmpty && (kind == .application || (kind.usesBrowser && browserID != nil)) {
            return .native
        }
        return .minimal
    }

    var supportsNativeIcon: Bool {
        switch kind {
        case .application, .folder, .terminal, .browser, .website, .trash, .shortcut, .screenshot, .captureClipboard: return true
        default: return false
        }
    }

    var iconSource: SectorIconSource? {
        switch effectiveIconMode {
        case .minimal: return nil
        case .custom: return customIconID.map(SectorIconSource.custom)
        case .native:
            switch kind {
            case .application, .folder:
                let path = target.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !path.isEmpty, validationMessage == nil else { return nil }
                return kind == .application ? .app(path) : .folder(path)
            case .screenshot, .captureClipboard: return .app("/System/Applications/Utilities/Screenshot.app")
            case .terminal:
                return .terminal(terminalID ?? UserDefaults.standard.string(forKey: TerminalApp.defaultKey) ?? TerminalApp.systemID)
            case .browser, .website: return .browser(browserID)
            case .trash: return .folder(URL.trashDirectory.path)
            case .shortcut: return .app("/System/Applications/Shortcuts.app")
            default: return nil
            }
        }
    }

    mutating func useMinimalIcon(_ name: String) {
        symbol = name
        iconMode = .minimal
    }

    mutating func useCustomIcon(_ id: UUID) {
        customIconID = id
        iconMode = .custom
    }

    mutating func resetIcon() {
        symbol = ""
        iconMode = nil
        customIconID = nil
    }
}

/// The configuration contains only an opaque ID. Imports are re-encoded without source metadata.
struct SectorIconLibrary: Sendable {
    static let standard: Self = {
        #if DEBUG
        if CommandLine.arguments.contains("--render-ui") {
            return Self(folder: URL(fileURLWithPath: ".build/demo-icons", isDirectory: true))
        }
        #endif
        return Self(folder: URL.applicationSupportDirectory.appendingPathComponent("OrbitRing/Icons", isDirectory: true))
    }()
    static let pixels = 96
    static let maxBytes = 8 * 1024 * 1024
    let folder: URL

    enum Issue: LocalizedError {
        case format, size, unreadable
        var errorDescription: String? {
            switch self {
            case .format: return "请选择本机的 PNG、ICNS 或应用程序（.app）。"
            case .size: return "请选择不超过 8 MB、宽高各不超过 4096 像素的图片。"
            case .unreadable: return "读取图标失败，请确认文件完整且可访问。"
            }
        }
    }

    private func file(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("png")
    }

    func store(_ url: URL) throws -> UUID {
        guard url.isFileURL else { throw Issue.format }
        let bitmap: CGImage
        switch url.pathExtension.lowercased() {
        case "app":
            guard let image = Self.native(url, application: true) else { throw Issue.unreadable }
            bitmap = image
        case "png", "icns":
            bitmap = try Self.thumbnail(url)
        default: throw Issue.format
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw Issue.unreadable }
        CGImageDestinationAddImage(dest, bitmap, nil)
        guard CGImageDestinationFinalize(dest) else { throw Issue.unreadable }
        let id = UUID()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (data as Data).write(to: file(id), options: .atomic)
        return id
    }

    func remove(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }

    func image(for source: SectorIconSource) -> CGImage? {
        switch source {
        case .custom(let id): return try? Self.thumbnail(file(id))
        case .app(let path), .folder(let path):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            if case .app = source { return Self.native(url, application: true) }
            return Self.native(url, application: false)
        case .terminal(let id):
            guard let terminal = TerminalApp.lookup(id) else { return nil }
            return Self.native(terminal.url, application: true)
        case .browser(let id):
            let url: URL?
            if let id {
                guard InstalledBrowser.validID(id) else { return nil }
                url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            } else {
                // Resolve the registered handler without opening the URL.
                url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.invalid/")!)
            }
            guard let url, let browser = InstalledBrowser.read(url), id == nil || browser.id == id else { return nil }
            return Self.native(url, application: true)
        }
    }

    private static func native(_ url: URL, application: Bool) -> CGImage? {
        guard url.isFileURL,
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        if application {
            guard url.pathExtension.lowercased() == "app", Bundle(url: url)?.bundleIdentifier != nil else { return nil }
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return scaled(cg)
    }

    private static func thumbnail(_ url: URL) throws -> CGImage {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw Issue.format }
        guard let length = info.fileSize, length <= maxBytes else { throw Issue.size }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard bytes.count <= maxBytes else { throw Issue.size }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              type == (url.pathExtension.lowercased() == "icns" ? UTType.icns : .png).identifier
        else { throw Issue.format }
        let count = CGImageSourceGetCount(source)
        guard count > 0, count <= 64 else { throw Issue.unreadable }
        var best = 0, bestSide = 0
        for i in 0..<(type == UTType.icns.identifier ? count : 1) {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0 else { continue }
            guard max(width, height) <= 4096 else { throw Issue.size }
            let side = max(width, height)
            if bestSide < pixels ? side > bestSide : (side >= pixels && side < bestSide) {
                best = i
                bestSide = side
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard bestSide > 0, let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, best, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, best) == .statusComplete,
              let image = scaled(thumbnail) else { throw Issue.unreadable }
        return image
    }

    private static func scaled(_ bitmap: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: pixels * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let side = CGFloat(pixels)
        let scale = side / CGFloat(max(bitmap.width, bitmap.height))
        let w = CGFloat(bitmap.width) * scale, h = CGFloat(bitmap.height) * scale
        context.interpolationQuality = .high
        context.draw(bitmap, in: CGRect(x: (side-w)/2, y: (side-h)/2, width: w, height: h))
        return context.makeImage()
    }
}
