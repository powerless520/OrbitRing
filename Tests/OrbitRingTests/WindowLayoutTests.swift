import AppKit
import XCTest
@testable import OrbitRing

final class WindowLayoutTests: XCTestCase {
    private let full = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let visible = CGRect(x: 65, y: 37, width: 1447, height: 945)
    private let start = CGRect(x: 300, y: 100, width: 800, height: 500)
    private var screen: WindowDesktop.Screen { .init(frame: full, visible: visible) }
    private var desktop: WindowDesktop { .init(screens: [screen], primaryTop: full.height) }

    func testHalvesAndQuartersCoverOddWorkspaceWithoutGaps() throws {
        func destination(_ op: WindowPlacement) throws -> CGRect { try desktop.destination(op, window: start) }
        let left = try destination(.left), right = try destination(.right)
        let top = try destination(.top), bottom = try destination(.bottom)
        XCTAssertEqual(left.union(right), visible)
        XCTAssertEqual(left.maxX, right.minX)
        XCTAssertEqual(left.width, 723)
        XCTAssertEqual(right.width, 724)
        XCTAssertEqual(top.union(bottom), visible)
        XCTAssertEqual(top.maxY, bottom.minY)
        XCTAssertEqual(try destination(.topLeft), top.intersection(left))
        XCTAssertEqual(try destination(.topRight), top.intersection(right))
        XCTAssertEqual(try destination(.bottomLeft), bottom.intersection(left))
        XCTAssertEqual(try destination(.bottomRight), bottom.intersection(right))
        XCTAssertEqual(try destination(.maximize), visible)
        XCTAssertEqual(try destination(.center), CGRect(x: 388, y: 259, width: 800, height: 500))
    }

    func testAppKitReflectionOnNegativeAndVerticallyStackedScreens() throws {
        for rect in [full, start, CGRect(x: -1740, y: 123, width: 1440, height: 900),
                     CGRect(x: 0, y: -1280, width: 1560, height: 1280)] {
            let reflected = WindowDesktop.flip(rect, at: 982)
            XCTAssertEqual(WindowDesktop.flip(reflected, at: 982), rect)
        }
        let plan = WindowPlan(desktop: desktop, frame: start, original: nil)
        let preview = try plan.previewFrame(.topLeft)
        XCTAssertEqual(preview.maxY, 982 - 37)
        XCTAssertEqual(preview.minX, 65)
        XCTAssertEqual(try plan.previewFrame(.bottomRight).minY, 0)
    }

    func testLargestIntersectionDeterminesDisplayAndWraps() throws {
        let external = CGRect(x: -1800, y: -40, width: 1800, height: 1200)
        let second = WindowDesktop.Screen(frame: external, visible: external)
        let both = WindowDesktop(screens: [screen, second], primaryTop: full.height)
        let spanning = CGRect(x: -300, y: 110, width: 480, height: 390)
        XCTAssertEqual(try both.destination(.maximize, window: spanning), external)
        let other = try both.destination(.nextDisplay, window: start)
        XCTAssertTrue(external.contains(other))
        XCTAssertEqual(try both.destination(.previousDisplay, window: start), other)
        let back = try both.destination(.previousDisplay, window: other)
        XCTAssertTrue(WindowDesktop.matches(start, back))
        XCTAssertEqual(try both.destination(.nextDisplay, window: external), visible)
    }

    func testThreeDisplaysInPhysicalOrderAndRelativeSizes() throws {
        let a = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        let b = CGRect(x: 0, y: -1000, width: 1600, height: 1000)
        let c = CGRect(x: 0, y: 0, width: 2000, height: 1200)
        let displays = WindowDesktop(screens: [c, b, a].map { .init(frame: $0, visible: $0) }, primaryTop: 1200)
        let window = CGRect(x: 500, y: 300, width: 1000, height: 600)
        XCTAssertEqual(try displays.destination(.nextDisplay, window: window),
                       CGRect(x: -750, y: 200, width: 500, height: 400))
        XCTAssertEqual(try displays.destination(.previousDisplay, window: window),
                       CGRect(x: 400, y: -750, width: 800, height: 500))
    }

