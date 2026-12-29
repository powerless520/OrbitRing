import AppKit
import SwiftUI
import XCTest
@testable import OrbitRing

final class ScreenshotOCRTests: XCTestCase {
    private enum Failure: Error { case unavailable, recognition }

    private func image(width: Int = 8, height: Int = 5) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    func testOnlyPreviewIsReducedAndThinSelectionsRemainVisible() throws {
        let small = try image()
        XCTAssertTrue(ScreenshotOCR.preview(small) === small)
        for (w, h, targetWidth, targetHeight) in [(3840, 2160, 569, 320), (3000, 1, 1280, 1), (1, 4000, 1, 320)] {
            let reduced = try XCTUnwrap(ScreenshotOCR.preview(image(width: w, height: h)))
            XCTAssertEqual(reduced.width, targetWidth)
            XCTAssertEqual(reduced.height, targetHeight)
        }
    }

    @MainActor func testRecognitionAndPreviewBothRespectCoverAndCrop() async throws {
        let original = try image(width: 1000, height: 600)
        let cover = ScreenshotMark(tool: .cover, color: .black, width: 2,
            points: [CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 500)])
        let crop = ScreenshotMark(tool: .crop, color: .red, width: 2,
            points: [CGPoint(x: 100, y: 100), CGPoint(x: 900, y: 500)])
        let edited = try XCTUnwrap(ScreenshotMark.render(original, [cover, crop]))
        let read = ScreenshotRecognition(edited) { pixels in
            XCTAssertTrue(pixels === edited)
            return "\(pixels.width)x\(pixels.height)"
        }
        let text = try await read.result.value
        XCTAssertEqual(text, "800x400")
        let preview = await read.preview.value
        let thumbnail = try XCTUnwrap(preview)
        XCTAssertEqual(thumbnail.width, 640)
        XCTAssertEqual(thumbnail.height, 320)
        for bitmap in [edited, thumbnail] {
            let rep = NSBitmapImageRep(cgImage: bitmap)
            let left = try XCTUnwrap(rep.colorAt(x: bitmap.width / 4, y: bitmap.height / 2)?.usingColorSpace(.sRGB))
            let right = try XCTUnwrap(rep.colorAt(x: 3 * bitmap.width / 4, y: bitmap.height / 2)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(left.redComponent, 0.02)
            XCTAssertGreaterThan(right.redComponent, 0.98)
        }
    }

    @MainActor func testCancellingOneWindowDiscardsItsLateResultOnly() async throws {
        let started = expectation(description: "first request started")
        let first = ScreenshotRecognition(try image()) { _ in
            started.fulfill()
            try? await Task.sleep(for: .seconds(10))
            return "stale result"
        }
        await fulfillment(of: [started], timeout: 2)
        let other = ScreenshotRecognition(try image()) { _ in "second" }
        first.cancel()
        first.cancel()
        do { _ = try await first.result.value; XCTFail("Closed window returned a result") }
        catch is CancellationError {}
        let result = try await other.result.value
        XCTAssertEqual(result, "second")
        XCTAssertFalse(other.cancelled)
    }

    func testCancellationDuringFallbackDoesNotDeliverItsTranscript() async throws {
        let pixels = try image()
        let work = Task {
            try await ScreenshotOCR.recognize(pixels, liveText: { _ in nil }, vision: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return "late"
            })
        }
        do { _ = try await work.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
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
