import AppKit
import XCTest
@testable import OrbitRing

final class TextToolsTests: XCTestCase {
    let utc = TimeZone(secondsFromGMT: 0)!

    func testSelectionRequiresOptInAndAnEligibleApplication() {
        func enabled(_ optedIn: Bool = true, _ preview: Bool = false, _ secure: Bool = false,
                     _ own: Bool = false, _ permission: Bool = true, _ excluded: Bool = false) -> Bool {
            SelectionReader.eligible(enabled: optedIn, preview: preview, secure: secure, ownApp: own,
                                     trusted: permission, excluded: excluded)
        }
        XCTAssertTrue(enabled())
        XCTAssertFalse(enabled(false))
        XCTAssertFalse(enabled(true, true))
        XCTAssertFalse(enabled(true, false, true))
        XCTAssertFalse(enabled(true, false, false, true))
        XCTAssertFalse(enabled(true, false, false, false, false))
        XCTAssertFalse(enabled(true, false, false, false, true, true))
    }

    func testSelectionLimitsAndProtectedFields() {
        XCTAssertNil(SelectionReader.accepted("hidden", protected: true, rangeLength: 6))
        XCTAssertNil(SelectionReader.accepted("value", protected: false, rangeLength: 0))
        XCTAssertNil(SelectionReader.accepted("value", protected: false, rangeLength: 65_537))
        XCTAssertNil(SelectionReader.accepted(nil, protected: false, rangeLength: nil))
        XCTAssertNil(SelectionReader.accepted(" \t \n", protected: false, rangeLength: nil))
        XCTAssertNil(SelectionReader.accepted(String(repeating: "界", count: 24_000),
                                               protected: false, rangeLength: 24_000))
        XCTAssertEqual(SelectionReader.accepted(" 你好 ", protected: false, rangeLength: 4), " 你好 ")
    }

    func testSixTemporaryActionsAreNotOrdinaryManualActions() {
        XCTAssertEqual(SelectionMenu.entries.count, 6)
        XCTAssertEqual(Set(SelectionMenu.entries.map(\.id)).count, 6)
        XCTAssertEqual(SelectionMenu.entries.compactMap(SelectionMenu.operation), TextOperation.allCases)
        XCTAssertNil(SelectionMenu.operation(for: RingAction(kind: .textTools)))
        for action in SelectionMenu.entries {
            XCTAssertEqual(action.target, "")
            XCTAssertNil(action.validationMessage)
            XCTAssertEqual(action.displaySymbol, action.symbol)
        }
    }

    func testCasePreservesWhitespaceAndUnicode() throws {
        XCTAssertEqual(try TextProcessor.convert(" Türkçe 中文 😀\naBc ", operation: .uppercase), " TÜRKÇE 中文 😀\nABC ")
        XCTAssertEqual(try TextProcessor.convert("  HELLO Straße  ", operation: .lowercase), "  hello straße  ")
        XCTAssertThrowsError(try TextProcessor.convert(" ", operation: .uppercase))
        XCTAssertThrowsError(try TextProcessor.convert(String(repeating: "x", count: 65537), operation: .lowercase))
        XCTAssertThrowsError(try TextProcessor.convert("private", operation: .search))
        XCTAssertThrowsError(try TextProcessor.convert("private", operation: .translate))
    }