    func testNoDisplaysNoHistoryAndInvalidInput() {
        XCTAssertThrowsError(try desktop.destination(.nextDisplay, window: start)) {
            XCTAssertEqual($0 as? LayoutIssue, .oneDisplay)
        }
        XCTAssertThrowsError(try desktop.destination(.restore, window: start)) {
            XCTAssertEqual($0 as? LayoutIssue, .noHistory)
        }
        XCTAssertThrowsError(try desktop.destination(.maximize, window: .null))
        XCTAssertThrowsError(try desktop.destination(.center, window: .zero))
        let none = WindowDesktop(screens: [], primaryTop: 0)
        XCTAssertThrowsError(try none.destination(.left, window: start))
    }

    func testRestoreAfterExternalScreenDisconnectKeepsTitleBarReachable() throws {
        let gone = CGRect(x: -2100, y: 0, width: 1600, height: 1440)
        XCTAssertEqual(try desktop.destination(.restore, window: start, original: gone), visible)
        XCTAssertEqual(try desktop.destination(.restore, window: visible, original: start), start)
        let oversized = CGRect(x: 0, y: 0, width: 2500, height: 2000)
        XCTAssertEqual(try desktop.destination(.center, window: oversized), visible)
    }

    func testHistoryIsWindowSpecificBoundedAndPreservesFirstLayout() throws {
        var history = WindowHistory<Int>()
        let left = try desktop.destination(.left, window: start)
        let right = try desktop.destination(.right, window: left)
        history.remember(1, before: start, after: left)
        history.remember(1, before: left, after: right)
        history.remember(2, before: left, after: visible)
        XCTAssertEqual(history.original(for: 1), start)
        XCTAssertEqual(history.original(for: 2), left)
        let manual = CGRect(x: 300, y: 310, width: 620, height: 540)
        history.remember(1, before: manual, after: visible)
        XCTAssertEqual(history.original(for: 1), manual)
        history.clear(1)
        XCTAssertNil(history.original(for: 1))
        for i in 3...55 { history.remember(i, before: start, after: right) }
        XCTAssertEqual(history.count, 32)
        XCTAssertNil(history.original(for: 2))
    }

    func testPresetHasSpatialOrderAndEverySymbolExists() {
        let items = Preset.windows.items(copying: .original())
        let layout = WheelProfile(name: "窗口", actions: items)
        XCTAssertTrue(layout.isValid)
        XCTAssertTrue(layout.hasWindowPlacement)
        XCTAssertEqual(items.map(\.placement), [.maximize, .topRight, .right, .bottomRight,
                                                 nil, .bottomLeft, .left, .topLeft])
        XCTAssertEqual(items[4].children?.map(\.placement), [.minimize, .previousDisplay, .center, .restore, .nextDisplay, .toggleTopmost])
        XCTAssertEqual(items[4].primaryID, items[4].children?.first?.id)
        XCTAssertEqual(items[0].togglesMaximize, true)
        XCTAssertThrowsError(try desktop.destination(.minimize, window: start))
        XCTAssertThrowsError(try desktop.destination(.toggleTopmost, window: start))
        for placement in WindowPlacement.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: placement.symbol, accessibilityDescription: nil), placement.title)
            let action = RingAction(kind: .window, placement: placement)
            XCTAssertNil(action.validationMessage)
            XCTAssertEqual(action.displayName, placement.title)
            XCTAssertEqual(action.displaySymbol, placement.symbol)
        }
    }

    func testConfigurationAndArchiveCompatibility() throws {
        let suite = "WindowLayout.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var old = Configuration()
        old.actions = Preset.productivity.items(copying: .original())
        old.look.theme = .neon
        let data = try JSONEncoder().encode(old)
        defaults.set(data, forKey: "orbit.configuration.v7")
        var config = Configuration.load(from: defaults)
        XCTAssertEqual(old, config)
        config.actions = WindowPlacement.preset()
        config.save(to: defaults)
        XCTAssertEqual(Configuration.load(from: defaults), config)
        XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v7"), data)
        let profile = config.profiles[0]
        let encoded = try ProfileArchive.encode(profile)
        let archive = try JSONDecoder().decode(ProfileArchive.self, from: encoded)
        XCTAssertEqual(archive.version, 6)
        let copy = try ProfileArchive.decode(encoded, existing: [])
        XCTAssertEqual(copy.actions.map(\.placement), profile.actions.map(\.placement))
        XCTAssertEqual(copy.actions[4].children?.map(\.placement), profile.actions[4].children?.map(\.placement))
        let oldFormat = ProfileArchive(format: "OrbitRing", version: 5, profile: profile)
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(oldFormat), existing: []))
        var bad = profile
        bad.actions[4].children?[0].placement = nil
        XCTAssertThrowsError(try ProfileArchive.encode(bad))
        XCTAssertNotNil(RingAction(kind: .trash, placement: .left).validationMessage)
        XCTAssertNotNil(RingAction(kind: .window, target: "invalid").validationMessage)
    }
}

