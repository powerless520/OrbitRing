import Foundation

/// The launch decision is made before starting the monitor or enabling autosave.
struct ConfigurationStore {
    static let current = "orbit.configuration.v13"
    private static let preAutomation = "orbit.configuration.v12"
    static let backup = current + ".backup"
    private static let preScenes = "orbit.configuration.v11"
    private static let previous = "orbit.configuration.v10"
    let defaults: UserDefaults

    enum Recovery: Equatable {
        case backup, olderVersion, unknownTrigger, reset
    }

    struct Snapshot: Equatable {
        let configuration: Configuration
        let recovery: Recovery?
    }

    var hasSavedSettings: Bool {
        Self.keys.contains { defaults.object(forKey: $0.0) != nil }
    }

    // Never write automation rules to a key that an older build can decode as plain actions.
    private static let keys: [(String, Int)] = [
        (current, 13), (backup, 13), (preAutomation, 12), (preAutomation + ".backup", 12),
        (preScenes, 11), (preScenes + ".backup", 11)
    ] + (1...10).reversed().map { ("orbit.configuration.v\($0)", $0) }

    // Remember retired IDs still in a backup so they can be collected after backup rotation.
    func retireIcons(_ ids: Set<UUID>, keeping live: Set<UUID>, library: SectorIconLibrary = .standard) {
        let key = "orbit.retiredSectorIcons"
        let previous = defaults.stringArray(forKey: key) ?? []
        let candidates = ids.union(previous.compactMap(UUID.init(uuidString:))).subtracting(live)
        guard !candidates.isEmpty else {
            if !previous.isEmpty { defaults.removeObject(forKey: key) }
            return
        }
        var unused = candidates
        for (k, version) in Self.keys {
            guard let raw = defaults.object(forKey: k) else { continue }
            guard let data = raw as? Data, let config = Configuration.decodeStored(data, version: version) else { return }
            unused.subtract(config.customIconIDs)
        }
        for id in unused { library.remove(id) }
        let retained = candidates.subtracting(unused)
        if retained.isEmpty { defaults.removeObject(forKey: key) }
        else { defaults.set(retained.map(\.uuidString), forKey: key) }
    }

    func read() -> Snapshot {
        // A missing primary with a backup is a recovery, not a fresh installation.
        var needsRecovery = false
        for (key, version) in Self.keys {
            guard let raw = defaults.object(forKey: key) else { continue }
            if let data = raw as? Data {
                if let value = Configuration.decodeStored(data, version: version) {
                    let recovery: Recovery? = key.hasSuffix(".backup") ? .backup : needsRecovery ? .olderVersion : nil
                    return Snapshot(configuration: value, recovery: recovery)
                }
                if let repaired = Self.recoverTrigger(data, version: version) {
                    return Snapshot(configuration: repaired, recovery: .unknownTrigger)
                }
            }
            needsRecovery = true
        }
        return Snapshot(configuration: .fresh, recovery: needsRecovery ? .reset : nil)
    }

    // Preserve all wheel data. Never silently activate a different global shortcut.
    private static func recoverTrigger(_ data: Data, version: Int) -> Configuration? {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["trigger"] as? String, TriggerKey(rawValue: raw) == nil else { return nil }
        object["trigger"] = TriggerKey.option.rawValue
        object["enabled"] = false
        guard let repaired = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return Configuration.decodeStored(repaired, version: version)
    }

    // A short-lived master build stored newer triggers in the 2.5.3 domain. Move those
    // bytes first, then leave a paused copy that the old decoder can actually read.
    private func rollbackCopy(_ value: Configuration) -> Configuration {
        var legacy = value
        legacy.removeScenes()
        func compatible(_ item: RingAction) -> RingAction {
            if item.kind.isColor || item.kind.isPaste || item.kind == .clipboard ||
                item.kind == .search || item.kind == .scriptRef || item.kind == .layoutRef ||
                item.placement?.isThird == true || item.placement?.changesState == true {
                return RingAction(id: item.id, kind: .unassigned, name: item.displayName, symbol: item.displaySymbol)
            }
            var copy = item
            copy.children = item.children?.map(compatible)
            return copy
        }
        for i in legacy.profiles.indices {
            legacy.profiles[i].actions = legacy.profiles[i].actions.map(compatible)
        }
        switch legacy.trigger {
        case .option, .control, .shift, .optionCommand: break
        default: legacy.trigger = .option; legacy.enabled = false
        }
        return legacy
    }

