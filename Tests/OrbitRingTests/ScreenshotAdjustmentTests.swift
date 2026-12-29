import XCTest
import SwiftUI
@testable import OrbitRing

final class ScreenshotAdjustmentTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 400, height: 240)
    private let a = CGPoint(x: 20, y: 30)
    private let b = CGPoint(x: 120, y: 90)

    func testArrowHitMovementAndEndpoints() {
        let mark = ScreenshotMark(tool: .arrow, color: .red, width: 3, points: [a, b])
        XCTAssertTrue(mark.contains(CGPoint(x: 70, y: 60), in: area, tolerance: 4))
        XCTAssertFalse(mark.contains(CGPoint(x: 70, y: 25), in: area, tolerance: 4))
        let moved = mark.adjusted(from: a, to: .zero, handle: nil, in: area, visible: area)
        XCTAssertEqual(moved.points, [.zero, CGPoint(x: 100, y: 60)])
        let longer = moved.adjusted(from: b, to: CGPoint(x: 180, y: 150), handle: 1, in: area, visible: area)
        XCTAssertEqual(longer.points, [.zero, CGPoint(x: 180, y: 150)])
        XCTAssertEqual(mark.points, [a, b])
    }

    func testTextMovesFromRenderedAnchorAndResizes() async {
        await MainActor.run {
            let mark = ScreenshotMark(tool: .text, color: .blue, width: 20,
                                     points: [CGPoint(x: 398, y: 239)], text: "标注\nTest")
            let frame = mark.frame(in: area)
            XCTAssertTrue(area.contains(frame))
            XCTAssertTrue(mark.contains(frame.origin, in: area, tolerance: 0))
            let moved = mark.adjusted(from: frame.origin, to: a, handle: nil, in: area, visible: area)
            XCTAssertEqual(moved.frame(in: area).origin, a)
            let resized = moved.adjusted(from: a, to: b, handle: 0, in: area, visible: area)
            XCTAssertGreaterThan(resized.width, mark.width)
            XCTAssertEqual(resized.text, mark.text)
        }
    }

    func testResizeGeometryAndCropExclusion() {
        for tool in [DrawingTool.cover, .rectangle, .pen, .mosaic] {
            let mark = ScreenshotMark(tool: tool, color: .black, width: 3, points: [a,b])
            let resized = mark.adjusted(from: a, to: .zero, handle: 0, in: area, visible: area)
            XCTAssertEqual(resized.points, [.zero,b])
            let visible = CGRect(x: 10, y: 20, width: 150, height: 120)
            let moved = mark.adjusted(from: b, to: .zero, handle: nil, in: area, visible: visible)
            XCTAssertTrue(visible.contains(moved.frame(in: area)))
        }
        let crop = ScreenshotMark(tool: .crop, color: .red, width: 2, points: [a,b])
        XCTAssertFalse(crop.contains(a, in: area, tolerance: 20))
        XCTAssertTrue(crop.handles(in: area).isEmpty)
    }

    func testMovingMosaicResamplesAndPreservesEarlierCover() async throws {
        try await MainActor.run {
            let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor.white)
            context.fill(area)
            let source = try XCTUnwrap(context.makeImage())
            let cover = ScreenshotMark(tool: .cover, color: .black, width: 3, points: [a,b])
            let crop = ScreenshotMark(tool: .crop, color: .red, width: 3, points: [CGPoint(x: 10,y: 10), CGPoint(x: 390,y: 200)])
            var mask = ScreenshotMark(tool: .mosaic, color: .red, width: 3,
                                      points: [CGPoint(x: 220, y: 30), CGPoint(x: 320, y: 90)])
            XCTAssertTrue(mask.pixelate(source, viewport: area))
            let changed = mask.adjusted(from: mask.points[0], to: a, handle: nil, in: area, visible: crop.bounds)
            let next = try XCTUnwrap(ScreenshotMark.replacing(2, with: changed, in: [cover,crop,mask], image: source))
            let result = try XCTUnwrap(ScreenshotMark.render(source, next))
            XCTAssertEqual(result.width, 380)
            XCTAssertEqual(result.height, 190)
            let bitmap = NSBitmapImageRep(cgImage: result)
            XCTAssertLessThan(try XCTUnwrap(bitmap.colorAt(x: 40, y: 40)).redComponent, 0.1)
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 240, y: 40)).redComponent, 0.9)
        }
    }

    func testReturnSubmitsAndShiftReturnInsertsLineBreak() async {
        await MainActor.run {
            _ = NSApplication.shared
            let input = MarkTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 80))
            var submitted = 0
            input.submit = { submitted += 1 }
            @MainActor func press(_ flags: NSEvent.ModifierFlags) {
                input.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36)!)
            }
            input.string = "Mac"
            input.setSelectedRange(NSRange(location: 3, length: 0))
            press(.shift)
            XCTAssertEqual(input.string, "Mac\n")
            XCTAssertEqual(submitted, 0)
            press([])
            press(.command)
            XCTAssertEqual(submitted, 2)
            XCTAssertEqual(input.string, "Mac\n")
        }
    }

    func testFlickHintTracksDelayAndDistance() {
        XCTAssertTrue(Flick.hint(size: 330, delay: 0.22).contains("93 pt"))
        XCTAssertTrue(Flick.hint(size: 260, delay: 0.1).contains("55–100"))
        XCTAssertTrue(Flick.hint(size: 440, delay: 0.6).contains("55–280"))
        let shot = Flick(start: CGPoint(x: 500, y: 500), time: 0)
        for diameter: CGFloat in [260, 330, 440] {
            let points = ceil(Flick.threshold(diameter))
            for distance in [points - 1, points] {
                XCTAssertEqual(shot.qualifies(at: CGPoint(x: 500 + distance, y: 500), time: 0.15,
                    size: diameter, screen: CGRect(x: 0, y: 0, width: 1200, height: 1100)), distance == points)
            }
        }
    }
}
