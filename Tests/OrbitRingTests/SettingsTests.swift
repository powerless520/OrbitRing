import XCTest
@testable import OrbitRing

final class SettingsTests: XCTestCase {
    func testSearchUsesAllWordsAndAliases() {
        XCTAssertEqual(SettingsCategory.matches("  \n"), SettingsCategory.allCases)
        XCTAssertEqual(SettingsCategory.matches(" GhostTY  目录 "), [.files])
        XCTAssertEqual(SettingsCategory.matches("跟随访达当前目录"), [.files])
        XCTAssertEqual(SettingsCategory.matches("左半屏"), [.windows])
        XCTAssertEqual(SettingsCategory.matches("OCR"), [.screenshots])
        XCTAssertEqual(SettingsCategory.matches("截图 预览 时长"), [.screenshots])
        XCTAssertEqual(SettingsCategory.matches("划词 JSON"), [.textTools])
        XCTAssertEqual(SettingsCategory.matches("分屏"), [.windows])
        XCTAssertEqual(SettingsCategory.matches("Option  快速"), [.gestures])
        XCTAssertEqual(SettingsCategory.matches("历史"), [.screenshots, .clipboard])
        XCTAssertTrue(SettingsCategory.matches("OCR 终端").isEmpty)
        for category in SettingsCategory.allCases {
            XCTAssertTrue(SettingsCategory.matches(category.rawValue).contains(category))
        }
    }

    @MainActor
    func testSettingsCanRevealNestedActionsWithoutEditingTheWheel() throws {
        var config = Configuration()
        config.actions.swapAt(0, 5)
        let model = AppModel(config: config, persists: false)
        model.openSettings(.windows)
        XCTAssertTrue(model.revealAction(.window))
        XCTAssertEqual(model.page, .wheel)
        XCTAssertEqual(model.parentID, config.actions[0].id)
        XCTAssertEqual(model.items[model.selected].kind, .window)
        model.openSettings()
        XCTAssertEqual(model.settingsCategory, .windows)
        XCTAssertNil(model.parent)
        XCTAssertEqual(model.selected, 0)
        XCTAssertTrue(model.revealAction(.captureClipboard))
        XCTAssertEqual(model.items[model.selected].kind, .captureClipboard)
        model.openSettings(.files)
        XCTAssertTrue(model.revealAction(.terminal))
        XCTAssertEqual(model.selected, 5)
        XCTAssertNil(model.parent)
        XCTAssertEqual(model.editingProfile.actions, config.actions)
    }

    @MainActor
    func testMissingActionKeepsTheCurrentProfileAndSelection() {
        let model = AppModel(config: Configuration(), persists: false)
        model.selected = 2
        model.openSettings(.shortcuts)
        XCTAssertFalse(model.revealAction(.keyPress))
        XCTAssertEqual(model.selected, 2)
        XCTAssertEqual(model.settingsCategory, .shortcuts)
        XCTAssertEqual(model.page, .preferences)
    }

    @MainActor
    func testSettingsShortcutRespectsPermissionGuideAndLocalInput() {
        let model = AppModel(config: Configuration(), persists: false)
        XCTAssertTrue(model.canOpenSettings)
        model.showsAccess = true
        XCTAssertFalse(model.canOpenSettings)
        model.showsAccess = false
        model.pauseForLocalInput(true)
        XCTAssertFalse(model.canOpenSettings)
    }

    @MainActor
    func testPreviewDefaultsAndDisabledLiveLayout() throws {
        let suite = "SettingsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(WindowGuide.shouldPreview(demo: false, defaults: defaults))
        defaults.set(false, forKey: WindowGuide.previewKey)
        XCTAssertFalse(WindowGuide.shouldPreview(demo: false, defaults: defaults))
        XCTAssertTrue(WindowGuide.shouldPreview(demo: true, defaults: defaults))
        XCTAssertEqual(ScreenshotPreview.previewSeconds(in: defaults), 8)
        for value in [4, 8, 15, 30, -1, 60] {
            defaults.set(value, forKey: ScreenshotPreview.timeoutKey)
            XCTAssertEqual(ScreenshotPreview.previewSeconds(in: defaults), [4, 8, 15, 30].contains(value) ? value : 8)
        }
    }
}