    func upgradeWheel(_ config: inout Configuration) throws {
        let key = "orbit.search.wheelMigrated"
        let windowKey = "orbit.windowMenu.stateMigrated"
        let filesChanged = config.upgradeFileSlots()
        let windowsChanged = !defaults.bool(forKey: windowKey) && config.upgradeWindowMenu()
        // Never put the sector back after the user removes it.
        let searchChanged = !defaults.bool(forKey: key) && config.upgradeSearchSlot()
        if (filesChanged || windowsChanged || searchChanged) && !save(config) { throw CocoaError(.fileWriteUnknown) }
        if !defaults.bool(forKey: windowKey) { defaults.set(true, forKey: windowKey) }
        if !defaults.bool(forKey: key) { defaults.set(true, forKey: key) }
    }

    // Development builds briefly wrote conditions into v12. Keep those exact bytes out of reach
    // of old decoders and leave their original wheel positions as non-executing placeholders.
    private func protectPreviewScenes() {
        for key in [Self.preAutomation, Self.preAutomation + ".backup"] {
            guard let data = defaults.data(forKey: key),
                  var legacy = try? JSONDecoder().decode(Configuration.self, from: data) else { continue }
            let incompatible = legacy.scenes.filter {
                $0.recipe.localOnly || Self.requiresAutomation($0.recipe.steps)
            }
            guard !incompatible.isEmpty else { continue }
            for scene in incompatible { legacy.removeScenes(matching: scene.id) }
            guard legacy.validLayout, let safe = try? JSONEncoder().encode(legacy) else { continue }
            defaults.set(data, forKey: key + ".preAutomation." + UUID().uuidString)
            defaults.set(safe, forKey: key)
        }
    }

    static func requiresAutomation(_ steps: [PluginManifest.Step]) -> Bool {
        if steps.count > 8 || steps.contains(where: { $0.rule != nil }) { return true }
        var total = 0
        for step in steps where step.kind == .wait {
            guard let ms = Int(step.value), (1...3000).contains(ms) else { return true }
            total += ms
        }
        return total > 5000
    }

    /// Refusing recovery must leave every key unchanged, even across a restart.
    func open(confirm: (Recovery) -> Bool) throws -> Configuration? {
        let snapshot = read()
        guard let recovery = snapshot.recovery else {
            let value = snapshot.configuration
            guard defaults.object(forKey: Self.current) == nil else { return value }
            if let bytes = defaults.data(forKey: Self.preAutomation) {
                defaults.set(bytes, forKey: Self.current)
                defaults.set(bytes, forKey: Self.backup)
                protectPreviewScenes()
            } else if defaults.object(forKey: Self.preScenes) == nil,
               let bytes = defaults.data(forKey: Self.previous),
               rollbackCopy(value).trigger != value.trigger {
                let fallback = try JSONEncoder().encode(rollbackCopy(value))
                defaults.set(bytes, forKey: Self.backup)
                defaults.set(bytes, forKey: Self.current)
                defaults.set(fallback, forKey: Self.previous)
            }
            return value
        }
        guard confirm(recovery) else { return nil }
        guard read() == snapshot, let bytes = try? JSONEncoder().encode(snapshot.configuration) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Keep unreadable originals before replacing them. Only preview rules need a rollback copy.
        for key in [Self.current, Self.backup] {
            guard let original = defaults.object(forKey: key) else { continue }
            if let data = original as? Data, Configuration.decodeStored(data, version: 13) != nil { continue }
            defaults.set(original, forKey: key + ".damaged." + UUID().uuidString)
        }
        if recovery != .backup || defaults.data(forKey: Self.backup).flatMap({ Configuration.decodeStored($0, version: 13) }) == nil {
            defaults.set(bytes, forKey: Self.backup)
        }
        defaults.set(bytes, forKey: Self.current)
        protectPreviewScenes()
        return snapshot.configuration
    }

    /// Called on the serial save queue. Do not promote an unreadable snapshot into the backup.
    func save(_ value: Configuration) -> Bool {
        guard value.validLayout else { return false }
        let previous: Data?
        if let raw = defaults.object(forKey: Self.current) {
            guard let data = raw as? Data, let stored = Configuration.decodeLayout(data) else { return false }
            // Compare before normalization so a repaired value can still be saved.
            // JSON key ordering can vary even for identical settings.
            if stored == value { return true }
            previous = data
        } else {
            guard read().recovery == nil else { return false }
            previous = nil
        }
        guard let bytes = try? JSONEncoder().encode(value) else { return false }
        if let previous {
            defaults.set(previous, forKey: Self.backup)
        } else {
            // On first save keep the prior Mac configuration available for downgrades.
            let previous = defaults.data(forKey: Self.preAutomation) ?? defaults.data(forKey: Self.preScenes)
                ?? defaults.data(forKey: Self.previous)
            if previous == nil, let fallback = try? JSONEncoder().encode(rollbackCopy(value)) {
                defaults.set(fallback, forKey: Self.previous)
            }
            defaults.set(previous ?? bytes, forKey: Self.backup)
            protectPreviewScenes()
        }
        defaults.set(bytes, forKey: Self.current)
        return true
    }
}
