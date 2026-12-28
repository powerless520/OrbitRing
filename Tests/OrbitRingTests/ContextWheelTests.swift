import AppKit
import XCTest
@testable import OrbitRing

final class ContextWheelTests: XCTestCase {
    func testAutomaticShortcutsRespectRulesAndLeaveDefaultsIntact() throws {
        let suite = "test.context." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let id = "com.apple.Safari"
        var config = Configuration()
        let original = config.profiles[0]
        let active = ContextWheel.applying(config, to: original, bundle: id, defaults: prefs)
        XCTAssertTrue(active.isValid)
        XCTAssertEqual(active.actions.count, 5)
        XCTAssertEqual(active.actions[4].children?.count, 8)
        XCTAssertEqual(active.actions[4].children?.compactMap(\.chord).count, 3)
        XCTAssertEqual(active.actions[4].primaryID, original.actions[4].primaryID)
        XCTAssertEqual(original.actions[4].children?.count, 5)
        var restored = WheelProfile.original(actions: RingAction.dailyDefaults.map { $0.duplicate() })
        XCTAssertEqual(ContextWheel.applying(config, to: restored, bundle: id, defaults: prefs).actions[4].children?.count, 8)
        restored.actions[4].name = "我的窗口"
        XCTAssertEqual(ContextWheel.applying(config, to: restored, bundle: id, defaults: prefs), restored)
        config.rules = [AppRule(id: id, name: "Safari", profileID: original.id)]
        XCTAssertEqual(ContextWheel.applying(config, to: original, bundle: id, defaults: prefs), original)
        config.rules = []
        prefs.set(false, forKey: ContextWheel.enabledKey)
        XCTAssertEqual(ContextWheel.applying(config, to: original, bundle: id, defaults: prefs), original)
    }

    @MainActor func testDragOnlyAcceptsOptionInOriginalFinderProcess() async {
        XCTAssertTrue(FileDropWheel.acceptsDrag(modifiers: .option, sourcePID: 12, frontPID: 12))
        XCTAssertTrue(FileDropWheel.acceptsDrag(modifiers: [.option, .capsLock], sourcePID: 12, frontPID: 12))
        for flags: NSEvent.ModifierFlags in [[], .shift, [.option, .command], [.option, .control], [.option, .shift]] {
            XCTAssertFalse(FileDropWheel.acceptsDrag(modifiers: flags, sourcePID: 12, frontPID: 12))
        }
        XCTAssertFalse(FileDropWheel.acceptsDrag(modifiers: .option, sourcePID: 12, frontPID: 13))
        XCTAssertFalse(FileDropWheel.acceptsDrag(modifiers: .option, sourcePID: 12, frontPID: nil))
    }

    @MainActor func testReconnectOnlyWhenSessionAndScreenAreReady() async {
        var checks = 0
        var interruptions = 0
        let monitor = TriggerMonitor(onShow: { _, _, _ in XCTFail() }, onMove: { _ in XCTFail() },
            onRelease: { _ in XCTFail() }, onCancel: {}, permissionCheck: { _ in checks += 1; return .inputMonitoring })
        monitor.interruptDelivery = { interruptions += 1 }
        monitor.start()
        defer { monitor.stop() }
        XCTAssertEqual(checks, 1)
        let initial = interruptions
        func notify(_ name: Notification.Name) { monitor.workspaceChanged(Notification(name: name)) }
        notify(NSWorkspace.sessionDidResignActiveNotification)
        notify(NSWorkspace.screensDidSleepNotification)
        notify(NSWorkspace.willSleepNotification)
        notify(NSWorkspace.screensDidSleepNotification)
        XCTAssertEqual(interruptions, initial + 1)
        notify(NSWorkspace.screensDidWakeNotification)
        notify(NSWorkspace.didWakeNotification)
        monitor.recheck()
        XCTAssertTrue(monitor.suspended)
        XCTAssertEqual(checks, 1)
        notify(NSWorkspace.sessionDidBecomeActiveNotification)
        XCTAssertFalse(monitor.suspended)
        XCTAssertEqual(checks, 2)
        monitor.isEnabled = false
        notify(NSWorkspace.willSleepNotification)
        notify(NSWorkspace.didWakeNotification)
        XCTAssertEqual(checks, 2)
        monitor.isEnabled = true
        XCTAssertEqual(checks, 3)
        XCTAssertFalse(monitor.isListening)
    }

    func testNoDestinationOverwriteOrRecursion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let a = root.appendingPathComponent("a")
        XCTAssertThrowsError(try DropCommand.destinations([a], folder: output))
        try FileManager.default.createDirectory(at: a, withIntermediateDirectories: false)
        let child = a.appendingPathComponent("child.txt")
        try Data().write(to: child)
        XCTAssertThrowsError(try DropCommand.destinations([a, child], folder: output))
        XCTAssertThrowsError(try DropCommand.destinations([child, a], folder: output))
        XCTAssertThrowsError(try DropCommand.destinations([child, root.appendingPathComponent("missing")], folder: output))
        XCTAssertEqual(try DropCommand.destinations([a], folder: output).first?.lastPathComponent, "a")
        XCTAssertThrowsError(try DropCommand.destinations([a,a], folder: output))
        XCTAssertThrowsError(try DropCommand.destinations([root], folder: output))
        try Data().write(to: output.appendingPathComponent("a"))
        XCTAssertThrowsError(try DropCommand.destinations([a], folder: output))
    }
}
