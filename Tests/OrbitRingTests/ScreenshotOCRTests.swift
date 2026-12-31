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

    func testOnlyPreviewIsReducedAndThinSelectionsRemainVisible() async throws {
        let small = try image()
        let original = await ScreenshotPreviewSize.text.render(small)
        XCTAssertTrue(original === small)
        for (w, h, targetWidth, targetHeight) in [(3840, 2160, 569, 320), (3000, 1, 1280, 1), (1, 4000, 1, 320)] {
            let preview = await ScreenshotPreviewSize.text.render(try image(width: w, height: h))
            let reduced = try XCTUnwrap(preview)
            XCTAssertEqual(reduced.width, targetWidth)
            XCTAssertEqual(reduced.height, targetHeight)
        }
    }

    func testCardAndHistoryUseBoundedPixelsWithoutUpscaling() async throws {
        let size = ScreenshotPreviewSize.thumbnail
        let small = try image(width: 200, height: 120)
        let original = await size.render(small)
        XCTAssertTrue(original === small)
        for (w, h, tw, th) in [(3840, 2160, 455, 256), (2160, 3840, 144, 256),
                               (3000, 1, 800, 1), (1, 4000, 1, 256)] {
            let source = try image(width: w, height: h)
            let preview = await size.render(source)
            let pixels = try XCTUnwrap(preview)
            XCTAssertEqual(pixels.width, tw)
            XCTAssertEqual(pixels.height, th)
            XCTAssertTrue(size.fits(pixels))
            XCTAssertEqual(source.width, w)
            XCTAssertEqual(source.height, h)
        }
    }

    func testCancelledThumbnailDoesNotDeliverPixels() async throws {
        let source = try image(width: 1600, height: 900)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ScreenshotPreviewSize.thumbnail.render(source)
        }
        let result = await task.value
        XCTAssertNil(result)
    }

    @MainActor func testThumbnailsKeepColorChannelsAndTransparency() async throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: 1600, height: 800))
        context.setFillColor(CGColor(red: 1, green: 0.25, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        let source = try XCTUnwrap(context.makeImage())
        let original = try XCTUnwrap(NSBitmapImageRep(cgImage: source).colorAt(x: 400, y: 50)?.usingColorSpace(.sRGB))
        for size in [ScreenshotPreviewSize.thumbnail, .text] {
            let result = await size.render(source)
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(result))
            let color = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 4, y: 50)?.usingColorSpace(.sRGB))
            XCTAssertEqual(color.redComponent, original.redComponent, accuracy: 0.02)
            XCTAssertEqual(color.greenComponent, original.greenComponent, accuracy: 0.02)
            XCTAssertEqual(color.blueComponent, original.blueComponent, accuracy: 0.02)
            XCTAssertEqual(color.alphaComponent, 0.5, accuracy: 0.02)
            XCTAssertEqual(rep.colorAt(x: 3 * rep.pixelsWide / 4, y: 50)?.alphaComponent, 0)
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

    private var sparseBands: OCRTextBands {
        OCRTextBands(regions: [100, 900, 1700].map { CGRect(x: 100, y: $0, width: 340, height: 66) },
                     tinyRows: true)
    }

    func testLargePartialRecoveryNeedsAllRegionsAndExactMatches() async throws {
        let pixels = try image(width: 2048, height: 2048)
        let original = "price = 12.50"
        for (tiles, expected) in [
            (["标题", original, "结束"], "标题\nprice = 12.50\n结束"),
            (["标题", "price = 1250", "结束"], original),
            (["标题", original, ""], original),
            (["标题\n" + original, original, "结束"], original)
        ] {
            var next = tiles.makeIterator()
            let result = try await ScreenshotOCR.recoverSmallText(pixels, transcript: original, bands: sparseBands) { _ in
                try XCTUnwrap(next.next())
            }
            XCTAssertEqual(result, expected)
        }
        let failed = try await ScreenshotOCR.recoverSmallText(pixels, transcript: original, bands: sparseBands) { _ in
            throw Failure.recognition
        }
        XCTAssertEqual(failed, original)
        do {
            _ = try await ScreenshotOCR.recoverSmallText(pixels, transcript: original, bands: sparseBands) { _ in
                throw CancellationError()
            }
            XCTFail("Closing the reader must discard even a partial transcript")
        } catch is CancellationError {}
    }

    func testPartialRecoveryPreservesOrderWithoutGuessingAtRepeatedLines() async throws {
        let pixels = try image(width: 2048, height: 2048)
        for (initial, expected) in [("first\nlast", "first\nsecond\nlast"),
                                    ("last\nfirst", "last\nfirst"), ("first\nfirst", "first\nfirst")] {
            var tiles = ["first", "second", "last"].makeIterator()
            let text = try await ScreenshotOCR.recoverSmallText(pixels, transcript: initial, bands: sparseBands) { _ in
                try XCTUnwrap(tiles.next())
            }
            XCTAssertEqual(text, expected)
        }
    }

    func testPartialRecoverySkipsNarrowCapturesOrdinaryTypeAndCompleteResults() async throws {
        let full = try image(width: 2048, height: 2048)
        let strip = try image(width: 2800, height: 200)
        let normal = OCRTextBands(regions: sparseBands.regions, tinyRows: false)
        for (pixels, bands, text) in [(full, normal, "title"), (strip, sparseBands, "short"),
                                      (full, sparseBands, "first\nsecond\nlast")] {
            let result = try await ScreenshotOCR.recoverSmallText(pixels, transcript: text, bands: bands) { _ in
                XCTFail("Unexpected second pass")
                return ""
            }
            XCTAssertEqual(result, text)
        }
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
