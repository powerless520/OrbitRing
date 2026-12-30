import Foundation
import XCTest
@testable import OrbitRing

private final class SaveLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    private var usedMain = false
    func append(_ config: Configuration) {
        lock.lock()
        defer { lock.unlock() }
        usedMain = usedMain || Thread.isMainThread
        values.append(config.size)
    }
    func read() -> ([Double], Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (values, usedMain)
    }
}

final class PerformanceTests: XCTestCase {
    @MainActor
    func testBurstPersistsOnlyLatestSnapshotAndExitFlushes() {
        let log = SaveLog()
        let saver = ConfigurationSaver { log.append($0); return true }
        var config = Configuration()
        for i in 0..<160 {
            config.size = Double(260 + i % 19 * 10)
            saver.schedule(config)
        }
        XCTAssertEqual(log.read().0, [])
        let first = config.size
        saver.submit()
        config.size = 415
        saver.schedule(config)
        saver.finish()
        saver.finish()
        XCTAssertEqual(log.read().0, [first, 415])
        XCTAssertFalse(log.read().1)
    }

    @MainActor
    func testTrailingSaveRunsWithoutClosingEditor() async {
        let done = expectation(description: "saved from background")
        let log = SaveLog()
        let saver = ConfigurationSaver { value in log.append(value); done.fulfill(); return true }
        var config = Configuration()
        saver.schedule(config)
        config.size = 420
        saver.schedule(config)
        await fulfillment(of: [done], timeout: 3)
        saver.finish()
        XCTAssertEqual(log.read().0, [420])
        XCTAssertFalse(log.read().1)
    }

    @MainActor
    func testSaveFailureAndRetryReportOnlyTheNewestRevision() async {
        let failed = expectation(description: "unsaved")
        let retried = expectation(description: "saved")
        let saver = ConfigurationSaver { $0.size == 410 }
        var reports: [Bool] = []
        saver.didSave = { success in
            reports.append(success)
            if success { retried.fulfill() } else { failed.fulfill() }
        }
        var config = Configuration()
        config.size = 410
        saver.schedule(config)
        saver.finish()
        // Before the callback can run, supersede the successful snapshot.
        config.size = 420
        saver.schedule(config)
        saver.submit()
        await fulfillment(of: [failed], timeout: 3)
        XCTAssertEqual(reports, [false])
        config.size = 410
        saver.schedule(config)
        saver.finish()
        await fulfillment(of: [retried], timeout: 3)
        XCTAssertEqual(reports, [false, true])
    }

    @MainActor
    func testContinuousEditsHaveABoundedDelay() {
        XCTAssertEqual(ConfigurationSaver.delay(sinceFirstEdit: 0), 0.25)
        XCTAssertEqual(ConfigurationSaver.delay(sinceFirstEdit: 0.9), 0.1, accuracy: 0.0001)
        XCTAssertEqual(ConfigurationSaver.delay(sinceFirstEdit: 1.2), 0)
    }

    func testRetryBackoffIsCappedAndCanBeResetByUser() {
        var schedule = ConnectionRetry()
        XCTAssertEqual((0..<7).map { _ in schedule.next() }, [2, 4, 8, 16, 30, 30, 30])
        schedule.reset()
        XCTAssertEqual(schedule.next(), 2)
    }

    @MainActor
    func testOffRingMovementDoesNotRedrawHighlightOrChangeSelection() {
        let overlay = WheelOverlay(audio: RingAudio(loadFiles: false))
        let center = CGPoint(x: 600, y: 390)
        var wheel = WheelGesture(items: RingAction.defaults, size: 330, origin: center,
                                 frame: CGRect(x: 0, y: 0, width: 1400, height: 1000), preview: false)
        var overlayChanges = 0, glowChanges = 0
        let full = overlay.objectWillChange.sink { overlayChanges += 1 }
        let glow = overlay.highlight.objectWillChange.sink { glowChanges += 1 }
        for offset in 100...460 {
            let point = CGPoint(x: 600, y: 390 + offset)
            wheel.track(point, time: 0)
            overlay.highlight.update(point, center: center, size: 330)
            XCTAssertEqual(wheel.aim.root, 0)
        }
        withExtendedLifetime((full, glow)) {
            XCTAssertEqual(overlayChanges, 0)
            XCTAssertGreaterThan(glowChanges, 0)
            XCTAssertLessThanOrEqual(glowChanges, 162)
            XCTAssertNil(overlay.highlight.position)
        }
        overlay.highlight.update(CGPoint(x: 710, y: 390), center: center, size: 330)
        let visible = overlay.highlight.position
        XCTAssertNotNil(visible)
        overlay.highlight.update(CGPoint(x: 710.25, y: 390), center: center, size: 330)
        XCTAssertEqual(visible, overlay.highlight.position)
        overlay.highlight.clear()
        XCTAssertNil(overlay.highlight.position)
    }

    func testDefaultURLSkipsBundleProbesAndExplicitChoiceStopsAtMatch() throws {
        let system = InstalledBrowser(id: "demo.system", name: "Default", url: URL(fileURLWithPath: "/Applications/A.app"))
        let custom = InstalledBrowser(id: "demo.custom", name: "Selected", url: URL(fileURLWithPath: "/Applications/B.app"))
        let apps = [system, custom]
        let candidates = [system.url, custom.url, URL(fileURLWithPath: "/Applications/C.app")]
        var probes: [URL] = []
        func read(_ url: URL) -> InstalledBrowser? {
            probes.append(url)
            return apps.first { $0.url == url }
        }
        let web = URL(string: "https://example.org")!
        var action = RingAction(kind: .website, target: web.absoluteString)
        let direct = try BrowserCatalog.resolve(action, systemURL: system.url, candidates: candidates, read: read)
        XCTAssertEqual(direct, .web(web, using: nil))
        XCTAssertTrue(probes.isEmpty)
        let launch = try BrowserCatalog.resolve(RingAction(kind: .browser), systemURL: system.url, candidates: candidates, read: read)
        XCTAssertEqual(launch, .launch(system.url))
        XCTAssertEqual(probes, [system.url])
        probes.removeAll()
        action.browserID = custom.id
        let routed = try BrowserCatalog.resolve(action, systemURL: system.url, candidates: candidates, read: read)
        XCTAssertEqual(routed, .web(web, using: custom.url))
        XCTAssertEqual(probes, [system.url, custom.url])
        action.browserID = "demo.missing"
        XCTAssertThrowsError(try BrowserCatalog.resolve(action, systemURL: system.url, candidates: candidates, read: read))
        action.browserID = custom.id
        let helper = URL(fileURLWithPath: "/Applications/Host.app/Contents/B.app")
        XCTAssertThrowsError(try BrowserCatalog.resolve(action, systemURL: nil, candidates: [helper]) { url in
            InstalledBrowser(id: custom.id, name: "Helper", url: url)
        })
    }
}
