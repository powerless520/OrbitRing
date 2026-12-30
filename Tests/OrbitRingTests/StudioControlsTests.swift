import AppKit
import SwiftUI
import XCTest
@testable import OrbitRing

final class StudioControlsTests: XCTestCase {
    @MainActor
    func testTabsAndSymbolsKeepIndependentHitTargetsAndRefreshActions() throws {
        _ = NSApplication.shared
        for layout in [StudioChoices.Layout.tabs, .symbols] {
            let view = StudioChoices.Buttons(layout)
            let labels = layout == .tabs ? StudioChoices.tabs.map(\.label) : StudioChoices.symbols
            let buttons = view.subviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, labels.count)
            var picks = [Int]()
            view.update(selected: 1, enabled: true) { _ in XCTFail("Old handler was retained") }
            view.update(selected: 1, enabled: true) { picks.append($0) }
            let widths: [CGFloat] = layout == .tabs ? [StudioChoices.minimumTabWidth, 570, 620] : [262, 300]
            for width in widths {
                view.frame = NSRect(x: 0, y: 0, width: width, height: layout == .tabs ? 30 : 105)
                view.needsLayout = true
                view.layoutSubtreeIfNeeded()
                for (i, button) in buttons.enumerated() {
                    XCTAssertFalse(button.frame.isEmpty)
                    XCTAssertTrue(view.bounds.insetBy(dx: -0.01, dy: -0.01).contains(button.frame))
                    XCTAssertFalse(buttons.prefix(i).contains { $0.frame.intersects(button.frame) })
                    XCTAssertNotNil(button.image)
                    XCTAssertEqual(button.accessibilityLabel(), labels[i])
                    XCTAssertEqual(button.isAccessibilitySelected(), i == 1)
                    if layout == .tabs {
                        XCTAssertTrue(button.imageHugsTitle)
                        XCTAssertGreaterThanOrEqual(button.frame.width, StudioChoices.tabWidths[i])
                        if i > 0 {
                            XCTAssertGreaterThanOrEqual(button.frame.minX - buttons[i-1].frame.maxX, StudioChoices.tabGap)
                        }
                    }
                }
            }
            for button in buttons {
                XCTAssertTrue(button.sendAction(try XCTUnwrap(button.action), to: button.target))
            }
            XCTAssertEqual(picks, Array(labels.indices))
            view.update(selected: nil, enabled: false) { _ in XCTFail("Disabled choice fired") }
            XCTAssertTrue(buttons.allSatisfy { !$0.isEnabled && !$0.isAccessibilitySelected() })
        }
    }

    @MainActor
    func testToolsDoNotMoveTheToolbarOrCrowdTheStatusButton() throws {
        _ = NSApplication.shared
        let model = AppModel(config: Configuration(), persists: false)
        // Layout works without ordering the window on screen. Keep its
        // coordinates inside the range supported by the window server.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 650),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        func findTabs(_ view: NSView) -> NSView? {
            if view is StudioChoices.Buttons, view.subviews.count == StudioChoices.tabs.count { return view }
            for child in view.subviews {
                if let match = findTabs(child) { return match }
            }
            return nil
        }
        for (width, height, status) in [(980, 650, AccessState.running), (980, 650, .needsPermission),
                                         (420, 300, .needsPermission), (1100, 300, .running)] {
            model.access = status
            model.page = .tools
            let size = CGSize(width: width, height: height)
            let scale = StudioView.fit(size).scale
            let host = NSHostingView(rootView: StudioView(model: model))
            host.sizingOptions = []
            window.setContentSize(size)
            window.contentView = host
            window.display()
            XCTAssertFalse(window.isVisible)
            host.layoutSubtreeIfNeeded()
            let tabs = try XCTUnwrap(findTabs(host))
            let frame = host.convert(tabs.bounds, from: tabs)
            let top = host.isFlipped ? frame.midY : size.height - frame.midY
            XCTAssertEqual(top, max(66 * scale, 38) / 2, accuracy: 1)
            XCTAssertGreaterThanOrEqual(tabs.bounds.width, StudioChoices.minimumTabWidth)
            XCTAssertGreaterThan(frame.minX, 74)
            XCTAssertLessThan(frame.maxX, size.width - (status == .running ? 90 : 155) * scale)
            if width == 980 && status == .running { XCTAssertGreaterThanOrEqual(tabs.bounds.width, 600) }
            window.contentView = nil
        }
    }
}