@MainActor
private final class SimulatedWindow: LayoutWindow {
    var rect = CGRect(x: 140, y: 90, width: 1100, height: 720)
    var focused = true
    var resizable = true
    var minSize = CGSize.zero
    var failFirstMove = false
    var writes = 0
    var firstReadAfterMove: CGRect?
    func frame() throws -> CGRect {
        if writes > 0, let firstReadAfterMove {
            self.firstReadAfterMove = nil
            return firstReadAfterMove
        }
        return rect
    }
    func checkFocus() throws { if !focused { throw LayoutIssue.focusChanged } }
    func permitsResize() -> Bool { resizable }
    func move(to point: CGPoint) throws {
        writes += 1
        if failFirstMove { failFirstMove = false; throw LayoutIssue.failed }
        rect.origin = point
    }
    func resize(to size: CGSize) throws {
        writes += 1
        rect.size = CGSize(width: max(size.width, minSize.width), height: max(size.height, minSize.height))
    }
}

final class WindowWriterTests: XCTestCase {
    private let desktop = CGRect(x: 0, y: 30, width: 1600, height: 900)

    func testEnhancedUIRestoredOnSuccessAndFailure() async throws {
        try await MainActor.run {
            var state = true
            var writes: [Bool] = []
            let policy = WindowAnimationPolicy(read: { state }, writable: { true }, set: {
                state = $0
                writes.append($0)
            })
            let result = policy.perform { state }
            XCTAssertFalse(result)
            XCTAssertTrue(state)
            XCTAssertThrowsError(try policy.perform {
                XCTAssertFalse(state)
                throw LayoutIssue.failed
            })
            XCTAssertTrue(state)
            XCTAssertEqual(writes, [false, true, false, true])
        }
    }

    func testUnsupportedDisabledOrReadOnlyEnhancedUIIsUntouched() async {
        await MainActor.run {
            for (value, writable) in [(nil as Bool?, true), (false, true), (true, false)] {
                let policy = WindowAnimationPolicy(read: { value }, writable: { writable },
                                                   set: { _ in XCTFail("Unexpected AX write") })
                var calls = 0
                policy.perform { calls += 1 }
                XCTAssertEqual(calls, 1)
            }
        }
    }

    func testEnhancedUIRestorationRetriesAfterIgnoredWrite() async {
        await MainActor.run {
            var state = true
            var restores = 0
            let policy = WindowAnimationPolicy(read: { state }, writable: { true }, set: { enabled in
                if enabled {
                    restores += 1
                    if restores == 1 { return }
                }
                state = enabled
            })
            policy.perform { XCTAssertFalse(state) }
            XCTAssertTrue(state)
            XCTAssertEqual(restores, 2)
        }
    }

    func testOnlyHalfLayoutsOptInAndVerticalSwitchUsesOneMove() async throws {
        XCTAssertEqual(WindowPlacement.allCases.filter { $0.isHalf }, [.top, .left, .right, .bottom])
        try await MainActor.run {
            let window = SimulatedWindow()
            window.rect = WindowDesktop.tile(.top, window: window.rect, in: desktop)
            window.resizable = false
            for side in [WindowPlacement.bottom, .top] {
                let target = WindowDesktop.tile(side, window: window.rect, in: desktop)
                let writes = window.writes
                let final = try WindowWriter.apply(target, before: window.rect, to: window,
                                                   workArea: desktop, restoring: false)
                XCTAssertEqual(final, target)
                XCTAssertEqual(window.writes - writes, 1)
            }
        }
    }

