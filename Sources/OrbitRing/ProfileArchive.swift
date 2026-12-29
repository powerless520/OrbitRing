import Foundation

/// A single portable layout. Never import bindings, permission state, or default selection.
struct ProfileArchive: Codable {
    static let limit = 512 * 1024
    static let nameLimit = 24
    private static let forbiddenLabel = CharacterSet.controlCharacters.union(.newlines)
        .subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))

    // Use the same count as Windows without changing the text saved in the file.
    static func fits(_ text: String, limit: Int) -> Bool {
        text.precomposedStringWithCanonicalMapping.unicodeScalars.count <= limit &&
        text.rangeOfCharacter(from: forbiddenLabel) == nil
    }

    let format: String
    let version: Int
    let profile: WheelProfile
    var platform: String?
    var portable: Bool?

    enum Issue: LocalizedError {
        case tooLarge, invalid, unsupported, incomplete(String)

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "方案文件超过 512 KB。"
            case .invalid: return "轮盘方案无效。请检查分区数量、名称和层级。"
            case .unsupported: return "无法识别此文件，请选择 OrbitRing 导出的 JSON 方案。"
            case .incomplete(let label): return "请检查「\(label)」的名称、目标地址或快捷键。"
            }
        }
    }

    static func encode(_ source: WheelProfile, home: String = NSHomeDirectory(), crossPlatform: Bool = false) throws -> Data {
        try validate(source)
        var portable = source
        portable.actions = source.actions.map { normalized($0, home: home) }
        if crossPlatform {
            // Never silently turn a private edit or OCR action into a clipboard write on another OS.
            func portableCapture(_ item: RingAction) -> RingAction {
                var copy = item
                if let command = item.captureCommand, command != .copy {
                    return RingAction(id: item.id, kind: .unassigned, name: item.name, symbol: item.symbol)
                }
                copy.captureCommand = nil
                copy.children = item.children?.map(portableCapture)
                return copy
            }
            portable.actions = portable.actions.map(portableCapture)
            #if canImport(OrbitCore)
            if GestureEngine.rust {
                let archive = Self(format: "OrbitRing", version: 7, profile: portable, platform: "macOS", portable: true)
                return try CoreConfig.transform(.exportPortable, JSONEncoder().encode(archive))
            }
            #endif
            portable.actions = portable.actions.map(shared)
            try validate(portable, sharedFormat: true)
        }
        let items = portable.actions + portable.actions.flatMap { $0.children ?? [] }
        let needsBrowserSupport = items.contains { $0.kind == .browser || $0.browserID != nil }
        let version = crossPlatform || items.contains(where: { $0.kind == .unassigned || $0.kind == .search || $0.kind.isColor || $0.kind.isPaste || $0.kind == .clipboard }) ? 7 :
            portable.hasWindowPlacement ? 6 :
            items.contains { $0.kind == .textTools } ? 5 :
            items.contains { $0.kind.tool != nil } ? 4 :
            (items.contains { $0.kind == .keyPress } ? 3 : (needsBrowserSupport ? 2 : 1))
        let archive = Self(format: "OrbitRing", version: version, profile: portable,
                           platform: version == 7 ? "macOS" : nil,
                           portable: version == 7 ? crossPlatform : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(archive)
        guard data.count <= limit else { throw Issue.tooLarge }
        return data
    }

    static func read(from file: URL, existing: [WheelProfile]) throws -> WheelProfile {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Issue.invalid }
        guard (info.fileSize ?? 0) <= limit else { throw Issue.tooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try decode(handle.read(upToCount: limit + 1) ?? Data(), existing: existing)
    }

    static func decode(_ data: Data, existing: [WheelProfile]) throws -> WheelProfile {
        guard data.count <= limit else { throw Issue.tooLarge }
        var input = data
        #if canImport(OrbitCore)
        if GestureEngine.rust { input = try CoreConfig.transform(.importMac, data) }
        #endif
        let decoded = try? JSONDecoder().decode(Self.self, from: input)
        guard let archive = decoded ?? (GestureEngine.rust ? nil : recoverForeignActions(input)),
              archive.format == "OrbitRing", (1...7).contains(archive.version) else { throw Issue.unsupported }
        var original = archive.profile
        let sharedFormat = archive.platform == "windows" || archive.portable == true
        if archive.version == 7 {
            guard let platform = archive.platform, ["macOS", "windows"].contains(platform),
                  original.isValid else { throw Issue.unsupported }
            if sharedFormat && !GestureEngine.rust {
                original.actions = original.actions.map(shared)
            }
        } else if archive.platform != nil || archive.portable != nil { throw Issue.unsupported }
        try validate(original, sharedFormat: sharedFormat)
        let items = original.actions + original.actions.flatMap { $0.children ?? [] }
        if items.contains(where: { $0.kind == .scriptRef || $0.kind == .layoutRef }) { throw Issue.unsupported }
        if archive.version < 7 && items.contains(where: { $0.kind == .unassigned || $0.kind == .search || $0.kind.isColor || $0.kind.isPaste || $0.kind == .clipboard }) { throw Issue.unsupported }
        if archive.version < 6 && original.hasWindowPlacement { throw Issue.unsupported }
        if archive.version < 5 && items.contains(where: { $0.kind == .textTools }) { throw Issue.unsupported }
        if archive.version < 4 && items.contains(where: { $0.kind.tool != nil }) { throw Issue.unsupported }
        if archive.version < 3 && original.hasKeyPress { throw Issue.unsupported }
        if archive.version == 1 {
            original.actions = original.actions.map { $0.upgradingLegacyBrowser() }
        }
        let name = try importedName(original.name, existing: existing, sharedFormat: sharedFormat)
        return WheelProfile(name: name, actions: original.actions.map { normalized($0, home: "").duplicate() })
    }

    static func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedCaseInsensitiveCompare(rhs) == .orderedSame
    }

    private static func importedName(_ requested: String, existing: [WheelProfile], sharedFormat: Bool) throws -> String {
        func inUse(_ name: String) -> Bool { existing.contains { sameName($0.name, name) } }
        #if canImport(OrbitCore)
        if GestureEngine.rust && sharedFormat {
            let names = try JSONEncoder().encode([requested] + existing.map(\.name))
            let result = try CoreConfig.transform(.uniqueName, names)
            guard let name = String(data: result, encoding: .utf8) else { throw Issue.invalid }
            // Swift's localized comparison can also match full case folds such as ß and SS.
            if !inUse(name) { return name }
        }
        #endif
        let base = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = base
        var n = 2
        while inUse(name) {
            let suffix = " (\(n))"
            var prefix = base
            while !prefix.isEmpty && !fits(prefix, limit: nameLimit - suffix.count) {
                prefix.removeLast()
            }
            name = prefix.trimmingCharacters(in: .whitespacesAndNewlines) + suffix
            n += 1
        }
        return name
    }

    // Swift's enum decoder rejects unfamiliar actions before shared() can map
    // them. Only the native fallback needs this retry, and only for shared v7.
    private static func recoverForeignActions(_ data: Data) -> Self? {
        typealias Object = [String: Any]
        guard var archive = try? JSONSerialization.jsonObject(with: data) as? Object,
              archive["version"] as? Int == 7,
              archive["platform"] as? String == "windows" || archive["portable"] as? Bool == true,
              var profile = archive["profile"] as? Object, var items = profile["actions"] as? [Object]
        else { return nil }

        func repair(_ actions: inout [Object], nested: Bool) -> Bool {
            guard Configuration.capacity.contains(actions.count) else { return false }
            for index in actions.indices {
                var item = actions[index]
                guard let kind = item["kind"] as? String, !kind.isEmpty, kind.utf8.count <= 40 else { return false }
                if kind == "group" {
                    guard !nested, var children = item["children"] as? [Object],
                          repair(&children, nested: true) else { return false }
                    item["children"] = children
                } else if ActionKind(rawValue: kind) == nil ||
                            (kind == "window" && WindowPlacement(rawValue: item["placement"] as? String ?? "") == nil) {
                    guard item["children"] == nil, let target = item["target"] as? String,
                          target.utf8.count <= 8192, target.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
                    item["kind"] = "unassigned"
                    item["target"] = ""
                    item["placement"] = nil
                    item["browserID"] = nil
                    item["chord"] = nil
                }
                actions[index] = item
            }
            return true
        }

        guard repair(&items, nested: false) else { return nil }
        profile["actions"] = items
        archive["profile"] = profile
        guard let repaired = try? JSONSerialization.data(withJSONObject: archive) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: repaired)
    }

    // Only portable actions can cross the platform boundary. Do not guess a local
    // executable, keyboard shortcut or browser from another system's identifiers.
    private static func shared(_ item: RingAction) -> RingAction {
        let locations = ["~", "~/Desktop", "~/Downloads", "~/Documents"]
        let transferable: Bool
        switch item.kind {
        case .color, .colorHex, .colorRGB, .colorHSL, .recentColors, .clipboard,
             .search, .screenshot, .captureClipboard, .window, .trash, .group, .unassigned:
            transferable = true
        case .browser, .website: transferable = item.browserID == nil
        case .folder: transferable = locations.contains(item.target)
        case .terminal: transferable = item.target.isEmpty || locations.contains(item.target)
        default: transferable = false
        }
        guard transferable else {
            let label = item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "待配置" : item.name
            return RingAction(id: item.id, kind: .unassigned, name: label, symbol: item.symbol)
        }
        var copy = item
        // Portable v7 accepts the symbol, but no Mac display mode or local thumbnail reference.
        // Match the v7 fields emitted by the Rust and Windows exporters.
        copy.primaryID = nil
        copy.submenuDisabled = nil
        copy.togglesMaximize = nil
        copy.browserCommand = nil
        copy.iconMode = nil
        copy.customIconID = nil
        if copy.kind == .website {
            copy.target = copy.target.trimmingCharacters(in: CharacterSet.whitespaces.subtracting(.controlCharacters))
        }
        copy.children = item.children?.map(shared)
        return copy
    }

    private static func normalized(_ item: RingAction, home: String) -> RingAction {
        if item.kind == .plugin || item.kind == .scene || item.kind == .scriptRef || item.kind == .layoutRef {
            return RingAction(id: item.id, kind: .unassigned, name: item.name, symbol: item.symbol)
        }
        var result = item
        // A shared layout must never choose a local executable on the recipient's Mac.
        result.terminalID = nil
        // Never serialize a local thumbnail reference or resolve one supplied by an archive.
        result.customIconID = nil
        if result.iconMode == .custom { result.iconMode = .minimal }
        if !item.kind.needsTarget {
            result.target = ""
        } else if !home.isEmpty, [.application, .folder, .terminal].contains(item.kind),
                  item.target == home || item.target.hasPrefix(home + "/") {
            result.target = "~" + item.target.dropFirst(home.count)
        }
        result.children = item.children?.map { normalized($0, home: home) }
        return result
    }

    private static func validate(_ profile: WheelProfile, sharedFormat: Bool = false) throws {
        // Older native Mac archives used grapheme counts and must remain readable.
        func validLabel(_ text: String, limit: Int) -> Bool {
            if sharedFormat { return fits(text, limit: limit) }
            return text.count <= limit && text.rangeOfCharacter(from: forbiddenLabel) == nil
        }
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        guard profile.isValid, validLabel(profile.name, limit: nameLimit)
        else { throw Issue.invalid }
        for action in profile.actions + profile.actions.flatMap({ $0.children ?? [] }) {
            if (action.kind.tool != nil || action.kind == .textTools) && !action.target.isEmpty { throw Issue.invalid }
            guard action.validationMessage == nil, validLabel(action.symbol, limit: 128), validLabel(action.name, limit: 128),
                  action.target.utf8.count <= 8192,
                  action.target.rangeOfCharacter(from: forbidden) == nil
            else { throw Issue.incomplete(action.name.isEmpty ? action.kind.title : String(action.name.prefix(48))) }
        }
    }
}
