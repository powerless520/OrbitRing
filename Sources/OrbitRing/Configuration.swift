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

    var needsPasteTarget: Bool {
        actions.contains { $0.kind == .clipboard || $0.kind.isPaste || $0.children?.contains { $0.kind.isPaste } == true }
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
    static var fresh: Self {
        var config = Self()
        config.actions = RingAction.eightDefaults
        return config
    }

    static let capacity = 3...8
    var profiles: [WheelProfile] = [.original(actions: RingAction.dailyDefaults)]
    var defaultID = WheelProfile.originalID
    var rules: [AppRule] = []
    // Optional storage keeps existing configurations readable without a migration.
    private var savedScenes: [SavedScene]?
    var scenes: [SavedScene] {
        get { savedScenes ?? [] }
        set { savedScenes = newValue.isEmpty ? nil : newValue }
    }

    // A rollback copy has no scene library, so all its references become placeholders.
    mutating func removeScenes(matching id: UUID? = nil) {
        func detach(_ item: RingAction) -> RingAction {
            if item.kind == .scene && (id == nil || item.target == id?.uuidString) {
                return item.rebound(to: RingAction(id: item.id, kind: .unassigned, name: item.name, symbol: item.symbol))
            }
            var copy = item
            copy.children = item.children?.map(detach)
            return copy
        }
        scenes.removeAll { id == nil || $0.id == id }
        for index in profiles.indices {
            profiles[index].actions = profiles[index].actions.map(detach)
        }
    }

    var quickFlick = false
    // Absent on older installations. Never exported with a wheel.
    var boundaryDegrees: Int?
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

    func referencesScript(_ id: UUID) -> Bool {
        profiles.contains { profile in
            (profile.actions + profile.actions.flatMap { $0.children ?? [] }).contains {
                $0.kind == .scriptRef && $0.target == id.uuidString
            }
        }
    }

    var validLayout: Bool {
        !profiles.isEmpty && profiles.allSatisfy(\.isValid) &&
        Set(profiles.map(\.id)).count == profiles.count &&
        profiles.contains(where: { $0.id == defaultID }) &&
        Set(rules.map(\.id)).count == rules.count &&
        Set(scenes.map(\.id)).count == scenes.count && scenes.allSatisfy(\.valid) &&
        Set(scenes.compactMap(\.shortcut)).count == scenes.compactMap(\.shortcut).count
    }

    static func decodeLayout(_ data: Data) -> Self? {
        guard let stored = try? JSONDecoder().decode(Self.self, from: data), stored.validLayout else { return nil }
        return stored
    }

    static func decodeStored(_ data: Data, version: Int) -> Self? {
        var config: Self
        if version == 1 {
            guard let old = try? JSONDecoder().decode(Legacy.self, from: data) else { return nil }
            config = Self()
            config.actions = old.actions
            config.trigger = old.trigger
            config.delay = old.delay
            config.size = old.size
            config.tint = old.tint
            config.sound = old.sound
            config.theme = old.theme
            config.volume = old.volume
            config.enabled = old.enabled
            guard config.validLayout else { return nil }
        } else {
            guard let stored = decodeLayout(data) else { return nil }
            config = stored
        }
        if version <= 2 {
            for i in config.profiles.indices {
                config.profiles[i].actions = config.profiles[i].actions.map { $0.upgradingLegacyBrowser() }
            }
        }
        config.delay = min(0.6, max(0.1, config.delay))
        config.size = min(440, max(260, config.size))
        config.volume = min(1, max(0, config.volume))
        config.look.normalize()
        config.gestures.normalize()
        if let value = config.boundaryDegrees, !GesturePractice.thresholds.contains(value) { config.boundaryDegrees = nil }
        return config
    }

    var customIconIDs: Set<UUID> {
        var ids = Set<UUID>()
        for profile in profiles {
            for action in profile.actions {
                if let id = action.customIconID { ids.insert(id) }
                for child in action.children ?? [] {
                    if let id = child.customIconID { ids.insert(id) }
                }
            }
        }
        return ids
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        ConfigurationStore(defaults: defaults).read().configuration
    }

    @discardableResult
    func save(to defaults: UserDefaults = .standard) -> Bool {
        ConfigurationStore(defaults: defaults).save(self)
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
