import SwiftUI

enum Tint: String, Codable, CaseIterable, Identifiable {
    case violet, blue, green, orange, pink
    var id: String { rawValue }

    var colors: (Color, Color) {
        switch self {
        case .violet: return (Color(hex: 0x9982ff), Color(hex: 0x593ced))
        case .blue: return (Color(hex: 0x59c4ff), Color(hex: 0x1461e7))
        case .green: return (Color(hex: 0x3cdabe), Color(hex: 0x00836f))
        case .orange: return (Color(hex: 0xffb04b), Color(hex: 0xe85114))
        case .pink: return (Color(hex: 0xff8fbe), Color(hex: 0xd83489))
        }
    }
    var title: String {
        switch self {
        case .violet: return "紫罗兰"
        case .blue: return "海蓝"
        case .green: return "薄荷"
        case .orange: return "橘红"
        case .pink: return "玫红"
        }
    }
}

struct WheelProfile: Codable, Identifiable, Equatable {
    static let originalID = UUID(uuidString: "5E2D3329-9F14-4A8A-BBB7-AFAE8882ADD1")!
    var id = UUID()
    var name: String
    var actions: [RingAction]

    static func original(actions: [RingAction] = RingAction.defaults) -> Self {
        Self(id: originalID, name: "通用轮盘", actions: actions)
    }

    var hasKeyPress: Bool {
        actions.contains { $0.kind == .keyPress || $0.children?.contains { $0.kind == .keyPress } == true }
    }

    var hasWindowPlacement: Bool {
        actions.contains { $0.kind == .window || $0.children?.contains { $0.kind == .window } == true }
    }

    struct Pending: Equatable {
        let parent: UUID?
        let position: Int
        let id: UUID
    }

    var pending: [Pending] {
        func missing(_ entries: [RingAction], parent: UUID? = nil) -> [Pending] {
            entries.enumerated().compactMap { index, action in
                action.kind == .unassigned ? Pending(parent: parent, position: index, id: action.id) : nil
            }
        }
        return missing(actions) + actions.flatMap { missing($0.children ?? [], parent: $0.id) }
    }

    var isValid: Bool {
        func valid(_ items: [RingAction], root: Bool) -> Bool {
            Configuration.capacity.contains(items.count) &&
            Set(items.map(\.id)).count == items.count &&
            items.allSatisfy {
                $0.kind == .group ? (root && valid($0.children ?? [], root: false)) : ($0.children == nil)
            }
        }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && valid(actions, root: true)
    }
}

struct AppRule: Codable, Identifiable, Equatable {
    var id: String    // macOS bundle identifier
    var name: String
    var profileID: UUID?  // nil means the gesture is disabled in this app.
}

enum AppRuleMode: Equatable {
    case inherit, disabled, bound(UUID)
}

struct Configuration: Codable, Equatable {
    static let capacity = 3...8
    var profiles: [WheelProfile] = [.original()]
    var defaultID = WheelProfile.originalID
    var rules: [AppRule] = []
    var quickFlick = false
    private var gestureSettings: GestureSettings?
    var gestures: GestureSettings {
        get { gestureSettings ?? GestureSettings() }
        set { gestureSettings = newValue == GestureSettings() ? nil : newValue }
    }
    var haptics = false
    var trigger: TriggerKey = .option
    var delay: Double = 0.22
    var size: Double = 330
    var tint: Tint = .violet
    var sound = true
    var theme: SoundTheme = .glass
    var volume = 0.42
    var enabled = true
    // Keep legacy layouts decodable without changing their saved appearance.
    private var appearance: RingLook?
    var look: RingLook {
        get { appearance ?? RingLook() }
        set { appearance = newValue == RingLook() ? nil : newValue }
    }

    var defaultIndex: Int { profiles.firstIndex(where: { $0.id == defaultID }) ?? 0 }
    var actions: [RingAction] {
        get { profiles[defaultIndex].actions }
        set { profiles[defaultIndex].actions = newValue }
    }

    func ruleMode(for bundle: String?) -> AppRuleMode {
        guard let bundle, let rule = rules.first(where: { $0.id == bundle }) else { return .inherit }
        guard let target = rule.profileID else { return .disabled }
        return profiles.contains { $0.id == target } ? .bound(target) : .inherit
    }

