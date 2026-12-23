import AppKit
import XCTest
@testable import OrbitRing

final class KeyChordTests: XCTestCase {
    func testRecordingStripsIncidentalFlagsAndLabelsKeys() {
        let code = KeyChord(code: 35, flags: [.command, .shift, .capsLock, .numericPad])
        XCTAssertTrue(code.isValid)
        XCTAssertEqual(code.title, "⇧⌘P")
        XCTAssertEqual(code.eventFlags, [.maskCommand, .maskShift])
        XCTAssertEqual(KeyChord(code: 123, flags: [.option, .control]).title, "⌃⌥←")
        XCTAssertEqual(KeyChord(code: 99, flags: [.function]).title, "F3")
        XCTAssertEqual(KeyChord(code: 64, flags: []).title, "F17")
        XCTAssertEqual(KeyChord(code: 79, flags: []).eventFlags, [.maskSecondaryFn])
        XCTAssertEqual(KeyChord(code: 49, flags: [.control]).title, "⌃空格")
    }

    func testNoPlainTextModifierOnlyEscapeOrUnrecognizedKeys() throws {
        for code: UInt16 in [0, 8, 35, 36, 49, 51, 52, 53, 55, 56, 57, 58, 59, 127, 32000] {
            let chord = KeyChord(code: code, flags: [])
            XCTAssertFalse(chord.isValid)
            XCTAssertNotNil(RingAction(kind: .keyPress, chord: chord).validationMessage)
        }
        XCTAssertFalse(KeyChord(code: 53, flags: [.command]).isValid)
        let untrusted = try JSONDecoder().decode(KeyChord.self, from: Data(#"{"code":8,"modifiers":1}"#.utf8))
        XCTAssertFalse(untrusted.isValid)
        XCTAssertNotNil(RingAction(kind: .keyPress).validationMessage)
        XCTAssertNotNil(RingAction(kind: .folder, target: "~", chord: KeyChord.examples[0].chord).validationMessage)
    }

    func testPresetHasSixDistinctBindingsAndSymbols() {
        let layout = Preset.editing.items(copying: .original())
        XCTAssertEqual(layout.map(\.displayName), ["复制", "粘贴", "查找", "全选", "撤销", "重做"])
        XCTAssertEqual(layout.compactMap { $0.chord?.title }, ["⌘C", "⌘V", "⌘F", "⌘A", "⌘Z", "⇧⌘Z"])
        XCTAssertTrue(layout.allSatisfy { $0.kind == .keyPress && $0.validationMessage == nil })
        XCTAssertTrue(layout.allSatisfy { $0.displaySymbol == $0.symbol })
        XCTAssertEqual(Set(layout.map(\.id)).count, 6)
        XCTAssertEqual(RingAction(kind: .keyPress, chord: layout.first?.chord).displayName, "⌘C")
    }

    func testNestedShortcutsRoundTripAndInvalidChordsAreRejected() throws {
        var layout = WheelProfile.original()
        layout.actions[2] = RingAction(kind: .group)
        layout.actions[2].children = KeyChord.editorActions()
        XCTAssertTrue(layout.hasKeyPress)
        let bytes = try ProfileArchive.encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(ProfileArchive.self, from: bytes).version, 3)
        let imported = try ProfileArchive.decode(bytes, existing: [layout])
        XCTAssertEqual(imported.actions[2].children?.map(\.chord), layout.actions[2].children?.map(\.chord))
        let disguised = ProfileArchive(format: "OrbitRing", version: 2, profile: layout)
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(disguised), existing: []))
        layout.actions[2].children?[2].chord = nil
        XCTAssertThrowsError(try ProfileArchive.encode(layout))
        let forged = ProfileArchive(format: "OrbitRing", version: 3, profile: layout)
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(forged), existing: []))
    }

    func testVersionThreeConfigurationIsPreserved() throws {
        let suite = "KeyChordMigration.\(UUID())"
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        var original = Configuration()
        original.actions[3].browserID = "org.example.Test"
        original.rules = [AppRule(id: "org.demo", name: "Demo", profileID: nil)]
        let bytes = try JSONEncoder().encode(original)
        storage.set(bytes, forKey: "orbit.configuration.v3")
        var updated = Configuration.load(from: storage)
        XCTAssertEqual(updated, original)
        updated.profiles.append(WheelProfile(name: "文本编辑", actions: KeyChord.editorActions()))
        updated.save(to: storage)
        XCTAssertEqual(storage.data(forKey: "orbit.configuration.v3"), bytes)
        XCTAssertEqual(Configuration.load(from: storage), updated)
    }

    func testWaitForBothTriggerKeysToRelease() {
        let gate = DeliveryGate(pid: 72, deadline: 10.5, allowed: TriggerKey.optionCommand.flags)
        for flags: CGEventFlags in [[.maskAlternate, .maskCommand], .maskCommand, .maskAlternate] {
            XCTAssertEqual(gate.decision(now: 10, front: 72, flags: flags, buttons: 0, sameWindow: true), .wait)
        }
        XCTAssertEqual(gate.decision(now: 10.1, front: 72, flags: [], buttons: 0, sameWindow: true), .send)
        XCTAssertEqual(gate.decision(now: 10.2, front: 72, flags: .maskAlphaShift, buttons: 0, sameWindow: true), .send)
    }

    func testWindowChangeTimeoutOrInterruptionCancels() {
        let gate = DeliveryGate(pid: 72, deadline: 10.5, allowed: TriggerKey.option.flags)
        XCTAssertEqual(gate.decision(now: 10, front: 72, flags: [], buttons: 0, sameWindow: false), .cancel)
        XCTAssertEqual(gate.decision(now: 10, front: 73, flags: [], buttons: 0, sameWindow: true), .cancel)
        XCTAssertEqual(gate.decision(now: 10, front: nil, flags: [], buttons: 0, sameWindow: true), .cancel)
        XCTAssertEqual(gate.decision(now: 10.5, front: 72, flags: [], buttons: 0, sameWindow: true), .cancel)
        XCTAssertEqual(gate.decision(now: 10, front: 72, flags: .maskCommand, buttons: 0, sameWindow: true), .cancel)
        XCTAssertEqual(gate.decision(now: 10, front: 72, flags: [], buttons: 1, sameWindow: true), .cancel)
    }

    func testEventsArePairedWithoutPostingToAnyApplication() async throws {
        try await MainActor.run {
            try XCTSkipIf(CGEventSource(stateID: .privateState) == nil, "No desktop event source is available")
            let chord = KeyChord(code: 35, flags: [.command, .shift])
            let events = try XCTUnwrap(KeySender.events(for: chord))
            XCTAssertEqual(events.down.type, .keyDown)
            XCTAssertEqual(events.up.type, .keyUp)
            for event in [events.down, events.up] {
                XCTAssertEqual(event.flags, [.maskCommand, .maskShift])
                XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), 35)
            }
            XCTAssertNil(KeySender.events(for: KeyChord(code: 12, flags: [])))
        }
    }
}
