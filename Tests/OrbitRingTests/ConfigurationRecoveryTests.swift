import XCTest
@testable import OrbitRing

final class ConfigurationRecoveryTests: XCTestCase {
    private let suite = "OrbitRingRecovery-" + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var store = ConfigurationStore(defaults: defaults)
    private let current = ConfigurationStore.current
    private let backup = ConfigurationStore.backup
    private let old = "orbit.configuration.v10"

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private var saved: Configuration {
        var value = Configuration()
        var profile = WheelProfile(name: "开发 👩‍💻", actions: RingAction.defaults)
        profile.actions[0] = RingAction(kind: .group)
        profile.actions[1] = RingAction(kind: .screenshot)
        value.profiles.append(profile)
        value.defaultID = profile.id
        value.rules = [AppRule(id: "example.test", name: "演示", profileID: profile.id)]
        value.tint = .orange
        return value
    }

    func testFreshInstallAndBackupRotation() throws {
        XCTAssertEqual(try store.open { _ in XCTFail(); return false }, .fresh)
        XCTAssertNil(defaults.object(forKey: current))
        let initial = saved
        XCTAssertTrue(initial.save(to: defaults))
        let bytes = defaults.data(forKey: current)
        var updated = initial
        updated.sound.toggle()
        XCTAssertTrue(updated.save(to: defaults))
        XCTAssertEqual(defaults.data(forKey: backup), bytes)
        XCTAssertEqual(Configuration.load(from: defaults), updated)
        updated.actions.removeAll()
        XCTAssertFalse(updated.save(to: defaults))
        XCTAssertEqual(defaults.data(forKey: backup), bytes)
    }

    func testRepeatedSaveKeepsDistinctBackupAndOriginalBytes() throws {
        let initial = saved
        XCTAssertTrue(store.save(initial))
        let prior = try XCTUnwrap(defaults.data(forKey: current))
        var edited = initial
        edited.sound.toggle()
        XCTAssertTrue(store.save(edited))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let reordered = try encoder.encode(edited)
        defaults.set(reordered, forKey: current)
        XCTAssertTrue(store.save(Configuration.load(from: defaults)))
        XCTAssertEqual(defaults.data(forKey: current), reordered)
        XCTAssertEqual(defaults.data(forKey: backup), prior)
        edited.trigger = .side2
        XCTAssertTrue(store.save(edited))
        XCTAssertEqual(defaults.data(forKey: backup), reordered)
        XCTAssertEqual(Configuration.load(from: defaults), edited)
    }

