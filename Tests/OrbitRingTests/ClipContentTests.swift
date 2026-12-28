import AppKit
import XCTest
@testable import OrbitRing

@MainActor private final class ImageBoard: ClipboardSource {
    var automaticReadRestricted = false
    var changeCount = 1
    var offeredTypes = ["public.png"]
    var readCount = 0
    var image: ClipImage?
    func readText() -> String? { nil }
    func writeText(_ value: String) -> Bool { false }
    func imageData() -> (Data, NSPasteboard.PasteboardType)? {
        readCount += 1
        return image.map { ($0.data, $0.type) }
    }
    func writeImage(_ image: ClipImage) -> Bool { changeCount += 1; return true }
}

final class ClipContentTests: XCTestCase {
    func testRestoredTerminalKeepsItsPrimaryActionAndHonorsCustomizations() async throws {
        try await MainActor.run {
            let suite = "test.clipwheel." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { prefs.removePersistentDomain(forName: suite) }
            var profile = WheelProfile.original(actions: RingAction.dailyDefaults.map { $0.duplicate() })
            profile.actions[0].iconMode = .minimal
            let original = profile
            let menu = ClipboardWheel(profile: &profile, defaults: prefs)
            XCTAssertTrue(profile.isValid)
            let group = profile.actions[0]
            XCTAssertEqual(group.primaryAction?.kind, .terminal)
            XCTAssertEqual(group.iconMode, .minimal)
            XCTAssertEqual(group.children?.compactMap { menu.command(for: $0) }.count, 5)
            profile = original
            profile.actions[0].target = "~/Desktop"
            _ = ClipboardWheel(profile: &profile, defaults: prefs)
            XCTAssertEqual(profile.actions[0].kind, .terminal)
            prefs.set(false, forKey: "orbit.clipboard.wheel")
            profile = original
            _ = ClipboardWheel(profile: &profile, defaults: prefs)
            XCTAssertEqual(profile, original)
        }
    }

    func testSmartKindsAndConversion() {
        XCTAssertEqual(ClipKind.classify(" /tmp/file name "), .path)
        XCTAssertEqual(ClipKind.classify("https://example.com"), .link)
        XCTAssertEqual(ClipKind.classify("javascript:alert(1)"), .text)
        XCTAssertEqual(ClipKind.classify("https://example.org\nnext"), .text)
        XCTAssertEqual(ClipColor("#0af")?.rgb, "rgb(0, 170, 255)")
        XCTAssertEqual(ClipColor("rgb( 1, 255, 10)")?.hex, "#01FF0A")
        XCTAssertNil(ClipColor("rgb(0,256,0)"))
    }

    func testPinnedItemSurvivesDeduplicationAndEviction() throws {
        var buffer = ClipBuffer()
        buffer.insert("keep")
        buffer.togglePin(try XCTUnwrap(buffer.items.first?.id))
        for i in 1...40 { buffer.insert("entry \(i)") }
        buffer.insert("keep")
        XCTAssertEqual(buffer.items.first?.text, "keep")
        XCTAssertEqual(buffer.items.first?.pinned, true)
        XCTAssertEqual(buffer.items.count, 20)
        XCTAssertEqual(buffer.items.filter { $0.text == "keep" }.count, 1)
    }

    @MainActor func testImageOptInAndConcealedContent() async throws {
        let board = ImageBoard()
        let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/OrbitRingTemplate.png"))
        board.image = try XCTUnwrap(ClipImage(data, type: .png))
        let history = ClipboardHistory(defaults: nil) { board }
        defer { history.stop() }
        history.setEnabled(true)
        board.changeCount += 1
        history.sample()
        history.setImages(true)
        history.sample()
        board.offeredTypes.append("org.nspasteboard.ConcealedType")
        board.changeCount += 1
        history.sample()
        XCTAssertEqual(board.readCount, 0)
        board.offeredTypes = ["public.png"]
        board.changeCount += 1
        history.sample()
        let stale = history.imageTask
        board.changeCount += 1
        await stale?.value
        XCTAssertTrue(history.buffer.items.isEmpty)
        history.sample()
        let cleared = history.imageTask
        history.clear()
        await cleared?.value
        XCTAssertTrue(history.buffer.items.isEmpty)
        board.changeCount += 1
        history.sample()
        await history.imageTask?.value
        let clip = try XCTUnwrap(history.buffer.items.first)
        XCTAssertEqual(clip.kind, .image)
        XCTAssertTrue(history.copy(clip))
        history.setImages(false)
        XCTAssertTrue(history.buffer.items.isEmpty)
        history.setImages(true)
        history.setEnabled(false)
        history.setEnabled(true)
        XCTAssertFalse(history.images)
    }
}
