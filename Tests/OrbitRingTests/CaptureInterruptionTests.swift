import AppKit
import XCTest
@testable import OrbitRing

final class CaptureInterruptionTests: XCTestCase {
    @MainActor func testOnlyCurrentSelectionCanDeliverAndOnlyOnce() {
        let requests = PendingCapture()
        let earlier = requests.begin()
        let next = requests.begin()
        XCTAssertFalse(requests.owns(earlier))
        XCTAssertTrue(requests.owns(next))
        requests.finish(earlier) { XCTFail("Earlier capture must not replace a newer one") }
        var deliveries = 0
        requests.finish(next) { deliveries += 1 }
        requests.finish(next) { deliveries += 1 }
        XCTAssertEqual(deliveries, 1)
        XCTAssertFalse(requests.owns(next))
    }

    @MainActor func testTemporaryImageLifetimeAndReplacementDuringDelivery() throws {
        let requests = PendingCapture()
        defer { requests.cancel() }
        let first = requests.begin()
        let old = try requests.temporaryPNG(for: first)
        try Data([1]).write(to: old)
        requests.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.deletingLastPathComponent().path))
        XCTAssertThrowsError(try requests.temporaryPNG(for: first))

        let second = requests.begin()
        let read = try requests.temporaryPNG(for: second)
        try Data([2]).write(to: read)
        var replacement: URL?
        requests.finish(second) {
            XCTAssertEqual(try? Data(contentsOf: read), Data([2]))
            let third = requests.begin()
            replacement = try? requests.temporaryPNG(for: third)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: read.deletingLastPathComponent().path))
        let fresh = try XCTUnwrap(replacement)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.deletingLastPathComponent().path))
    }

    @MainActor func testEditorAndPinCopiesCannotSurviveSleepOrSupersedeANewerCopy() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let copies = ScreenshotCopies()
        let png = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let image = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: png))?.cgImage)
        let version = board.changeCount
        let cancelled = copies.prepare(image, board: board)
        copies.invalidate()
        let old = copies.prepare(image, board: board)
        let latest = copies.prepare(image, board: board)
        let afterWake = await cancelled()
        let replaced = await old()
        XCTAssertFalse(afterWake)
        XCTAssertFalse(replaced)
        XCTAssertEqual(board.changeCount, version)
        let accepted = await latest()
        XCTAssertTrue(accepted)
        let repeated = await latest()
        XCTAssertFalse(repeated)
        let pending = copies.prepare(image, board: board)
        board.clearContents()
        XCTAssertTrue(board.setString("newer", forType: .string))
        let late = await pending()
        XCTAssertFalse(late)
        XCTAssertEqual(board.string(forType: .string), "newer")
    }

    @MainActor func testOverlappingSleepAndSessionChangeRejectLateCopyAfterWake() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("unrelated copy", forType: .string))
        let version = board.changeCount
        let png = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let requests = PendingCapture()
        let monitor = TriggerMonitor(onShow: { _, _, _ in XCTFail() }, onMove: { _ in XCTFail() },
            onRelease: { _ in XCTFail() }, onCancel: {}, permissionCheck: { _ in .inputMonitoring })
        monitor.contextChanged = { [weak monitor] in
            if monitor?.suspended == true { requests.cancel() }
        }
        defer { monitor.stop() }
        let beforeSleep = requests.begin()
        func send(_ name: Notification.Name) { monitor.workspaceChanged(Notification(name: name)) }
        send(NSWorkspace.screensDidSleepNotification)
        send(NSWorkspace.sessionDidResignActiveNotification)
        XCTAssertFalse(requests.owns(beforeSleep))
        send(NSWorkspace.screensDidWakeNotification)
        XCTAssertTrue(monitor.suspended)
        send(NSWorkspace.sessionDidBecomeActiveNotification)
        XCTAssertFalse(monitor.suspended)

        let fresh = requests.begin()
        var deliveries = 0
        func complete(_ process: Process) async {
            await requests.complete(process, status: 0, destination: png, command: .copy,
                                    previousChange: version, board: board) { _ in deliveries += 1 }
        }
        await complete(beforeSleep)
        XCTAssertEqual(deliveries, 0)
        XCTAssertEqual(board.changeCount, version)
        XCTAssertEqual(board.string(forType: .string), "unrelated copy")
        await complete(fresh)
        XCTAssertEqual(deliveries, 1)
        XCTAssertEqual(board.data(forType: .png), try Data(contentsOf: png))
    }

    @MainActor func testStaleDecodeCannotDeliverOrCleanUpTheNextCapture() async throws {
        let requests = PendingCapture()
        let board = NSPasteboard.withUniqueName()
        defer { requests.cancel(); board.releaseGlobally() }
        let original = board.changeCount
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png")
        let data = try Data(contentsOf: file)
        let image = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
        for command in [CaptureCommand.copy, .recognize, .translate] {
            let first = requests.begin()
            let destination = try requests.temporaryPNG(for: first)
            var replacement: Process?
            var freshFile: URL?
            await requests.complete(first, status: 0, destination: destination, command: command,
                                    previousChange: original, board: board, decode: { _ in
                await Task.yield()
                let next = requests.begin()
                replacement = next
                freshFile = try? requests.temporaryPNG(for: next)
                return (data, image)
            }) { _ in XCTFail("Superseded decode delivered a result") }
            XCTAssertEqual(board.changeCount, original)
            XCTAssertTrue(requests.owns(try XCTUnwrap(replacement)))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().path))
            let fresh = try XCTUnwrap(freshFile)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.deletingLastPathComponent().path))
        }
    }

    @MainActor func testCancelDuringDecodeDropsErrorsAndReleasesTemporaryDirectory() async throws {
        let requests = PendingCapture()
        let board = NSPasteboard.withUniqueName()
        defer { requests.cancel(); board.releaseGlobally() }
        let version = board.changeCount
        let process = requests.begin()
        let file = try requests.temporaryPNG(for: process)
        await requests.complete(process, status: 0, destination: file, command: .copy,
                                previousChange: version, board: board, decode: { _ in
            requests.cancel()
            return nil
        }) { _ in XCTFail("Cancelled decode reported a stale error") }
        XCTAssertFalse(requests.owns(process))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
        XCTAssertEqual(board.changeCount, version)
    }

    @MainActor func testFinishedWorkerStillNeedsALiveReaderToDeliver() async throws {
        let input = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let pending = ScreenshotRecognition(input) { _ in "late" }
        let editing = ScreenshotRecognition(input) { _ in "editable" }
        _ = try await pending.result.value
        _ = try await editing.result.value
        XCTAssertTrue(pending.pending)
        XCTAssertTrue(editing.acceptResult())
        XCTAssertFalse(editing.pending)
        pending.cancel()
        XCTAssertFalse(pending.acceptResult())
        XCTAssertFalse(editing.cancelled)
        XCTAssertFalse(editing.acceptResult())
    }

    @MainActor func testInterruptionClosesOnlyReadersAwaitingDelivery() async throws {
        _ = NSApplication.shared
        let owner = ScreenshotPreview()
        let input = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let readers = (0..<3).map { _ in ScreenshotRecognition(input) { _ in "sample" } }
        let windows = readers.map { reader in
            let window = NSWindow(contentRect: NSRect(x: -16000, y: 0, width: 220, height: 120),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            owner.track(window, recognition: reader)
            return window
        }
        let draft = NSTextField(string: "unsaved edit")
        windows[0].contentView = draft
        defer { windows[0].close() }
        for reader in readers { _ = try await reader.result.value }
        XCTAssertTrue(readers[0].acceptResult())
        owner.interruptPending()
        owner.interruptPending()
        XCTAssertEqual(readers.map(\.cancelled), [false, true, true])
        XCTAssertFalse(readers[1].acceptResult())
        XCTAssertEqual(draft.stringValue, "unsaved edit")
    }
}
