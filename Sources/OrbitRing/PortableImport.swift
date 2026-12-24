import Foundation

/// Clipboard and URL inputs share a detached preview. Native backups still use the file picker.
enum PortableImport: Identifiable {
    case wheel(WheelProfile)
    case scene(SavedScene)

    var id: UUID {
        switch self {
        case .wheel(let profile): return profile.id
        case .scene(let scene): return scene.id
        }
    }

    static let enabledKey = "orbit.importLinks.enabled"
    static let prefix = "orbitring://import?data="
    static let linkLimit = 8_000

    enum Issue: LocalizedError {
        case unsupported, invalidLink, tooLong, localTarget, stale, save
        var errorDescription: String? {
            switch self {
            case .unsupported: return "请复制场景或跨平台轮盘 JSON。完整 macOS 方案请从文件导入。"
            case .invalidLink: return "导入链接无效，请检查编码或改用 JSON。"
            case .tooLong: return "链接超过 8000 个字符，请改用 JSON。"
            case .localTarget: return "跨平台轮盘不能包含本机路径、应用绑定或快捷键，请重新导出。"
            case .stale: return "设置已改变，请重新预览。"
            case .save: return "设置已改变或写入失败，未修改配置。"
            }
        }
    }

    private static func token(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func link(for profile: WheelProfile) throws -> String {
        try link(ProfileArchive.encode(profile, crossPlatform: true))
    }

    static func link(for scene: SceneRecipe) throws -> String {
        try link(scene.encoded())
    }

    private static func link(_ data: Data) throws -> String {
        let link = prefix + token(data)
        guard link.utf8.count <= linkLimit else { throw Issue.tooLong }
        return link
    }

    // Generating a link has no destination library. Resolve duplicate names only for actual imports.
    static func preview(_ source: String, config: Configuration?) throws -> Self {
        guard source.utf8.count <= ProfileArchive.limit else { throw ProfileArchive.Issue.tooLarge }
        let whitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))
        var text = source.trimmingCharacters(in: whitespace)
        if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(where: \.isNewline) {
            text = String(text[newline...].dropLast(3)).trimmingCharacters(in: whitespace)
        }
        let data: Data
        if text.hasPrefix(prefix) {
            guard text.utf8.count <= linkLimit else { throw Issue.tooLong }
            let value = String(text.dropFirst(prefix.count))
            let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                + String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
            guard !value.isEmpty, let bytes = Data(base64Encoded: base64), token(bytes) == value,
                  String(data: bytes, encoding: .utf8) != nil else { throw Issue.invalidLink }
            data = bytes
        } else {
            data = Data(text.utf8)
        }
        typealias Object = [String: Any]
        guard !data.contains(0), let root = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw Issue.unsupported
        }
        if root["format"] as? String == "OrbitRingScene" {
            return .scene(try SceneRecipe.decode(data).copy(existing: config?.scenes ?? []))
        }
        guard root["format"] as? String == "OrbitRing", root["version"] as? Int == 7,
              root["platform"] as? String == "windows" || root["portable"] as? Bool == true,
              let wheel = root["profile"] as? Object, let actions = wheel["actions"] as? [Object]
        else { throw Issue.unsupported }
        for item in actions + actions.flatMap({ $0["children"] as? [Object] ?? [] }) {
            let kind = item["kind"] as? String
            let target = item["target"] as? String ?? ""
            guard item["browserID"] == nil, item["terminalID"] == nil, item["chord"] == nil,
                  target.isEmpty || (kind == "website" && RingAction(kind: .website, target: target).websiteURL != nil)
                    || ((kind == "folder" || kind == "terminal") && ["~", "~/Desktop", "~/Documents", "~/Downloads"].contains(target))
            else { throw Issue.localTarget }
        }
        return .wheel(try ProfileArchive.decode(data, existing: config?.profiles ?? []))
    }
}
