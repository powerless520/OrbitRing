import Foundation

/// Only portable wheels can enter through the clipboard. Native backups still use the file picker.
enum PortableWheel {
    static let prefix = "orbitring://import?data="
    static let linkLimit = 8_000

    enum Issue: LocalizedError {
        case unsupported, invalidLink, tooLong
        var errorDescription: String? {
            switch self {
            case .unsupported: return "请复制跨平台轮盘 JSON 或导入链接。完整 macOS 方案请从文件导入。"
            case .invalidLink: return "导入链接无效，请检查编码或改用跨平台轮盘 JSON。"
            case .tooLong: return "链接超过 8000 个字符，请导出跨平台方案文件。"
            }
        }
    }

    private static func token(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func link(for profile: WheelProfile) throws -> String {
        let data = try ProfileArchive.encode(profile, crossPlatform: true)
        let link = prefix + token(data)
        guard link.utf8.count <= linkLimit else { throw Issue.tooLong }
        return link
    }

    static func preview(_ source: String, existing: [WheelProfile]) throws -> WheelProfile {
        guard source.utf8.count <= ProfileArchive.limit else { throw ProfileArchive.Issue.tooLarge }
        var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let data: Data
        if text.hasPrefix(prefix) {
            guard text.utf8.count <= linkLimit else { throw Issue.tooLong }
            let value = String(text.dropFirst(prefix.count))
            let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                + String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
            guard let bytes = Data(base64Encoded: base64), token(bytes) == value,
                  String(data: bytes, encoding: .utf8) != nil else { throw Issue.invalidLink }
            data = bytes
        } else {
            if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(where: \.isNewline) {
                text = String(text[newline...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            data = Data(text.utf8)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["format"] as? String == "OrbitRing", root["version"] as? Int == 7,
              root["platform"] as? String == "windows" || root["portable"] as? Bool == true
        else { throw Issue.unsupported }
        return try ProfileArchive.decode(data, existing: existing)
    }
}
