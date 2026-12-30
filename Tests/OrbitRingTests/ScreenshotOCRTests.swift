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

extension ScreenshotOCRTests {
    func testRoutingStartsColdAndOnlyPreparesOnceForRepeatedUse() {
        let start = ContinuousClock.now
        var route = OCRRouting()
        XCTAssertFalse(route.preferVision(now: start))
        XCTAssertFalse(route.shouldPrepare(now: start, allowed: true))
        XCTAssertFalse(route.shouldPrepare(now: start + .seconds(95), allowed: true))
        XCTAssertFalse(route.shouldPrepare(now: start + .seconds(96), allowed: false))
        XCTAssertTrue(route.shouldPrepare(now: start + .seconds(97), allowed: true))
        XCTAssertFalse(route.shouldPrepare(now: start + .seconds(98), allowed: true))
        XCTAssertFalse(route.preferVision(now: start + .seconds(99)))
        route.ready = true
        XCTAssertTrue(route.preferVision(now: start + .seconds(100)))
        route.suspendVision(now: start + .seconds(101))
        XCTAssertFalse(route.preferVision(now: start + .seconds(102)))
        XCTAssertFalse(route.shouldPrepare(now: start + .seconds(170), allowed: true))
        XCTAssertTrue(route.preferVision(now: start + .seconds(192)))
        XCTAssertFalse(route.preferVision(now: start + .seconds(300)))
    }

    func testVisionDeadlineDistinguishesEmptyTextFromFailureAndTimeout() async throws {
        let empty = try await ScreenshotOCR.boundedVision(milliseconds: 1000) { "" }
        XCTAssertEqual(empty, "")
        let error = try await ScreenshotOCR.boundedVision(milliseconds: 1000) { throw Failure.recognition }
        XCTAssertNil(error)
        let cancelled = expectation(description: "slow request cancelled")
        let timeout = try await ScreenshotOCR.boundedVision(milliseconds: 20) {
            defer { if Task.isCancelled { cancelled.fulfill() } }
            try await Task.sleep(for: .seconds(10))
            return "late"
        }
        XCTAssertNil(timeout)
        await fulfillment(of: [cancelled], timeout: 2)
    }

    func testCancelledVisionDoesNotReportTimeoutForRetry() async throws {
        let task = Task {
            try await ScreenshotOCR.boundedVision(milliseconds: 5000) {
                try await Task.sleep(for: .seconds(10))
                return "late"
            }
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled work must not trigger a retry") }
        catch is CancellationError {}
    }

    private func largeImage(lines: Bool) throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: 2560, height: 1440, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 2560, height: 1440))
        c.setFillColor(gray: 0, alpha: 1)
        // A solid redaction alone must not trigger rescue.
        c.fill(CGRect(x: 1050, y: 300, width: 130, height: 68))
        if lines {
            for (x, y) in [(100, 1300), (300, 690), (500, 30)] {
                for i in 0..<24 {
                    c.fill(CGRect(x: x + 12 * i, y: y, width: 6, height: 10))
                }
            }
        }
        return try XCTUnwrap(c.makeImage())
    }

    func testBlankOrRedactedCaptureNeverRunsAnotherPass() async throws {
        let blank = try largeImage(lines: false)
        let result = try await ScreenshotOCR.recoverSmallText(blank, transcript: "  ") { _ in
            XCTFail("No lines"); return "hidden"
        }
        XCTAssertEqual(result, "")
        let complete = try await ScreenshotOCR.recoverSmallText(largeImage(lines: true), transcript: "already read") { _ in
            XCTFail("Do not duplicate recognized lines"); return "duplicate"
        }
        XCTAssertEqual(complete, "already read")
    }

    func testSmallTextRecoveryPreservesReadingOrderAndOriginalDetail() async throws {
        let input = try largeImage(lines: true)
        let layout = try OCRTextBands.locate(in: input)
        XCTAssertTrue(layout.tinyRows)
        let regions = layout.regions
        XCTAssertEqual(regions.count, 3)
        for (r, x) in zip(regions, [100, 300, 500]) {
            XCTAssertLessThanOrEqual(r.minX, CGFloat(x))
            XCTAssertGreaterThan(r.maxX, CGFloat(x + 280))
            XCTAssertLessThan(r.width, 600)
        }
        for (a, b) in zip(regions, regions.dropFirst()) { XCTAssertLessThanOrEqual(a.maxY, b.minY) }
        var calls = 0
        let result = try await ScreenshotOCR.recoverSmallText(input, transcript: "") { tile in
            XCTAssertEqual(CGFloat(tile.width), regions[calls].width)
            calls += 1
            return " line \(calls) "
        }
        XCTAssertEqual(result, "line 1\nline 2\nline 3")
    }

    func testCancelBetweenTilesDiscardsPartialText() async throws {
        let input = try largeImage(lines: true)
        let task = Task {
            var calls = 0
            return try await ScreenshotOCR.recoverSmallText(input, transcript: "") { _ in
                calls += 1
                XCTAssertEqual(calls, 1)
                withUnsafeCurrentTask { $0?.cancel() }
                return "partial"
            }
        }
        do { _ = try await task.value; XCTFail("No partial results") }
        catch is CancellationError {}
    }
}