    func testNormalizedSettingsAreWrittenBackEvenWhenTheyMatchTheLoadedValue() throws {
        var outOfRange = saved
        outOfRange.delay = 2
        let original = try JSONEncoder().encode(outOfRange)
        defaults.set(original, forKey: current)
        let corrected = Configuration.load(from: defaults)
        XCTAssertEqual(corrected.delay, 0.6)
        XCTAssertTrue(store.save(corrected))
        let written = try XCTUnwrap(defaults.data(forKey: current))
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: written), corrected)
        XCTAssertEqual(defaults.data(forKey: backup), original)
    }

    func testRefusalAcrossLaunchesDoesNotReplaceUnreadablePrimaryOrBackup() throws {
        let good = try JSONEncoder().encode(saved)
        defaults.set(good, forKey: backup)
        let damaged = Data(good.dropLast(7))
        defaults.set(damaged, forKey: current)
        for _ in 0..<2 {
            let nextLaunch = ConfigurationStore(defaults: defaults)
            XCTAssertNil(try nextLaunch.open { XCTAssertEqual($0, .backup); return false })
            var accidentalEdit = Configuration.load(from: defaults)
            accidentalEdit.sound.toggle()
            XCTAssertFalse(accidentalEdit.save(to: defaults))
            XCTAssertEqual(defaults.data(forKey: current), damaged)
            XCTAssertEqual(defaults.data(forKey: backup), good)
        }
        let restored = try XCTUnwrap(store.open { $0 == .backup })
        XCTAssertEqual(restored, try JSONDecoder().decode(Configuration.self, from: good))
        XCTAssertTrue(defaults.dictionaryRepresentation().contains {
            $0.key.hasPrefix(current + ".damaged.") && $0.value as? Data == damaged
        })
        var changed = restored
        changed.sound.toggle()
        XCTAssertTrue(changed.save(to: defaults))
        XCTAssertEqual(Configuration.load(from: defaults), changed)
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: XCTUnwrap(defaults.data(forKey: backup))), restored)
    }

    func testMissingCurrentUsesBackupOnlyAfterConsent() throws {
        let snapshot = saved
        let bytes = try JSONEncoder().encode(snapshot)
        defaults.set(bytes, forKey: backup)
        defaults.set(try JSONEncoder().encode(Configuration()), forKey: old)
        XCTAssertNil(try store.open { _ in false })
        XCTAssertFalse(Configuration().save(to: defaults))
        XCTAssertEqual(defaults.data(forKey: backup), bytes)
        XCTAssertNil(defaults.object(forKey: current))
        XCTAssertEqual(try store.open { $0 == .backup }, snapshot)
        XCTAssertEqual(store.read().recovery, nil)
        XCTAssertEqual(defaults.data(forKey: backup), bytes)
    }

    func testBrokenLayoutAndBackupAreArchivedOnlyAfterConfirmation() throws {
        var broken = saved
        broken.actions[1].id = broken.actions[0].id
        let bytes = try JSONEncoder().encode(broken)
        defaults.set(bytes, forKey: current)
        defaults.set("wrong type", forKey: backup)
        XCTAssertNil(try store.open { XCTAssertEqual($0, .reset); return false })
        XCTAssertEqual(defaults.data(forKey: current), bytes)
        XCTAssertEqual(defaults.string(forKey: backup), "wrong type")
        XCTAssertFalse(Configuration().save(to: defaults))
        XCTAssertEqual(try store.open { $0 == .reset }, .fresh)
        let all = defaults.dictionaryRepresentation()
        XCTAssertTrue(all.contains { $0.key.hasPrefix(current + ".damaged.") && $0.value as? Data == bytes })
        XCTAssertTrue(all.contains { $0.key.hasPrefix(backup + ".damaged.") && $0.value as? String == "wrong type" })
        XCTAssertNil(store.read().recovery)
    }

    func testDamagedV10OffersOlderLayoutWithoutWritingEitherLegacyKey() throws {
        let previous = saved
        let bytes = try JSONEncoder().encode(previous)
        let invalid = Data([0, 1, 2])
        defaults.set(bytes, forKey: "orbit.configuration.v9")
        defaults.set(invalid, forKey: old)
        XCTAssertNil(try store.open { _ in false })
        XCTAssertFalse(Configuration().save(to: defaults))
        XCTAssertEqual(try store.open { $0 == .olderVersion }, previous)
        XCTAssertEqual(defaults.data(forKey: old), invalid)
        XCTAssertEqual(defaults.data(forKey: "orbit.configuration.v9"), bytes)
    }

    func testUnknownTriggerRetainsEverythingElseWithListeningPaused() throws {
        var expected = saved
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(expected)) as? [String: Any])
        fields["trigger"] = "futureKey"
        let bytes = try JSONSerialization.data(withJSONObject: fields)
        defaults.set(bytes, forKey: current)
        XCTAssertNil(try store.open { _ in false })
        XCTAssertEqual(defaults.data(forKey: current), bytes)
        expected.trigger = .option
        expected.enabled = false
        XCTAssertEqual(try store.open { $0 == .unknownTrigger }, expected)
        XCTAssertEqual(Configuration.load(from: defaults), expected)
    }

    func testAllNewTriggersLeavePreviousInstallReadableAfterRollback() throws {
        let original = saved
        let oldBytes = try JSONEncoder().encode(original)
        defaults.set(oldBytes, forKey: old)
        for key in TriggerKey.allCases {
            var changed = original
            changed.trigger = key
            changed.gestures.continuous = true
            XCTAssertTrue(changed.save(to: defaults))
            XCTAssertEqual(defaults.data(forKey: old), oldBytes)
            defaults.set(try JSONEncoder().encode(Configuration()), forKey: old)
            XCTAssertEqual(Configuration.load(from: defaults), changed)
            defaults.set(oldBytes, forKey: old)
        }
    }

    func testIncompatibleV10TriggerMigratesBeforeFirstEdit() throws {
        var existing = saved
        existing.profiles[0].actions = RingAction.defaults // v10 predates search
        existing.trigger = .optionControlShift
        let original = try JSONEncoder().encode(existing)
        defaults.set(original, forKey: old)
        XCTAssertEqual(try store.open { _ in XCTFail(); return false }, existing)
        XCTAssertEqual(defaults.data(forKey: current), original)
        XCTAssertEqual(defaults.data(forKey: backup), original)
        var compatible = existing
        compatible.trigger = .option
        compatible.enabled = false
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: XCTUnwrap(defaults.data(forKey: old))), compatible)
        defaults.set(try JSONEncoder().encode(Configuration()), forKey: old)
        XCTAssertEqual(try store.open { _ in XCTFail(); return false }, existing)
    }

    func testFirstSaveWithMouseCreatesCompatiblePausedSnapshot() throws {
        var value = saved
        value.trigger = .side2
        XCTAssertTrue(value.save(to: defaults))
        XCTAssertEqual(Configuration.load(from: defaults), value)
        value.trigger = .option
        value.enabled = false
        let search = value.profiles[0].actions[3]
        XCTAssertEqual(search.kind, .search)
        value.profiles[0].actions[3] = RingAction(id: search.id, kind: .unassigned, name: "超级搜索", symbol: "magnifyingglass")
        // The v10 decoder also predates the two window state commands.
        var menu = value.profiles[0].actions[5]
        var children = try XCTUnwrap(menu.children)
        for placement in [WindowPlacement.minimize, .toggleTopmost] {
            let index = try XCTUnwrap(children.firstIndex { $0.placement == placement })
            children[index] = RingAction(id: children[index].id, kind: .unassigned,
                                         name: placement.title, symbol: placement.symbol)
        }
        menu.children = children
        value.profiles[0].actions[5] = menu
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: XCTUnwrap(defaults.data(forKey: old))), value)
    }
}
