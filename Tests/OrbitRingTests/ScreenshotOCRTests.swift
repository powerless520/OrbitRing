import CoreGraphics
import XCTest
@testable import OrbitRing

final class ScreenshotOCRTests: XCTestCase {
    private enum Failure: Error { case unavailable, recognition }

    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 5, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testTranscriptKeepsInteriorLinesAndSkipsSecondModel() async throws {
        let input = try image()
        let text = try await ScreenshotOCR.recognize(input, liveText: { pixels in
            XCTAssertTrue(pixels === input)
            return "\n维刻 Vekori\n  Option + 1\n繁體中文\n"
        }, vision: { _ in XCTFail("Unexpected second recognition pass"); return "" })
        XCTAssertEqual(text, "维刻 Vekori\n  Option + 1\n繁體中文")
    }

    func testBlankScanDoesNotStartAnotherModel() async throws {
        let text = try await ScreenshotOCR.recognize(image(), liveText: { _ in " \n\t" },
            vision: { _ in XCTFail("Empty scans are successful"); return "" })
        XCTAssertTrue(text.isEmpty)
    }

    func testUnsupportedAndFailedLiveTextUseVisionOnceWithSameImage() async throws {
        let input = try image()
        for unsupported in [true, false] {
            var calls = 0
            let text = try await ScreenshotOCR.recognize(input, liveText: { _ in
                if unsupported { return nil }
                throw Failure.unavailable
            }, vision: { pixels in
                XCTAssertTrue(pixels === input)
                calls += 1
                return " 本机识别\n"
            })
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(text, "本机识别")
        }
    }

    func testBothRecognizersFailWithoutDeliveringText() async throws {
        do {
            _ = try await ScreenshotOCR.recognize(image(), liveText: { _ in throw Failure.unavailable },
                vision: { _ in throw Failure.recognition })
            XCTFail("Expected recognition to fail")
        } catch Failure.recognition {}
    }

    func testCancelledAnalysisNeverFallsBack() async throws {
        do {
            _ = try await ScreenshotOCR.recognize(image(), liveText: { _ in throw CancellationError() },
                vision: { _ in XCTFail("Cancelled"); return "" })
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testWindowClosingDuringRecognitionDiscardsLateResultsAndErrors() async throws {
        let input = try image()
        for fail in [false, true] {
            let task = Task {
                try await ScreenshotOCR.recognize(input, liveText: { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    if fail { throw Failure.unavailable }
                    return "late"
                }, vision: { _ in XCTFail("Window closed"); return "" })
            }
            do { _ = try await task.value; XCTFail("Expected cancellation") }
            catch is CancellationError {}
        }
    }
}