    func testHalfScreenSwitchMovesOnceInEitherDirection() async throws {
        try await MainActor.run {
            let workArea = CGRect(x: 0, y: 33, width: 1470, height: 923)
            let window = SimulatedWindow()
            window.rect = WindowDesktop.tile(.right, window: window.rect, in: workArea)
            window.resizable = false
            for side in [WindowPlacement.left, .right] {
                let target = WindowDesktop.tile(side, window: window.rect, in: workArea)
                let writes = window.writes
                let final = try WindowWriter.apply(target, before: window.rect, to: window,
                                                   workArea: workArea, restoring: false)
                XCTAssertEqual(final, target)
                XCTAssertEqual(window.writes - writes, 1)
            }
        }
    }

    func testSwitchIgnoresAnIntermediateFrameReportedByTheApp() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            window.rect = WindowDesktop.tile(.left, window: window.rect, in: desktop)
            let target = WindowDesktop.tile(.right, window: window.rect, in: desktop)
            window.firstReadAfterMove = desktop.insetBy(dx: 250, dy: 90)
            let final = try WindowWriter.apply(target, before: window.rect, to: window,
                                               workArea: desktop, restoring: false)
            XCTAssertEqual(final, target)
            XCTAssertEqual(window.writes, 1)
        }
    }

    func testHalfSwitchPreservesAcceptedSize() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            window.minSize = CGSize(width: 900, height: 500)
            window.rect = CGRect(x: 700, y: 30, width: 900, height: 900)
            let right = WindowDesktop.tile(.right, window: window.rect, in: desktop)
            let left = WindowDesktop.tile(.left, window: window.rect, in: desktop)
            let original = CGRect(x: 150, y: 100, width: 950, height: 650)
            var history = WindowHistory<Int>()
            history.remember(1, before: original, after: window.rect, requestedHalf: right)
            window.resizable = false
            for target in [left, right] {
                let before = window.rect
                let writes = window.writes
                let final = try WindowWriter.apply(target, before: before, to: window,
                                                   workArea: desktop, restoring: false,
                                                   previousHalf: history.requestedHalf(for: 1, frame: before))
                XCTAssertEqual(final, CGRect(x: target == left ? 0 : 700, y: 30, width: 900, height: 900))
                XCTAssertEqual(window.writes - writes, 1)
                history.remember(1, before: before, after: final, requestedHalf: target)
                XCTAssertEqual(history.original(for: 1), original)
            }
            XCTAssertNil(history.requestedHalf(for: 2, frame: window.rect))
            XCTAssertNil(history.requestedHalf(for: 1, frame: window.rect.offsetBy(dx: 50, dy: 0)))
        }
    }

    func testHalfSwitchDoesNotReuseSizeAfterDesktopChangeOrForRestore() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            let oldArea = CGRect(x: 0, y: 30, width: 1800, height: 900)
            let oldRight = WindowDesktop.tile(.right, window: window.rect, in: oldArea)
            let left = WindowDesktop.tile(.left, window: window.rect, in: desktop)
            let right = WindowDesktop.tile(.right, window: window.rect, in: desktop)
            window.rect = oldRight
            XCTAssertEqual(try WindowWriter.apply(left, before: window.rect, to: window, workArea: desktop,
                                                  restoring: false, previousHalf: oldRight), left)
            window.rect.size.width = 900
            XCTAssertEqual(try WindowWriter.apply(right, before: window.rect, to: window, workArea: desktop,
                                                  restoring: true, previousHalf: left), right)
        }
    }

    func testReadOnlyWindowMayCenterWithoutResizing() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            window.resizable = false
            let centered = WindowDesktop.tile(.center, window: window.rect, in: desktop)
            XCTAssertEqual(try WindowWriter.apply(centered, before: window.rect, to: window,
                                                  workArea: desktop, restoring: false), centered)
            let originalCount = window.writes
            XCTAssertThrowsError(try WindowWriter.apply(desktop, before: window.rect, to: window,
                                                        workArea: desktop, restoring: false))
            XCTAssertEqual(window.writes, originalCount)
        }
    }

    func testWindowAndFrameChangesPreventWrites() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            let original = window.rect
            window.focused = false
            XCTAssertThrowsError(try WindowWriter.apply(self.desktop, before: original, to: window,
                                                        workArea: self.desktop, restoring: false))
            window.focused = true
            window.rect.origin.x += 60
            XCTAssertThrowsError(try WindowWriter.apply(self.desktop, before: original, to: window,
                                                        workArea: self.desktop, restoring: false))
            XCTAssertEqual(window.writes, 0)
        }
    }

    func testMinimumSizeIsAnchoredAtRequestedCorner() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            window.minSize = CGSize(width: 860, height: 520)
            let target = WindowDesktop.tile(.bottomRight, window: window.rect, in: desktop)
            let outcome = try WindowWriter.apply(target, before: window.rect, to: window,
                                                 workArea: desktop, restoring: false)
            XCTAssertEqual(outcome.size, window.minSize)
            XCTAssertEqual(outcome.maxX, desktop.maxX)
            XCTAssertEqual(outcome.maxY, desktop.maxY)
        }
    }

    func testFailedMoveRollsBackPartialResize() async throws {
        try await MainActor.run {
            let window = SimulatedWindow()
            window.failFirstMove = true
            let start = window.rect
            let target = WindowDesktop.tile(.topLeft, window: start, in: desktop)
            XCTAssertThrowsError(try WindowWriter.apply(target, before: start, to: window,
                                                        workArea: desktop, restoring: false))
            XCTAssertEqual(window.rect, start)
        }
    }
}

