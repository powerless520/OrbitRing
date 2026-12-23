import AVFoundation

enum SoundSlot: String, Codable, CaseIterable, Identifiable, Sendable {
    case open, hover, confirm, cancel
    var id: String { rawValue }
    var title: String {
        switch self {
        case .open: return "唤出轮盘"
        case .hover: return "切换分区"
        case .confirm: return "确认选择"
        case .cancel: return "取消操作"
        }
    }
    var icon: String {
        switch self {
        case .open: return "circle.grid.2x2"
        case .hover: return "cursorarrow.motionlines"
        case .confirm: return "checkmark.circle"
        case .cancel: return "xmark.circle"
        }
    }
    var limit: Double { self == .hover ? 0.5 : 2 }
}

struct CustomClip: Codable, Equatable, Sendable {
    let name: String
    let data: Data
}

/// Files are copied into a local per-event archive. Profile exports contain no audio or file paths.
struct SoundLibrary {
    static let byteLimit = 2 * 1024 * 1024
    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appendingPathComponent("OrbitRing/Sounds", isDirectory: true)) {
        self.folder = folder
    }

    enum Issue: LocalizedError {
        case size, unreadable, duration(SoundSlot)
        var errorDescription: String? {
            switch self {
            case .size: return "音频文件不能超过 2 MB。"
            case .unreadable: return "无法读取这个音频，请尝试 WAV、AIFF、MP3 或 M4A 文件。"
            case .duration(let slot): return "「\(slot.title)」音效最长 \(slot == .hover ? "0.5" : "2") 秒，请使用更短的片段。"
            }
        }
    }

    private func target(_ slot: SoundSlot) -> URL {
        folder.appendingPathComponent(slot.rawValue + ".plist")
    }

    static func validate(_ data: Data, for slot: SoundSlot) throws {
        guard data.count <= byteLimit else { throw Issue.size }
        guard !data.isEmpty, let player = try? AVAudioPlayer(data: data),
              player.duration.isFinite, player.duration > 0 else { throw Issue.unreadable }
        guard player.duration <= slot.limit else { throw Issue.duration(slot) }
    }

    func store(_ source: URL, for slot: SoundSlot) throws -> CustomClip {
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw Issue.unreadable }
        guard (info.fileSize ?? 0) <= Self.byteLimit else { throw Issue.size }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.byteLimit + 1) ?? Data()
        try Self.validate(data, for: slot)
        let clip = CustomClip(name: source.lastPathComponent, data: data)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(clip).write(to: target(slot), options: .atomic)
        return clip
    }

    func load() -> [SoundSlot: CustomClip] {
        var result: [SoundSlot: CustomClip] = [:]
        for slot in SoundSlot.allCases {
            let file = target(slot)
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.byteLimit + 4096,
                  let bytes = try? Data(contentsOf: file),
                  let clip = try? PropertyListDecoder().decode(CustomClip.self, from: bytes),
                  (try? Self.validate(clip.data, for: slot)) != nil else { continue }
            result[slot] = clip
        }
        return result
    }

    func reset(_ slot: SoundSlot) throws {
        let file = target(slot)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
