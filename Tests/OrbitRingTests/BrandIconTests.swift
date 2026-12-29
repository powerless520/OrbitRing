import AppKit
import ImageIO
import XCTest

final class BrandIconTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func images(_ url: URL) throws -> [CGImage] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            XCTAssertEqual(image.width, image.height, url.lastPathComponent)
            return image
        }
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let n = image.width
        let context = try XCTUnwrap(CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
            bytesPerRow: 4 * n, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: bytes, count: 4 * n * n))
    }

    func testMenuBarTemplateKeepsOnePointMarginAtBothScales() throws {
        for scale in [1, 2] {
            let suffix = scale == 1 ? "" : "@2x"
            let file = root.appendingPathComponent("Resources/OrbitRingTemplate\(suffix).png")
            let image = try XCTUnwrap(images(file).first)
            let width = 18 * scale
            XCTAssertEqual(image.width, width)
            let rgba = try pixels(image)
            let ink = (0..<(width * width)).filter { rgba[$0 * 4 + 3] >= 128 }
            XCTAssertTrue(ink.allSatisfy { rgba[$0 * 4] == 0 && rgba[$0 * 4 + 1] == 0 && rgba[$0 * 4 + 2] == 0 })
            for axis in [ink.map { $0 % width }, ink.map { $0 / width }] {
                XCTAssertEqual(axis.min(), scale)
                XCTAssertEqual(axis.max(), width - scale - 1)
            }
        }
    }

    func testDesktopIconSizesAndSmallMacRoundTrip() throws {
        let windows = try images(root.appendingPathComponent("Windows/OrbitRing.ico"))
        XCTAssertEqual(windows.map(\.width).sorted(),
                       [16, 20, 24, 28, 30, 32, 36, 40, 42, 48, 56, 60, 64, 72, 80, 96, 128, 256])
        let icns = root.appendingPathComponent("Resources/OrbitRing.icns")
        let frames = try images(icns)
        XCTAssertEqual(frames.map(\.width).sorted(), [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024])

        // ImageIO can display PNG in icp4/icp5 even when iconutil extracts corrupt 1x images.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).iconset")
        defer { try? FileManager.default.removeItem(at: folder) }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        tool.arguments = ["-c", "iconset", "-o", folder.path, icns.path]
        try tool.run()
        tool.waitUntilExit()
        XCTAssertEqual(tool.terminationStatus, 0)
        for n in [16, 32] {
            let file = folder.appendingPathComponent("icon_\(n)x\(n).png")
            let copy = try pixels(XCTUnwrap(images(file).first))
            let source = try pixels(XCTUnwrap(frames.first { $0.width == n }))
            XCTAssertEqual(copy.count, source.count)
            // Rounding at translucent edges differs between the two system decoders.
            let delta = zip(source, copy).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            XCTAssertLessThan(Double(delta) / Double(source.count), 6, "Invalid \(n) px ICNS export")
        }
    }
}
