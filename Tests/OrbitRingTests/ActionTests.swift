import AppKit
import XCTest
@testable import OrbitRing

final class ActionTests: XCTestCase {
    func testDefaultsAreStableAndRoundTrip() throws {
        let actions = RingAction.defaults
        XCTAssertEqual(actions.map(\.kind), [.screenshot, .folder, .terminal, .application, .folder, .captureClipboard])
        XCTAssertEqual(Set(actions.map(\.id)).count, actions.count)
        XCTAssertEqual(actions, RingAction.defaults)
        XCTAssertTrue(actions.allSatisfy { $0.validationMessage == nil })
        let encoded = try JSONEncoder().encode(actions)
        XCTAssertEqual(try JSONDecoder().decode([RingAction].self, from: encoded), actions)
    }

    func testBuiltInSymbolsExist() {
        let symbols = ActionKind.allCases.map(\.symbol) + RingAction.defaults.map(\.symbol).filter { !$0.isEmpty }
        for symbol in symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    func testLabelsAndTargets() {
        XCTAssertEqual(RingAction(kind: .folder, target: "~/Demo").displayName, "Demo")
        XCTAssertEqual(RingAction(kind: .application, target: "/Applications/Demo App.app").displayName, "Demo App")
        XCTAssertEqual(RingAction(kind: .website, name: " Wiki ", target: "https://example.org").displayName, "Wiki")
        XCTAssertNil(RingAction(kind: .terminal).validationMessage)
        XCTAssertNil(RingAction(kind: .terminal, target: "~/项目/Hello World").validationMessage)
        XCTAssertNil(RingAction(kind: .shortcut, target: "专注模式").validationMessage)
        XCTAssertNotNil(RingAction(kind: .shortcut, target: "--help").validationMessage)
        XCTAssertNotNil(RingAction(kind: .shortcut, target: "   ").validationMessage)
        XCTAssertNotNil(RingAction(kind: .terminal, target: "echo foo").validationMessage)
        XCTAssertNotNil(RingAction(kind: .application, target: "/usr/bin/true").validationMessage)
        XCTAssertNotNil(RingAction(kind: .folder, target: "relative").validationMessage)
    }

    func testOnlyWebURLsAllowed() {
        for value in ["http://localhost:3000/test", "https://www.example.com/目录?x=1&y=2"] {
            XCTAssertNil(RingAction(kind: .website, target: value).validationMessage, value)
        }
        for value in ["", "https://", "file:///tmp", "javascript:alert(1)", "example.com", "https://%2f",
                      "https://name:secret@example.com", "https://example.com:65536"] {
            XCTAssertNotNil(RingAction(kind: .website, target: value).validationMessage, value)
        }
    }
}