    func profile(for bundle: String?) -> WheelProfile? {
        switch ruleMode(for: bundle) {
        case .inherit: return profiles[defaultIndex]
        case .disabled: return nil
        case .bound(let target): return profiles.first(where: { $0.id == target })
        }
    }

    mutating func removeProfile(_ id: UUID) {
        guard profiles.count > 1, id != defaultID else { return }
        rules.removeAll { $0.profileID == id }
        profiles.removeAll { $0.id == id }
    }

    private struct Legacy: Decodable {
        let actions: [RingAction]
        let trigger: TriggerKey
        let delay: Double
        let size: Double
        let tint: Tint
        let sound: Bool
        let theme: SoundTheme
        let volume: Double
        let enabled: Bool
    }

    private static let storageKey = "orbit.configuration.v10"
    static func load(from defaults: UserDefaults = .standard) -> Self {
        var config = Self()
        let keys = [storageKey, "orbit.configuration.v9", "orbit.configuration.v8", "orbit.configuration.v7", "orbit.configuration.v6",
                    "orbit.configuration.v5", "orbit.configuration.v4", "orbit.configuration.v3"]
        let current = keys.lazy.compactMap { defaults.data(forKey: $0) }.first
        if let data = current ?? defaults.data(forKey: "orbit.configuration.v2") {
            guard let stored = try? JSONDecoder().decode(Self.self, from: data) else { return config }
            config = stored
        } else if let data = defaults.data(forKey: "orbit.configuration.v1"),
                  let old = try? JSONDecoder().decode(Legacy.self, from: data) {
            config.actions = old.actions
            config.trigger = old.trigger
            config.delay = old.delay
            config.size = old.size
            config.tint = old.tint
            config.sound = old.sound
            config.theme = old.theme
            config.volume = old.volume
            config.enabled = old.enabled
        }
        guard !config.profiles.isEmpty, config.profiles.allSatisfy(\.isValid),
              Set(config.profiles.map(\.id)).count == config.profiles.count,
              config.profiles.contains(where: { $0.id == config.defaultID }),
              Set(config.rules.map(\.id)).count == config.rules.count else { return Self() }
        if current == nil {
            for i in config.profiles.indices {
                config.profiles[i].actions = config.profiles[i].actions.map { $0.upgradingLegacyBrowser() }
            }
        }
        config.delay = min(0.6, max(0.1, config.delay))
        config.size = min(440, max(260, config.size))
        config.volume = min(1, max(0, config.volume))
        config.look.normalize()
        config.gestures.normalize()
        return config
    }

    func save(to defaults: UserDefaults = .standard) {
        if let encoded = try? JSONEncoder().encode(self) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    mutating func move(_ index: Int, by offset: Int) -> Int {
        guard actions.indices.contains(index) else { return 0 }
        let destination = (index + offset % actions.count + actions.count) % actions.count
        actions.swapAt(index, destination)
        return destination
    }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    static let ink = Color(hex: 0x1d1c31)
    static let secondaryInk = Color(hex: 0x6f7087)
    static let accent = Color(hex: 0x6547ec)
    static let line = Color(hex: 0xe5e5ee)
    static let faint = Color(hex: 0xf6f6fa)
}

extension TriggerKey {
    private var parts: [(String, String)] {
        var result: [(String, String)] = []
        if flags.contains(.maskControl) { result.append(("⌃", "Ctrl")) }
        if flags.contains(.maskAlternate) { result.append(("⌥", "Opt")) }
        if flags.contains(.maskShift) { result.append(("⇧", "Shift")) }
        if flags.contains(.maskCommand) { result.append(("⌘", "Cmd")) }
        return result
    }
    var glyph: String {
        if let button { return "M" + String(button + 1) }
        return parts.map { $0.0 }.joined()
    }
    var label: String {
        switch self {
        case .option: return "Option"
        case .control: return "Control"
        case .middle: return "中键"
        case .side1: return "侧键 1"
        case .side2: return "侧键 2"
        default: return parts.map { $0.1 }.joined(separator: " + ")
        }
    }
}
