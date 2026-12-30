import AppKit
import XCTest
@testable import OrbitRing

final class FrozenCaptureTests: XCTestCase {
    func testMixedScaleReverseDragAndClipping() {
        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let reverse = CGRect(x: 125, y: 70, width: -100, height: -60)
        XCTAssertEqual(CaptureOptions.pixelRect(reverse, in: bounds, width: 1920, height: 1080),
                       CGRect(x: 37, y: 15, width: 151, height: 90))
        XCTAssertEqual(CaptureOptions.pixelRect(reverse, in: bounds, width: 2560, height: 1440),
                       CGRect(x: 50, y: 20, width: 200, height: 120))
        let edge = CGRect(x: -4, y: 715, width: 18, height: 22)
        XCTAssertEqual(CaptureOptions.pixelRect(edge, in: bounds, width: 1280, height: 720),
                       CGRect(x: 0, y: 715, width: 14, height: 5))
        for invalid in [CGRect.zero, CGRect(x: 0, y: 0, width: 1, height: 27),
                        CGRect(x: -80, y: -35, width: 12, height: 5)] {
            XCTAssertNil(CaptureOptions.pixelRect(invalid, in: bounds, width: 2560, height: 1440))
        }
    }

    private func sample() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 12, height: 10, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 2, y: 7, width: 4, height: 2))
        let frozen = try XCTUnwrap(ctx.makeImage())
        ctx.clear(CGRect(x: 0, y: 0, width: 12, height: 10))
        return try XCTUnwrap(CaptureOptions.copyRegion(frozen, CGRect(x: 2, y: 1, width: 4, height: 4)))
    }

    func testCropPreservesFrozenTopRowsAndOwnsOnlySelection() throws {
        let image = try sample()
        XCTAssertEqual(image.width, 4)
        XCTAssertEqual(image.height, 4)
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(bytes.count, image.bytesPerRow * image.height)
        XCTAssertEqual(Array(bytes.prefix(4)), [255, 0, 0, 255])
        XCTAssertEqual(bytes[3 * image.bytesPerRow + 3], 0)
    }

    @MainActor func testFrozenActionsReuseCropAndRespectClipboardChanges() async throws {
        let image = try sample()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let original = board.changeCount
        for operation in [CaptureCommand.pin, .edit, .saveAs, .recognize, .translate] {
            guard case .process(let pixels, let command) = await ActionRunner.frozenResult(
                image, command: operation, previousChange: original, board: board) else { return XCTFail() }
            XCTAssertTrue(pixels === image)
            XCTAssertEqual(command, operation)
        }
        XCTAssertEqual(board.changeCount, original)
        board.clearContents()
        board.setString("保留", forType: .string)
        guard case .preview(_, _, .some(let retry)) = await ActionRunner.frozenResult(
            image, command: .copy, previousChange: original, board: board) else { return XCTFail() }
        XCTAssertEqual(board.string(forType: .string), "保留")
        XCTAssertEqual(NSBitmapImageRep(data: retry)?.pixelsWide, image.width)
        let updated = board.changeCount
        guard case .notice = await ActionRunner.frozenResult(
            image, command: .copy, previousChange: updated, board: board, isCurrent: { false })
        else { return XCTFail("Cancelled selection must not deliver") }
        XCTAssertEqual(board.changeCount, updated)
        guard case .preview(_, _, nil) = await ActionRunner.frozenResult(
            image, command: .copy, previousChange: board.changeCount, board: board) else { return XCTFail() }
        let result = try XCTUnwrap(board.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) })
        XCTAssertEqual(result.pixelsWide, 4)
        XCTAssertEqual(result.pixelsHigh, 4)
    }
}
