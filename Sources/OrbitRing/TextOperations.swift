import Foundation

enum TextOperation: String, CaseIterable, Identifiable {
    case translate, search, uppercase, lowercase, json, timestamp
    var id: String { rawValue }
    var title: String {
        switch self {
        case .translate: return "翻译"
        case .search: return "搜索"
        case .uppercase: return "大写"
        case .lowercase: return "小写"
        case .json: return "JSON"
        case .timestamp: return "时间戳"
        }
    }
    var icon: String {
        switch self {
        case .translate: return "character.bubble"
        case .search: return "magnifyingglass"
        case .uppercase: return "textformat.size.larger"
        case .lowercase: return "textformat.size.smaller"
        case .json: return "curlybraces"
        case .timestamp: return "clock"
        }
    }

    var sample: String {
        switch self {
        case .json: return #"{"project":"OrbitRing","version":"1.8","enabled":true,"actions":["Search","Translate"]}"#
        case .timestamp: return "1735689600123"
        case .translate: return "Hold, point, and release."
        case .search: return "SwiftUI keyboard shortcuts"
        case .uppercase, .lowercase: return "OrbitRing on macOS"
        }
    }
}

struct TextRequest: Equatable {
    let source: String
    let operation: TextOperation
    static let manual = TextRequest(source: "", operation: .json)
}

/// The wheel stores operations only. Selected text never becomes a label, profile or action target.
struct SelectionMenu {
    static let entries = TextOperation.allCases.map { operation in
        RingAction(kind: .textTools, name: operation.title, symbol: operation.icon)
    }
    static func operation(for action: RingAction) -> TextOperation? {
        guard action.kind == .textTools, let i = entries.firstIndex(where: { $0.id == action.id }) else { return nil }
        return TextOperation.allCases[i]
    }
}

enum SearchProvider: String, Identifiable, CaseIterable {
    case google = "Google", bing = "Bing", baidu = "百度"
    var id: String { rawValue }

    func link(for text: String) throws -> URL {
        switch self {
        case .google: return try TextProcessor.link("https://www.google.com/search", field: "q", text: text)
        case .bing: return try TextProcessor.link("https://www.bing.com/search", field: "q", text: text)
        case .baidu: return try TextProcessor.link("https://www.baidu.com/s", field: "wd", text: text)
        }
    }
}

enum TranslationLanguage: String, Identifiable, CaseIterable {
    case simplifiedChinese = "zh-CN", english = "en", japanese = "ja", korean = "ko", french = "fr"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .english: return "英语"
        case .japanese: return "日语"
        case .korean: return "韩语"
        case .french: return "法语"
        }
    }
    func link(for text: String) throws -> URL {
        try TextProcessor.link("https://translate.google.com/", field: "text", text: text,
                               other: ["sl": "auto", "tl": rawValue, "op": "translate"])
    }
}

enum EpochUnit: String, CaseIterable, Identifiable {
    case auto = "自动", seconds = "秒", milliseconds = "毫秒"
    var id: String { rawValue }
}

enum TextProcessor {
    static let maxBytes = 64 * 1024
    static let maxLinkBytes = 8192

    enum Issue: LocalizedError, Equatable {
        case empty, tooLong, webLength, badJSON, tooDeep, invalidTime, notLocal
        var errorDescription: String? {
            switch self {
            case .empty: return "请先输入文字或使用示例。"
            case .tooLong: return "输入不能超过 64 KB，请缩短后重试。"
            case .webLength: return "编码后的链接超过 8 KB，请缩短后再打开网页。"
            case .badJSON: return "JSON 格式错误，请检查引号、逗号和括号。"
            case .tooDeep: return "JSON 嵌套过深，最多支持 64 层。"
            case .invalidTime: return "请输入 Unix 秒或毫秒、含时区的 ISO 8601，或本地时间 yyyy-MM-dd HH:mm:ss。"
            case .notLocal: return "该工具需要你确认后再执行。"
            }
        }
    }

