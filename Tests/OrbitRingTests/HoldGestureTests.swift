import CoreGraphics
import XCTest
@testable import OrbitRing

final class HoldGestureTests: XCTestCase {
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
}
