import AppKit
import ImageIO

struct ClipColor: Equatable {
    let red: Int
    let green: Int
    let blue: Int
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var rgb: String { "rgb(\(red), \(green), \(blue))" }
    var hsl: String {
        let r = Double(red), g = Double(green), b = Double(blue)
        let high = max(r, g, b), low = min(r, g, b)
        let delta = high - low, sum = high + low
        var hue = 0.0
        if delta > 0 {
            if high == r { hue = (g - b) / delta }
            else if high == g { hue = 2 + (b - r) / delta }
            else { hue = 4 + (r - g) / delta }
        }
        let h = Int((hue * 60 + 360).rounded()) % 360
        let s = delta == 0 ? 0 : Int((100 * delta / min(sum, 510 - sum)).rounded())
        let l = Int((100 * sum / 510).rounded())
        return "hsl(\(h), \(s)%, \(l)%)"
    }
    func formatted(_ format: String) -> String {
        switch format {
        case "RGB": return rgb
        case "HSL": return hsl
        default: return hex
        }
    }
    var swatch: NSColor { NSColor(srgbRed: CGFloat(red)/255, green: CGFloat(green)/255, blue: CGFloat(blue)/255, alpha: 1) }

    init?(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((max(0, min(1, x)) * 255).rounded()) }
        red = byte(c.redComponent)
        green = byte(c.greenComponent)
        blue = byte(c.blueComponent)
    }

    init?(_ input: String) {
        let text = input.lowercased()
        if text.hasPrefix("#") {
            var hex = String(text.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let n = Int(hex, radix: 16) else { return nil }
            red = n >> 16
            green = (n >> 8) & 255
            blue = n & 255
        } else {
            guard text.hasPrefix("rgb("), text.hasSuffix(")") else { return nil }
            let parts = text.dropFirst(4).dropLast().split(separator: ",", omittingEmptySubsequences: false)
            let bytes = parts.compactMap { UInt8($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3, bytes.count == 3 else { return nil }
            red = Int(bytes[0]); green = Int(bytes[1]); blue = Int(bytes[2])
        }
    }
}

enum ClipKind: String, CaseIterable {
    case text = "文字", link = "网址", path = "路径", color = "颜色", image = "图片"

    static func classify(_ value: String) -> ClipKind {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.contains(where: { $0.isNewline }) else { return .text }
        if ClipColor(s) != nil { return .color }
        if s.hasPrefix("/") || s.hasPrefix("~/") { return .path }
        if let url = URL(string: s), ["https","http"].contains(url.scheme?.lowercased()),
           url.host?.isEmpty == false, url.user == nil, url.password == nil { return .link }
        return .text
    }
}

struct ClipImage: Equatable {
    let data: Data
    let type: NSPasteboard.PasteboardType
    let thumbnail: CGImage
    let title: String

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.data == rhs.data }

    init?(_ data: Data, type: NSPasteboard.PasteboardType) {
        guard data.count <= 16 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 32_000_000 / h,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 128,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        self.data = data
        self.type = type
        thumbnail = thumb
        title = "图片 · \(w) × \(h)"
    }
}
