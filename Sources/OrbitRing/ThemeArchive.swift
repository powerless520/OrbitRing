import Foundation

/// Appearance presets are intentionally independent of wheel profiles, audio files and volume.
struct ThemeArchive: Codable, Equatable, Identifiable {
    static let limit = 16 * 1024
    let format: String
    let version: Int
    let theme: WheelTheme
    let tint: Tint
    let customRGB: Int?
    let motion: Entrance
    let durationMS: Int
    let frostPercent: Int
    let soundTheme: SoundTheme

    var id: String { "\(theme.rawValue)-\(tint.rawValue)-\(customRGB ?? -1)-\(motion.rawValue)-\(durationMS)-\(frostPercent)-\(soundTheme.rawValue)" }

    enum Issue: LocalizedError {
        case size, unsupported, parameters
        var errorDescription: String? {
            switch self {
            case .size: return "请选择不超过 16 KB 的主题文件。"
            case .unsupported: return "无法识别主题。请使用 OrbitRing 主题 JSON，轮盘方案请在「轮盘方案」页导入。"
            case .parameters: return "主题的颜色、不透明度或动画时长超出范围。"
            }
        }
    }

    init(_ config: Configuration) {
        format = "OrbitRingTheme"
        version = 1
        let look = config.look
        theme = look.theme
        tint = config.tint
        customRGB = look.customRGB
        motion = look.motion
        durationMS = Int((look.duration * 1000).rounded())
        frostPercent = Int((look.frost * 100).rounded())
        soundTheme = config.theme
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func read(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) <= limit else { throw Issue.size }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: limit + 1) ?? Data())
    }

    static func decode(_ data: Data) throws -> Self {
        guard !data.isEmpty, data.count <= limit else { throw Issue.size }
        guard let archive = try? JSONDecoder().decode(Self.self, from: data) else { throw Issue.unsupported }
        try archive.validate()
        return archive
    }

    private func validate() throws {
        guard format == "OrbitRingTheme", version == 1 else { throw Issue.unsupported }
        guard (80...320).contains(durationMS), (38...92).contains(frostPercent),
              customRGB.map({ (0...0xffffff).contains($0) }) ?? true else { throw Issue.parameters }
    }

    func applying(to current: Configuration) -> Configuration {
        var copy = current
        copy.tint = tint
        copy.theme = soundTheme
        copy.look = RingLook(theme: theme, motion: motion, duration: Double(durationMS) / 1000,
                             frost: Double(frostPercent) / 100, customRGB: customRGB)
        return copy
    }
}