final class StudioLayoutTests: XCTestCase {
    @MainActor
    func testOnlyTheStudioCanBeCapturedAndHiddenTargetsCannotBeWritten() async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 100, y: 100, width: 980, height: 650)
        let editor = StudioWindow(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
        let other = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        for window in [editor, panel, other] { window.isReleasedWhenClosed = false }
        defer { editor.close(); panel.close(); other.close() }
        for candidate: NSWindow? in [nil, panel, other] {
            XCTAssertThrowsError(try StudioTarget(keyWindow: candidate)) {
                XCTAssertEqual($0 as? LayoutIssue, .ownWindow)
            }
        }
        let target = try StudioTarget(keyWindow: editor)
        let before = editor.frame
        let plan = WindowPlan(desktop: .current(), frame: before, original: nil)
        XCTAssertThrowsError(try target.place(frame, placement: .left, plan: plan, area: frame, previousHalf: nil)) {
            XCTAssertEqual($0 as? LayoutIssue, .focusChanged)
        }
        XCTAssertThrowsError(try target.minimize())
        XCTAssertThrowsError(try target.toggleTopmost())
        XCTAssertEqual(editor.frame, before)
        XCTAssertEqual(editor.level, .normal)
        XCTAssertFalse(editor.isMiniaturized)
    }

    func testStudioPreviewAccountsForMinimumAndAppKitCoordinates() throws {
        let area = CGRect(x: -800, y: 35, width: 800, height: 525)
        let desktop = WindowDesktop(screens: [.init(frame: area, visible: area)], primaryTop: 900)
        let original = CGRect(x: -650, y: 45, width: 550, height: 420)
        let plan = WindowPlan(desktop: desktop, frame: original, original: original,
                              studio: (CGSize(width: 420, height: 300), false))
        XCTAssertEqual(try plan.previewFrame(.bottomRight), CGRect(x: -420, y: 340, width: 420, height: 300))
        XCTAssertEqual(try plan.previewFrame(.topLeft), CGRect(x: -800, y: 565, width: 420, height: 300))
        XCTAssertEqual(try plan.previewFrame(.restore), WindowDesktop.flip(original, at: 900))
        XCTAssertEqual(try plan.previewFrame(.maximize), WindowDesktop.flip(area, at: 900))
    }

    @MainActor
    func testStudioColumnsFitWideTallAndQuarterScreens() async {
        for (w, h) in [(980, 650), (720, 900), (1440, 860), (420, 300), (1200, 400)] {
            let size = CGSize(width: w, height: h)
            let layout = StudioView.fit(size)
            XCTAssertGreaterThanOrEqual(layout.canvas.width, StudioView.width)
            XCTAssertGreaterThanOrEqual(layout.canvas.height, StudioView.height)
            XCTAssertEqual(layout.canvas.width * layout.scale, size.width, accuracy: 0.01)
            XCTAssertEqual(layout.canvas.height * layout.scale, size.height, accuracy: 0.01)
        }
    }
}