    func testJSONPreservesPreciseNumbersOrderingEscapesAndEmptyContainers() throws {
        let raw = #"{"id":12345678901234567890123456789,"a":"a , : [ ] \"x\" \u002B","id":-2.1400e+02,"nested":[true,null,{},[]]}"#
        let result = try TextProcessor.convert(raw, operation: .json)
        XCTAssertTrue(result.contains("\n  \"id\": 12345678901234567890123456789"))
        XCTAssertTrue(result.contains("    {},\n    []"))
        XCTAssertEqual(try TextProcessor.convert(result, operation: .json, compact: true), raw)
        XCTAssertEqual(try TextProcessor.convert(#"  " hi " "#, operation: .json), #"" hi ""#)
        XCTAssertEqual(try TextProcessor.convert(" { } ", operation: .json), "{}")
    }

    func testMalformedOrDeepJSONIsRejected() {
        for text in ["{bad}", "[1,]", #"{"x":1,}"#, "[true", "{", "01", "null false"] {
            XCTAssertThrowsError(try TextProcessor.convert(text, operation: .json), text)
        }
        let tooDeep = String(repeating: "[", count: 65) + String(repeating: "]", count: 65)
        XCTAssertThrowsError(try TextProcessor.convert(tooDeep, operation: .json))
    }

    func testUnixTimesAndLocalDatesWithExplicitOffset() throws {
        let shanghai = TimeZone(secondsFromGMT: 8 * 3600)!
        func time(_ text: String, _ unit: EpochUnit = .auto) throws -> Int64 {
            try TextProcessor.milliseconds(text, unit: unit, zone: shanghai)
        }
        XCTAssertEqual(try time("1735689600"), 1_735_689_600_000)
        XCTAssertEqual(try time("1735689600123"), 1_735_689_600_123)
        XCTAssertEqual(try time("1735689600.123"), 1_735_689_600_123)
        XCTAssertEqual(try time("2025-01-01T08:00:00.123+08:00"), 1_735_689_600_123)
        XCTAssertEqual(try time("2025-01-01T00:00:00Z"), 1_735_689_600_000)
        XCTAssertEqual(try time("2025-01-01 08:00:00"), 1_735_689_600_000)
        XCTAssertEqual(try time("1970-01-01 08:00:00.001"), 1)
        XCTAssertEqual(try time("1234", .milliseconds), 1234)
        XCTAssertEqual(try time("-0.125"), -125)
        let result = try TextProcessor.convert("-1", operation: .timestamp, unit: .milliseconds, zone: utc)
        XCTAssertTrue(result.contains("1969-12-31 23:59:59.999"))
        XCTAssertTrue(result.contains("-0.001"))
    }

    func testTimestampValidationDoesNotOverflowOrNormalizeInvalidCalendarDates() {
        for value in ["9223372036854775807", "-9223372036854775808", "2025-02-29 12:00:00",
                      "2025-02-29T12:00:00Z", "2024-13-32T33:00:01Z", "01/03/04", "10.1234", "12.3ab"] {
            XCTAssertThrowsError(try TextProcessor.milliseconds(value, unit: .auto, zone: utc), value)
        }
        XCTAssertThrowsError(try TextProcessor.milliseconds("9223372036854775807", unit: .seconds, zone: utc))
        XCTAssertThrowsError(try TextProcessor.milliseconds("1.5", unit: .milliseconds, zone: utc))
    }

    func testSearchAndTranslationURLsEncodeInputAsASingleValue() throws {
        let source = "C++ & 你好?target=foo#x%20\n🚀"
        for search in SearchProvider.allCases {
            let url = try search.link(for: source)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(url.scheme, "https")
            XCTAssertNil(url.fragment)
            XCTAssertEqual(items?.count, 1)
            XCTAssertEqual(items?.first?.value, source)
            XCTAssertTrue(url.absoluteString.contains("C%2B%2B"))
        }
        for language in TranslationLanguage.allCases {
            let url = try language.link(for: source)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(url.host, "translate.google.com")
            XCTAssertEqual(items?.first(where: { $0.name == "tl" })?.value, language.rawValue)
            XCTAssertEqual(items?.first(where: { $0.name == "text" })?.value, source)
        }
        XCTAssertThrowsError(try SearchProvider.bing.link(for: String(repeating: "文", count: 2000)))
    }

    func testPortableActionsContainNeitherOriginalTextNorConsent() throws {
        var profile = WheelProfile.original()
        profile.actions[0] = RingAction(kind: .textTools)
        let data = try ProfileArchive.encode(profile)
        let saved = try JSONDecoder().decode(ProfileArchive.self, from: data)
        XCTAssertEqual(saved.version, 5)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("automaticSelection"))
        XCTAssertEqual(try ProfileArchive.decode(data, existing: []).actions[0].kind, .textTools)
        let legacy = ProfileArchive(format: "OrbitRing", version: 4, profile: profile)
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(legacy), existing: []))
        profile.actions[0].target = "private selection"
        XCTAssertThrowsError(try ProfileArchive.encode(profile))
    }

    func testUpgradePreservesToolsAndDoesNotEnableSelection() async throws {
        try await MainActor.run {
            let suite = "Selection.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            var old = Configuration()
            old.actions = Preset.productivity.items(copying: .original())
            let previous = try JSONEncoder().encode(old)
            defaults.set(previous, forKey: "orbit.configuration.v6")
            let updated = Configuration.load(from: defaults)
            XCTAssertEqual(updated, old)
            updated.save(to: defaults)
            let store = Toolbox(defaults: defaults)
            XCTAssertFalse(store.automaticSelection)
            store.setAutomaticSelection(true)
            XCTAssertTrue(Toolbox(defaults: defaults).automaticSelection)
            XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v6"), previous)
        }
    }
}