    static func validate(_ text: String) throws {
        guard text.utf8.count <= maxBytes else { throw Issue.tooLong }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Issue.empty }
    }

    static func convert(_ text: String, operation: TextOperation, compact: Bool = false,
                        unit: EpochUnit = .auto, zone: TimeZone = .current) throws -> String {
        try validate(text)
        switch operation {
        case .uppercase: return text.uppercased()
        case .lowercase: return text.lowercased()
        case .json: return try formatJSON(text, compact: compact)
        case .timestamp:
            return try describeTime(text.trimmingCharacters(in: .whitespacesAndNewlines), unit: unit, zone: zone)
        case .translate, .search: throw Issue.notLocal
        }
    }

    fileprivate static func link(_ base: String, field: String, text: String, other: [String:String] = [:]) throws -> URL {
        try validate(text)
        guard var components = URLComponents(string: base), components.scheme == "https" else { throw Issue.webLength }
        components.queryItems = other.keys.sorted().map { URLQueryItem(name: $0, value: other[$0]) }
            + [URLQueryItem(name: field, value: text)]
        // Some web servers interpret a literal plus as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url, url.absoluteString.utf8.count <= maxLinkBytes else { throw Issue.webLength }
        return url
    }

    /// Validate using Foundation, then change only whitespace outside strings. Re-encoding JSON
    /// through NSNumber can round large IDs, reorder keys, discard duplicate keys or rewrite escapes.
    private static func formatJSON(_ text: String, compact: Bool) throws -> String {
        let data = Data(text.utf8)
        guard (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
            throw Issue.badJSON
        }
        var depth = 0
        var quoted = false
        var escaped = false
        var previous: UInt8?
        var bytes: [UInt8] = []
        func indent() {
            if compact { return }
            bytes.append(10)
            bytes.append(contentsOf: repeatElement(32, count: depth * 2))
        }
        for c in data {
            if quoted {
                bytes.append(c)
                if escaped { escaped = false }
                else if c == 92 { escaped = true }
                else if c == 34 { quoted = false; previous = c }
                continue
            }
            if [9,10,13,32].contains(c) { continue }
            let closes = c == 93 || c == 125
            let followsOpen = previous == 91 || previous == 123
            if !closes && followsOpen { indent() }
            switch c {
            case 34: quoted = true; bytes.append(c)
            case 91, 123:
                depth += 1
                guard depth <= 64 else { throw Issue.tooDeep }
                bytes.append(c)
            case 93, 125:
                guard depth > 0, previous != 44 else { throw Issue.badJSON }
                depth -= 1
                if !followsOpen { indent() }
                bytes.append(c)
            case 44: bytes.append(c); indent()
            case 58: bytes.append(c); if !compact { bytes.append(32) }
            default: bytes.append(c)
            }
            previous = c
        }
        guard depth == 0, !quoted else { throw Issue.badJSON }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func milliseconds(_ text: String, unit: EpochUnit, zone: TimeZone) throws -> Int64 {
        guard !text.isEmpty, text.utf8.count <= 48 else { throw Issue.invalidTime }
        let result: Int64
        if let value = Int64(text) {
            let millis = unit == .milliseconds || (unit == .auto && value.magnitude >= 100_000_000_000)
            let (scaled, overflow) = value.multipliedReportingOverflow(by: millis ? 1 : 1000)
            guard !overflow else { throw Issue.invalidTime }
            result = scaled
        } else if unit != .milliseconds, text.range(of: #"^[+-]?[0-9]{1,12}\.[0-9]{1,3}$"#,
                                                      options: .regularExpression) != nil {
            let parts = text.split(separator: ".")
            guard parts.count == 2, let seconds = Int64(parts[0]),
                  let fraction = Int64((String(parts[1]) + "00").prefix(3)) else { throw Issue.invalidTime }
            result = seconds * 1000 + (text.hasPrefix("-") ? -fraction : fraction)
        } else {
            let iso = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let local = dateFormatter(zone)
            let localSeconds = dateFormatter(zone, milliseconds: false)
            let parsed: Date?
            if let date = fractional.date(from: text) ?? iso.date(from: text),
               text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,3})?(Z|[+-]\d{2}:\d{2})$"#,
                          options: .regularExpression) != nil {
                let day = String(text.prefix(10))
                let calendarDay = DateFormatter()
                calendarDay.locale = Locale(identifier: "en_US_POSIX")
                calendarDay.dateFormat = "yyyy-MM-dd"
                calendarDay.timeZone = TimeZone(secondsFromGMT: 0)
                calendarDay.isLenient = false
                guard let checked = calendarDay.date(from: day), calendarDay.string(from: checked) == day,
                      let hour = Int(text.dropFirst(11).prefix(2)), hour <= 23,
                      let minute = Int(text.dropFirst(14).prefix(2)), minute <= 59,
                      let second = Int(text.dropFirst(17).prefix(2)), second <= 59 else { throw Issue.invalidTime }
                parsed = date
            } else if let date = local.date(from: text), local.string(from: date) == text {
                parsed = date
            } else if let date = localSeconds.date(from: text), localSeconds.string(from: date) == text {
                parsed = date
            } else { parsed = nil }
            guard let parsed else { throw Issue.invalidTime }
            result = Int64((parsed.timeIntervalSince1970 * 1000).rounded())
        }
        guard (-62_135_596_800_000...253_402_300_799_999).contains(result) else { throw Issue.invalidTime }
        return result
    }

    private static func dateFormatter(_ zone: TimeZone, milliseconds: Bool = true) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.isLenient = false
        formatter.dateFormat = milliseconds ? "yyyy-MM-dd HH:mm:ss.SSS" : "yyyy-MM-dd HH:mm:ss"
        return formatter
    }

    private static func describeTime(_ source: String, unit: EpochUnit, zone: TimeZone) throws -> String {
        let ms = try milliseconds(source, unit: unit, zone: zone)
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let local = dateFormatter(zone).string(from: date)
        let utc = dateFormatter(TimeZone(secondsFromGMT: 0)!).string(from: date)
        let seconds: String
        if ms % 1000 == 0 { seconds = String(ms / 1000) }
        else {
            seconds = (ms < 0 ? "-" : "") + String(ms.magnitude / 1000) + String(format: ".%03d", Int(ms.magnitude % 1000))
        }
        return "本地  \(local)  \(zone.identifier)\nUTC   \(utc)\n秒    \(seconds)\n毫秒  \(ms)"
    }
}
