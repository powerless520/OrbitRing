import AppKit
import XCTest
@testable import OrbitRing

final class TriggerProbeTests: XCTestCase {
    private var probe = TriggerProbe()
    private var owner: pid_t? = 12
    private var app: String? = "test.editor"
    private var enabled = true
    private var lookups = 0

    @discardableResult
    private func event(_ type: CGEventType, _ flags: CGEventFlags = [], _ ms: UInt64,
                       trigger: TriggerKey = .option, button: Int? = nil) -> String? {
        probe.observe(type, flags: flags, button: button, at: ms * 1_000_000,
                      trigger: trigger, delay: 0.22, front: {
            self.lookups += 1
            return (self.owner, self.app)
        }, enabled: { _ in self.enabled })
    }

    func testOnlyMatchingTriggerQueriesTheForegroundAndStartsTheTimeout() {
        for _ in 0..<200 {
            XCTAssertNil(event(.keyDown, [], 1))
            XCTAssertNil(event(.scrollWheel, [], 2))
            XCTAssertNil(event(.flagsChanged, .maskShift, 3))
        }
        XCTAssertEqual(lookups, 0)
        XCTAssertTrue(probe.timeoutMessage.contains("未检测到触发"))
        event(.flagsChanged, .maskAlternate, 4)
        XCTAssertTrue(probe.timeoutMessage.contains("请松开"))
    }

    func testThresholdUsesEventTimesEvenWhenCallbacksRunBackToBack() {
        for duration: UInt64 in [219, 220, 350] {
            probe = TriggerProbe()
            XCTAssertNil(event(.flagsChanged, .maskAlternate, 800))
            XCTAssertNil(event(.flagsChanged, .maskAlternate, 990))
            let result = event(.flagsChanged, [], 800 + duration)
            XCTAssertEqual(result?.contains("已检测到长按"), duration >= 220)
            XCTAssertTrue(result?.contains("\(duration) 毫秒") == true)
        }
        probe = TriggerProbe()
        event(.flagsChanged, .maskAlternate, 4)
        XCTAssertTrue(event(.flagsChanged, [], 2)?.contains("计时异常") == true)
    }

    func testChordStartsAtLastModifierAndEndsAtFirstRelease() {
        XCTAssertNil(event(.flagsChanged, .maskControl, 10, trigger: .optionControl))
        XCTAssertEqual(lookups, 0)
        event(.flagsChanged, [.maskAlternate, .maskControl], 100, trigger: .optionControl)
        XCTAssertTrue(event(.flagsChanged, .maskControl, 280, trigger: .optionControl)?.contains("仅按住 180") == true)
    }

    func testMouseProbeUsesOnlyConfiguredButtonAndDetectsInterruption() {
        XCTAssertNil(event(.otherMouseDown, [], 0, trigger: .side1, button: 2))
        XCTAssertEqual(lookups, 0)
        event(.otherMouseDown, [], 10, trigger: .side1, button: 3)
        event(.otherMouseDragged, [], 20, trigger: .side1, button: 3)
        XCTAssertTrue(event(.otherMouseUp, [], 230, trigger: .side1, button: 3)?.contains("已检测到长按") == true)
        probe = TriggerProbe()
        event(.otherMouseDown, [], 10, trigger: .side1, button: 3)
        event(.otherMouseDown, [], 50, trigger: .side1, button: 4)
        XCTAssertTrue(event(.otherMouseUp, [], 260, trigger: .side1, button: 3)?.contains("打断") == true)
    }

    func testFirstFailureSurvivesLaterFocusChangeOrOtherInput() {
        enabled = false
        event(.flagsChanged, .maskAlternate, 20)
        probe.focusChanged()
        event(.keyDown, .maskAlternate, 40)
        XCTAssertTrue(event(.flagsChanged, [], 320)?.contains("停用") == true)
        probe = TriggerProbe()
        enabled = true
        app = nil
        event(.flagsChanged, .maskAlternate, 20)
        XCTAssertTrue(event(.flagsChanged, [], 320)?.contains("无法识别") == true)
        probe = TriggerProbe()
        app = "test.editor"
        event(.flagsChanged, .maskAlternate, 20)
        owner = 13
        XCTAssertTrue(event(.flagsChanged, [], 320)?.contains("发生变化") == true)
        probe = TriggerProbe()
        event(.flagsChanged, .maskAlternate, 20)
        probe.focusChanged()
        XCTAssertTrue(event(.flagsChanged, [], 320)?.contains("发生变化") == true)
    }

    @MainActor func testManualProbeRefreshesMissingAccessWithoutInstallingATap() {
        var checks = 0
        var last: TriggerPermission?
        let monitor = TriggerMonitor(onShow: { _,_,_ in XCTFail() }, onMove: { _ in XCTFail() },
            onRelease: { _ in XCTFail() }, onCancel: {}, permissionCheck: { _ in
                checks += 1
                return checks == 1 ? .inputMonitoring : .accessibility
            })
        monitor.trigger = .side1
        monitor.onConnection = { last = $0 }
        monitor.start()
        defer { monitor.stop() }
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(last, .inputMonitoring)
        var message = ""
        monitor.diagnose { message = $0 }
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(last, .accessibility)
        XCTAssertTrue(message.contains("辅助功能"))
        XCTAssertFalse(monitor.diagnosing)
        XCTAssertFalse(monitor.isListening)
        monitor.isEnabled = false
        XCTAssertNil(monitor.recheck())
        monitor.diagnose { message = $0 }
        XCTAssertTrue(message.contains("暂停"))
        XCTAssertEqual(checks, 2)
    }

    @MainActor func testChangingTriggerOrDelayClearsAnObsoleteResult() {
        let model = AppModel(config: .fresh, persists: false)
        model.probeSummary = "previous"
        model.config.trigger = .controlShift
        XCTAssertTrue(model.probeSummary.isEmpty)
        model.probeSummary = "earlier"
        model.config.delay = 0.37
        XCTAssertTrue(model.probeSummary.isEmpty)
        model.config.enabled = false
        model.refreshDiagnostics()
        XCTAssertEqual(model.access, .paused)
        XCTAssertFalse(model.config.enabled)
    }
}
