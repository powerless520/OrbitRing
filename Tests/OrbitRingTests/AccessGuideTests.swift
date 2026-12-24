import XCTest
@testable import OrbitRing

final class AccessGuideTests: XCTestCase {
    @MainActor
    func testFirstPracticeIsOfferedOnceWithoutSavingAProfile() throws {
        let suite = "OrbitRingGuide." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(config: Configuration(), persists: false)
        model.offerFirstPractice(in: defaults)
        XCTAssertTrue(model.showsAccess)
        XCTAssertEqual(model.guideStep, .practice)
        XCTAssertFalse(model.acceptsWheelShortcuts)
        XCTAssertFalse(ConfigurationStore(defaults: defaults).hasSavedSettings)
        let reopened = AppModel(config: Configuration(), persists: false)
        reopened.offerFirstPractice(in: defaults)
        XCTAssertFalse(reopened.showsAccess)
    }

    @MainActor
    func testExistingSettingsAndGrantedAccessSkipIntroduction() throws {
        for key in ["orbit.configuration.v1", "orbit.configuration.v10", ConfigurationStore.current, ConfigurationStore.backup] {
            let suite = "OrbitRingGuide." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try JSONEncoder().encode(Configuration()), forKey: key)
            let model = AppModel(config: Configuration(), persists: false)
            model.offerFirstPractice(in: defaults)
            XCTAssertFalse(model.showsAccess, key)
        }
        for access in [AccessState.running, .paused, .reconnecting, .needsAccessibility] {
            let suite = "OrbitRingGuide." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(config: Configuration(), persists: false)
            model.access = access
            model.offerFirstPractice(in: defaults)
            XCTAssertFalse(model.showsAccess)
        }
    }

    @MainActor
    func testCancelledPracticeStaysAvailableAndConfirmationUsesActualSelection() throws {
        let initial = Configuration()
        let model = AppModel(config: initial, persists: false)
        model.showsAccess = true
        model.guideStep = .practice
        model.finishPractice(nil)
        XCTAssertEqual(model.guideStep, .practice)
        for action in initial.actions {
            model.finishPractice(action)
            XCTAssertEqual(model.guideStep, .selected(action.displayName))
        }
        XCTAssertTrue(model.showsAccess)
        XCTAssertEqual(model.config, initial)
        XCTAssertFalse(model.canUndoEdit)
        model.showsAccess = false
        XCTAssertTrue(model.acceptsWheelShortcuts)
    }

    @MainActor
    func testOnlyOptionAloneCanStartLocalPracticeOnWelcomeScreen() {
        let model = AppModel(config: Configuration(), persists: false)
        XCTAssertFalse(model.canPracticeLocally(with: .option))
        model.showsAccess = true
        XCTAssertFalse(model.canPracticeLocally(with: .option))
        model.guideStep = .practice
        XCTAssertTrue(model.canPracticeLocally(with: .option))
        XCTAssertFalse(model.canPracticeLocally(with: []))
        XCTAssertFalse(model.canPracticeLocally(with: [.option, .command]))
        XCTAssertFalse(model.canPracticeLocally(with: [.option, .shift]))
        model.access = .running
        XCTAssertFalse(model.canPracticeLocally(with: .option))
        model.access = .needsPermission
        model.showsAccess = false
        XCTAssertFalse(model.canPracticeLocally(with: .option))
    }
}
