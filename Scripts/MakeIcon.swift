// Regenerate the full macOS icon set with "swift Scripts/MakeIcon.swift".
import AppKit

let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = project.appendingPathComponent(".build/OrbitRing.iconset")
let output = project.appendingPathComponent("Resources/OrbitRing.icns")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ value: Int, _ opacity: CGFloat = 1) -> CGColor {
    let parts = [16, 8, 0].map { CGFloat((value >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: parts + [opacity])!
}

func gradient(_ colors: CGColor...) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
}

// A continuous corner joins the flat edge gradually, without a circular join.
func tile() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: -125, y: 412))
    for quarter in 0..<4 {
        let turn = CGAffineTransform(rotationAngle: -.pi * CGFloat(quarter) / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(turn) }
        path.addLine(to: p(125, 412))
        path.addCurve(to: p(355, 355), control1: p(241, 412), control2: p(302, 408))
        path.addCurve(to: p(412, 125), control1: p(408, 302), control2: p(412, 241))
    }
    path.closeSubpath()
    return path
}

func sector(_ index: Int, small: Bool) -> CGPath {
    let outer: CGFloat = index == 0 ? 345 : 328
    let inner: CGFloat = small ? 181 : 193
    let angle = CGFloat.pi / 2 - .pi * CGFloat(index) / 3
    let gap: CGFloat = small ? 19 : 12
    let corner: CGFloat = 25
    func p(_ radius: CGFloat, _ side: CGFloat, _ inset: CGFloat = 0) -> CGPoint {
        let a = angle + side * (.pi / 6 - (gap + inset) / radius)
        return CGPoint(x: cos(a) * radius, y: sin(a) * radius)
    }
    func arc(_ radius: CGFloat, _ clockwise: Bool, _ path: CGMutablePath) {
        let span = (CGFloat.pi / 6 - (gap + corner) / radius) * (clockwise ? -1 : 1)
        path.addArc(center: .zero, radius: radius, startAngle: angle - span,
                    endAngle: angle + span, clockwise: clockwise)
    }
    let path = CGMutablePath()
    path.move(to: p(outer - corner, -1))
    path.addQuadCurve(to: p(outer, -1, corner), control: p(outer, -1))
    arc(outer, false, path)
    path.addQuadCurve(to: p(outer - corner, 1), control: p(outer, 1))
    path.addLine(to: p(inner + corner, 1))
    path.addQuadCurve(to: p(inner, 1, corner), control: p(inner, 1))
    arc(inner, true, path)
    path.addQuadCurve(to: p(inner + corner, -1), control: p(inner, -1))
    path.closeSubpath()
    return path
}

func cursor() -> CGPath {
    let points = [(-94, 151), (-94, -99), (-32, -43), (24, -163),
                  (85, -135), (29, -15), (114, -15)].map { CGPoint(x: $0.0, y: $0.1) }
    let path = CGMutablePath()
    path.move(to: CGPoint(x: -94, y: 0))
    for i in 1...points.count {
        path.addArc(tangent1End: points[i % points.count], tangent2End: points[(i + 1) % points.count],
                    radius: [2, 5].contains(i) ? 5 : 9)
    }
    path.closeSubpath()
    return path
}

func canvas(_ pixels: Int) -> CGContext {
    CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
              bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func render(_ pixels: Int) -> Data {
    let size = max(512, 2 * pixels)
    let ctx = canvas(size)
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: 512, y: 512)

    func layer(_ shape: CGPath, _ fill: CGGradient, blur: CGFloat, drop: CGFloat, rim: CGFloat) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: blur * scale,
                      color: color(0x07041C, 0.42))
        ctx.setFillColor(color(0x211E34))
        ctx.addPath(shape)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        let rect = shape.boundingBoxOfPath
        let start = CGPoint(x: rect.midX - rect.width * 0.16, y: rect.maxY)
        let end = CGPoint(x: rect.midX + rect.width * 0.16, y: rect.minY)
        let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        ctx.drawLinearGradient(fill, start: start, end: end, options: extend)
        ctx.addPath(shape)
        ctx.setLineWidth(7)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let edge = gradient(color(0xFFFFFF, rim), color(0xFFFFFF, 0.03), color(0x37238C, 0.18))
        ctx.drawLinearGradient(edge, start: start, end: end, options: extend)
        ctx.restoreGState()
    }

    let base = gradient(color(0x393750), color(0x232235), color(0x19182A))
    layer(tile(), base, blur: 22, drop: 14, rim: 0.23)
    let violet = gradient(color(0xB1ABFF), color(0x8976FF), color(0x7861FF))
    let white = gradient(color(0xFFFFFF), color(0xF9F9FF), color(0xDEDBFF))
    for i in 0..<6 {
        layer(sector(i, small: pixels <= 32), i == 0 ? white : violet, blur: 20, drop: 9, rim: 0.46)
    }
    layer(cursor(), white, blur: 16, drop: 7, rim: 0.7)

    let target = canvas(pixels)
    target.interpolationQuality = .high
    target.draw(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return NSBitmapImageRep(cgImage: target.makeImage()!).representation(using: .png, properties: [:])!
}

// Modern ICNS records contain a four-character type, big-endian length, and PNG.
func record(_ type: String, _ payload: Data) -> Data {
    var data = Data(type.utf8)
    withUnsafeBytes(of: UInt32(payload.count + 8).bigEndian) { data.append(contentsOf: $0) }
    data.append(payload)
    return data
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let types = [(16, ["icp4", "ic11"]), (32, ["icp5", "ic12"]), (128, ["ic07", "ic13"]),
             (256, ["ic08", "ic14"]), (512, ["ic09", "ic10"])]
var contents = Data()
var index = Data()
for (points, identifiers) in types {
    for scale in 1...2 {
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        let png = render(points * scale)
        try png.write(to: iconset.appendingPathComponent(name))
        let entry = record(identifiers[scale - 1], png)
        index.append(entry.prefix(8))
        contents.append(entry)
    }
}
let icon = record("icns", record("TOC ", index) + contents)
guard let source = CGImageSourceCreateWithData(icon as CFData, nil),
      CGImageSourceGetCount(source) == 10 else { fatalError("Invalid icon data") }
try icon.write(to: output, options: .atomic)
