import CoreGraphics
import XCTest
@testable import OrbitRing

final class HoldGestureTests: XCTestCase {
    func testMouseTriggersAndInterruptedRelease() {
        XCTAssertEqual(TriggerKey.allCases.compactMap { $0.button }, [2, 3, 4])
        for trigger in TriggerKey.allCases where trigger.button != nil {
            var gesture = HoldGesture()
            XCTAssertEqual(gesture.flagsChanged([], trigger: trigger), .none)
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertEqual(gesture.buttonChanged(down: false), .disarm)
            XCTAssertEqual(gesture.delayElapsed(), .none)
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertEqual(gesture.delayElapsed(), .show)
            XCTAssertEqual(gesture.interrupt(block: true), .cancel)
            XCTAssertEqual(gesture.buttonChanged(down: true), .none)
            XCTAssertEqual(gesture.buttonChanged(down: false), .none)
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertEqual(gesture.delayElapsed(), .show)
            XCTAssertEqual(gesture.buttonChanged(down: false), .release)
            XCTAssertEqual(gesture.buttonChanged(down: false), .none)
        }
    }

    func testTriggerAndGestureSettings() throws {
        var config = Configuration()
        let legacy = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: legacy).gestures, GestureSettings())
        config.gestures = GestureSettings(continuous: true, dwellMs: 410, turnAngle: 75, turnDistance: 36)
        for trigger in TriggerKey.allCases {
            config.trigger = trigger
            let copy = try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(config))
            XCTAssertEqual(copy.trigger, trigger)
            XCTAssertEqual(copy.gestures, config.gestures)
            if trigger.button == nil {
                var hold = HoldGesture()
                XCTAssertEqual(hold.flagsChanged(trigger.flags, trigger: trigger), .arm)
                XCTAssertEqual(hold.flagsChanged(trigger.flags.union(.maskSecondaryFn), trigger: trigger), .disarm)
                XCTAssertEqual(hold.flagsChanged(trigger.flags, trigger: trigger), .none)
            }
        }
        var invalid = GestureSettings(dwellMs: 0, turnAngle: 91, turnDistance: 2)
        invalid.normalize()
        XCTAssertEqual(invalid, GestureSettings())
    }

    func testTapBeforeDelayIsSilent() {
        var gesture = HoldGesture()
        XCTAssertEqual(gesture.flagsChanged(.maskAlternate, trigger: .option), .arm)
        XCTAssertEqual(gesture.flagsChanged([], trigger: .option), .disarm)
        XCTAssertEqual(gesture.delayElapsed(), .none)
    }

    func testOnlyOneReleaseAfterShow() {
        var gesture = HoldGesture()
        let modifiers: CGEventFlags = [.maskAlternate, .maskAlphaShift]
        XCTAssertEqual(gesture.flagsChanged(modifiers, trigger: .option), .arm)
        XCTAssertEqual(gesture.flagsChanged(modifiers, trigger: .option), .none)
        XCTAssertEqual(gesture.delayElapsed(), .show)
        XCTAssertEqual(gesture.flagsChanged(.maskAlphaShift, trigger: .option), .release)
        XCTAssertEqual(gesture.flagsChanged([], trigger: .option), .none)
    }

    func testExtraModifierSuppressesRemainderOfShortcut() {
        var gesture = HoldGesture()
        XCTAssertEqual(gesture.flagsChanged(.maskControl, trigger: .control), .arm)
        XCTAssertEqual(gesture.delayElapsed(), .show)
        XCTAssertEqual(gesture.flagsChanged([.maskControl, .maskCommand], trigger: .control), .cancel)
        XCTAssertEqual(gesture.flagsChanged(.maskControl, trigger: .control), .none)
        XCTAssertEqual(gesture.flagsChanged([], trigger: .control), .none)
        XCTAssertEqual(gesture.flagsChanged(.maskControl, trigger: .control), .arm)
    }

    func testKeyboardOrMouseInterruptBeforeAndAfterShow() {
        var gesture = HoldGesture()
        XCTAssertEqual(gesture.flagsChanged(.maskShift, trigger: .shift), .arm)
        XCTAssertEqual(gesture.interrupt(block: true), .disarm)
        XCTAssertEqual(gesture.delayElapsed(), .none)
        XCTAssertEqual(gesture.flagsChanged(.maskShift, trigger: .shift), .none)
        XCTAssertEqual(gesture.flagsChanged([], trigger: .shift), .none)
        XCTAssertEqual(gesture.flagsChanged(.maskShift, trigger: .shift), .arm)
        XCTAssertEqual(gesture.delayElapsed(), .show)
        XCTAssertEqual(gesture.interrupt(block: true), .cancel)
        XCTAssertEqual(gesture.flagsChanged([], trigger: .shift), .none)
    }

    func testChordInEitherOrderReleasesOnceAndRequiresNeutral() {
        let both: CGEventFlags = [.maskCommand, .maskAlternate]
        for first in [CGEventFlags.maskCommand, .maskAlternate] {
            var gesture = HoldGesture()
            XCTAssertEqual(gesture.flagsChanged(first, trigger: .optionCommand), .none)
            XCTAssertEqual(gesture.flagsChanged(both, trigger: .optionCommand), .arm)
            XCTAssertEqual(gesture.delayElapsed(), .show)
            XCTAssertEqual(gesture.flagsChanged(first, trigger: .optionCommand), .release)
            XCTAssertEqual(gesture.flagsChanged(both, trigger: .optionCommand), .none)
            XCTAssertEqual(gesture.flagsChanged([], trigger: .optionCommand), .none)
            XCTAssertEqual(gesture.flagsChanged(both, trigger: .optionCommand), .arm)
        }
    }

    func testMouseRequiresPhysicalHoldAndLostReleaseNeverCommits() throws {
        for trigger in [TriggerKey.middle, .side1, .side2] {
            let button = try XCTUnwrap(trigger.button)
            var gesture = HoldGesture()
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertTrue(gesture.stillHeld(trigger: trigger, flags: [], buttons: 0) { $0 == button })
            XCTAssertTrue(gesture.stillHeld(trigger: trigger, flags: [], buttons: 1 << button) { $0 == button })
            XCTAssertFalse(gesture.stillHeld(trigger: trigger, flags: [], buttons: 1) { _ in true })
            XCTAssertFalse(gesture.stillHeld(trigger: trigger, flags: .maskShift, buttons: 0) { _ in true })
            XCTAssertEqual(gesture.delayElapsed(), .show)
            XCTAssertFalse(gesture.stillHeld(trigger: trigger, flags: [], buttons: 0) { _ in false })
            XCTAssertEqual(gesture.interrupt(block: false), .cancel)
            XCTAssertFalse(gesture.captured)
            XCTAssertEqual(gesture.buttonChanged(down: false), .none)
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertEqual(gesture.buttonChanged(down: false), .disarm)
            XCTAssertFalse(gesture.captured)
            XCTAssertEqual(gesture.buttonChanged(down: true), .arm)
            XCTAssertEqual(gesture.interrupt(block: false), .disarm)
            XCTAssertFalse(gesture.captured)
        }
    }

    func testPermissionsAndPrimaryActionFollowMissingAccess() {
        func unexpected() -> Bool { XCTFail("Unnecessary accessibility check"); return false }
        for trigger in TriggerKey.allCases {
            let first = TriggerPermission.check(trigger, input: false, accessibility: unexpected())
            XCTAssertEqual(AccessState.disconnected(first).helpButton, "打开输入监控设置")
            if trigger.button != nil {
                let missing = TriggerPermission.check(trigger, input: true, accessibility: false)
                XCTAssertEqual(AccessState.disconnected(missing).helpButton, "打开辅助功能设置")
            } else {
                XCTAssertEqual(TriggerPermission.check(trigger, input: true, accessibility: unexpected()), .ready)
                XCTAssertTrue(HoldGesture().stillHeld(trigger: trigger, flags: trigger.flags, buttons: 0) { _ in unexpected() })
            }
            let ready = TriggerPermission.check(trigger, input: true, accessibility: true)
            XCTAssertEqual(ready, .ready)
            XCTAssertEqual(AccessState.disconnected(ready).helpButton, "重新连接")
        }
    }

    @MainActor
    func testEnablingFromAnOlderMenuDoesNotPauseAReconnectedMonitor() {
        let model = AppModel(config: Configuration(), persists: false)
        // The menu offered Enable, but a retry connected before the click was delivered.
        model.access = .running
        model.setListening(true)
        XCTAssertTrue(model.config.enabled)
        model.setListening(false)
        XCTAssertFalse(model.config.enabled)
        XCTAssertEqual(model.access, .paused)
        XCTAssertFalse(model.showsAccess)
    }

    @MainActor
    func testAccessHelpDoesNotModifyTheLayoutOrEnableWheelShortcuts() {
        let config = Configuration()
        let model = AppModel(config: config, persists: false)
        model.showsAccess = true
        XCTAssertFalse(model.acceptsWheelShortcuts)
        model.refreshAccess(knownPermission: .inputMonitoring)
        XCTAssertEqual(model.access, .needsPermission)
        model.showsAccess = false
        XCTAssertTrue(model.acceptsWheelShortcuts)
        XCTAssertEqual(model.config, config)
    }
}
