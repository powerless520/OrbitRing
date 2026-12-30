import AppKit
import XCTest
@testable import OrbitRing

final class WindowReuseTests: XCTestCase {
    @MainActor
    private func studio(_ model: AppModel) -> StudioWindow {
        _ = NSApplication.shared
        let window = StudioWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 650),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.wheelModel = model
        window.contentView = NSView()
        return window
    }

    @MainActor
    func testFirstCloseReleasesContentAndOnlyRepeatedCloseCanReuse() {
        let model = AppModel(config: Configuration(), persists: false)
        var time = 20.0
        let cache = WindowReuse<StudioWindow>(lifetime: 1.5) { time }
        let first = studio(model)
        let next = studio(model)
        defer { first.close(); next.close() }
        cache.store(first, onlyIfRepeated: true)
        XCTAssertNil(first.contentView)
        XCTAssertNil(cache.take())
        time += 0.5
        cache.store(next, onlyIfRepeated: true)
        XCTAssertTrue(cache.take() === next)
        XCTAssertNotNil(next.contentView)
        XCTAssertNil(cache.take())
        time += 3
        cache.store(next, onlyIfRepeated: true)
        XCTAssertNil(cache.take())
        XCTAssertNil(next.contentView)
    }

    @MainActor
    func testLateRunLoopCannotReuseExpiredWindowAndDiscardResetsBurst() {
        let model = AppModel(config: Configuration(), persists: false)
        var time = 1.0
        let cache = WindowReuse<StudioWindow>(lifetime: 2) { time }
        let first = studio(model)
        let replacement = studio(model)
        defer { first.close(); replacement.close() }
        cache.store(first)
        cache.store(replacement)
        XCTAssertNil(first.contentView)
        time += 2
        XCTAssertNil(cache.take())
        XCTAssertNil(replacement.contentView)
        first.contentView = NSView()
        cache.store(first)
        cache.discard()
        XCTAssertNil(first.contentView)
        replacement.contentView = NSView()
        cache.store(replacement, onlyIfRepeated: true)
        XCTAssertNil(cache.take())
        XCTAssertNil(replacement.contentView)
    }

    @MainActor
    func testExpiryReleasesUnclaimedViewAndNeverDetachesActiveOne() async throws {
        let model = AppModel(config: Configuration(), persists: false)
        let cache = WindowReuse<StudioWindow>(lifetime: 0.04, now: { 0 })
        let window = studio(model)
        defer { window.close() }
        cache.store(window)
        XCTAssertTrue(cache.take() === window)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(window.contentView)
        cache.store(window)
        for _ in 0..<50 where window.contentView != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(window.contentView)
        XCTAssertNil(cache.take())
    }

    @MainActor
    func testAutomaticFieldFocusIsResignedButCompositionAndUndoPreventReuse() {
        let model = AppModel(config: Configuration(), persists: false)
        let window = studio(model)
        defer { window.close() }
        let field = NSTextView(frame: NSRect(x: 10, y: 10, width: 200, height: 40))
        field.isFieldEditor = true
        field.allowsUndo = true
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertTrue(window.endSession())
        XCTAssertFalse(window.firstResponder is NSTextView)

        window.wheelModel = model
        XCTAssertTrue(window.makeFirstResponder(field))
        field.setMarkedText("wei", selectedRange: NSRange(location: 3, length: 0),
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(field.hasMarkedText())
        XCTAssertFalse(window.endSession())

        window.wheelModel = model
        field.unmarkText()
        field.undoManager?.registerUndo(withTarget: field) { _ in }
        XCTAssertEqual(field.undoManager?.canUndo, true)
        XCTAssertFalse(window.endSession())
        field.undoManager?.removeAllActions()
    }

    @MainActor
    func testEditCommittedWhileResigningFocusIsNotParked() {
        final class Field: NSTextView {
            var onEnd: (() -> Void)?
            override func resignFirstResponder() -> Bool {
                guard super.resignFirstResponder() else { return false }
                onEnd?()
                return true
            }
        }
        let model = AppModel(config: Configuration(), persists: false)
        let window = studio(model)
        defer { window.close() }
        let field = Field(frame: NSRect(x: 10, y: 10, width: 200, height: 40))
        field.isFieldEditor = true
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        field.onEnd = { model.duplicateAction() }
        XCTAssertTrue(model.canReuseStudio)
        XCTAssertFalse(window.endSession())
        XCTAssertTrue(model.canUndoEdit)
    }

    @MainActor
    func testInputFocusAndSpecialWindowsNeverEnterTheBurstCache() throws {
        let model = AppModel(config: Configuration(), persists: false)
        let window = studio(model)
        defer { window.close() }
        let field = NSTextView(frame: NSRect(x: 10, y: 10, width: 200, height: 40))
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertFalse(window.endSession())
        XCTAssertTrue(window.makeFirstResponder(nil))
        window.wheelModel = model
        window.level = .floating
        XCTAssertFalse(window.endSession())
        window.level = .normal
        window.wheelModel = model
        model.showsPlugins = true
        XCTAssertFalse(window.endSession())
        model.showsPlugins = false
        model.showsSounds = true
        XCTAssertFalse(model.canReuseStudio)
        model.showsSounds = false
        XCTAssertTrue(model.canReuseStudio)
    }

    @MainActor
    func testStopDropsParkedStudioBeforeTheDeadline() {
        let cache = WindowReuse<StudioWindow>(lifetime: 10)
        let model = AppModel(config: Configuration(), persists: false)
        let window = studio(model)
        defer { window.close() }
        model.discardClosedStudio = { cache.discard() }
        cache.store(window)
        model.stop()
        XCTAssertNil(cache.take())
        XCTAssertNil(window.contentView)
    }

    @MainActor
    func testEndingAStudioSessionInvalidatesOldTargetsAndRejectsEditing() throws {
        let model = AppModel(config: Configuration(), persists: false)
        let window = studio(model)
        defer { window.close() }
        let oldID = window.layoutID
        let prior = try StudioTarget(keyWindow: window)
        XCTAssertTrue(window.endSession())
        XCTAssertNil(window.wheelModel)
        XCTAssertNotEqual(window.layoutID, oldID)
        window.wheelModel = model
        XCTAssertThrowsError(try prior.frame())
        model.duplicateAction()
        XCTAssertTrue(model.canUndoEdit)
        XCTAssertFalse(window.endSession())
        model.clearWheelHistory()
        XCTAssertTrue(model.canReuseStudio)
        model.page = .tools
        XCTAssertFalse(model.canReuseStudio)
        model.page = .wheel
        model.showsAccess = true
        XCTAssertFalse(model.canReuseStudio)
        model.showsAccess = false
        model.pauseForLocalInput(true)
        XCTAssertFalse(model.canReuseStudio)
    }
}
