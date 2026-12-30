import CoreGraphics
import Foundation

/// Locate thin rows in a reduced contrast map, but recognize only original pixels.
/// Blank captures and continuous texture (e.g. a photo) don't warrant a second scan.
struct OCRTextBands {
    let regions: [CGRect]
    let tinyRows: Bool
    private static let empty = Self(regions: [], tinyRows: false)

    static func locate(in image: CGImage) throws -> Self {
        guard max(image.width, image.height) >= 2048 else { return .empty }
        let step = max(3, (max(image.width, image.height) + 2047) / 2048)
        let w = image.width / step, h = image.height / step
        guard w > 8, h > 8,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                          CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { return .empty }
        // BGRA downsampling avoids a full-resolution grayscale conversion.
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var rows = [CGRect]()
        var line = CGRect.null
        func flush() {
            if !line.isNull, line.height >= 2, line.height * CGFloat(step) <= 72 { rows.append(line) }
            line = .null
        }
        for y in 0..<h {
            if y % 64 == 0 { try Task.checkCancellation() }
            let row = data.advanced(by: y * context.bytesPerRow).assumingMemoryBound(to: UInt8.self)
            var first = w, last = 0, edges = 0
            for x in 1..<w {
                let i = x * 4
                guard abs(Int(row[i + 1]) - Int(row[i - 3])) >= 24 ||
                      abs(Int(row[i]) - Int(row[i - 4])) >= 24 ||
                      abs(Int(row[i + 2]) - Int(row[i - 2])) >= 24 else { continue }
                first = min(first, x - 1)
                last = x
                edges += 1
            }
            if edges >= 6 {
                line = line.union(CGRect(x: first, y: y, width: last - first + 1, height: 1))
            } else if !line.isNull && CGFloat(y) - line.maxY >= 2 {
                flush()
            }
        }
        flush()
        // Group complete lines in reading order, cutting only in whitespace.
        // Bound the number of passes even for very large retina screenshots.
        let sx = CGFloat(image.width) / CGFloat(w), sy = CGFloat(image.height) / CGFloat(h)
        let height = max(480, CGFloat(image.height) / 6)
        var groups = [CGRect]()
        for row in rows {
            let rect = row.applying(CGAffineTransform(scaleX: sx, y: sy))
            if let previous = groups.last, rect.maxY - previous.minY <= height {
                groups[groups.count - 1] = previous.union(rect)
            } else {
                groups.append(rect)
            }
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let regions = groups.enumerated().map { i, group in
            let top = i == 0 ? 0 : floor((groups[i - 1].maxY + group.minY) / 2)
            let bottom = i == groups.count - 1 ? bounds.height : floor((group.maxY + groups[i + 1].minY) / 2)
            let band = CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)
            return group.insetBy(dx: -64, dy: -24).integral.intersection(band)
        }
        // At full-screen scale fonts under 1% of the image height can disappear
        // during model resizing. Ignore a few larger headings or UI elements.
        let small = rows.filter { $0.height * 100 <= CGFloat(h) }.count
        return Self(regions: regions, tinyRows: small >= 3 && small * 4 >= rows.count * 3)
    }
}
