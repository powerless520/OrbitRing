import XCTest
@testable import OrbitRing

final class BrowserTests: XCTestCase {
    private let safari = InstalledBrowser(id: "com.apple.Safari", name: "Safari",
                                         url: URL(fileURLWithPath: "/Applications/Safari.app"))
    private let thirdParty = InstalledBrowser(id: "org.example.Browser", name: "Example Browser",
                                             url: URL(fileURLWithPath: "/Applications/Example Browser.app"))
    private let web = URL(string: "https://example.org/docs?a=1&b=2#test")!

    func testBrowserReleaseChoiceSurvivesEditingWithoutReorderingTheFan() throws {
        var root = RingAction(kind: .browser, browserID: safari.id)
        XCTAssertEqual(root.forPresentation(plan: nil, displays: 1).primaryAction?.browserCommand, .newTab)
        for command in BrowserWheel.Command.allCases {
            root.browserCommand = command
            let saved = try JSONDecoder().decode(RingAction.self, from: JSONEncoder().encode(root))
            for menu in [saved.forPresentation(plan: nil, displays: 1), saved.addingMenu()] {
                XCTAssertEqual(menu.children?.compactMap(\.browserCommand), BrowserWheel.Command.allCases)
                XCTAssertEqual(menu.primaryAction?.browserCommand, command)
                XCTAssertEqual(menu.primaryAction?.browserID, safari.id)
            }
        }
    }

    func testSystemAndExplicitBrowserRouting() throws {
        let chromeDefault = BrowserCatalog(candidates: [safari], system: thirdParty)
        let safariDefault = BrowserCatalog(candidates: [thirdParty], system: safari)
        var action = RingAction(kind: .browser)
        XCTAssertEqual(try chromeDefault.destination(for: action), .launch(thirdParty.url))
        XCTAssertEqual(try safariDefault.destination(for: action), .launch(safari.url))
        action.browserID = safari.id
        XCTAssertEqual(try chromeDefault.destination(for: action), .launch(safari.url))
        action = RingAction(kind: .website, target: web.absoluteString)
        XCTAssertEqual(try chromeDefault.destination(for: action), .web(web, using: nil))
        action.browserID = thirdParty.id
        XCTAssertEqual(try safariDefault.destination(for: action), .web(web, using: thirdParty.url))
    }

    func testUnavailableChoiceDoesNotSilentlyOpenDefault() {
        let catalog = BrowserCatalog(system: safari)
        for type in [ActionKind.browser, .website] {
            let missing = RingAction(kind: type, target: type == .website ? web.absoluteString : "",
                                     browserID: thirdParty.id)
            XCTAssertThrowsError(try catalog.destination(for: missing)) { error in
                guard case BrowserCatalog.Failure.unavailable(let id) = error else {
                    return XCTFail("Missing browser must be reported")
                }
                XCTAssertEqual(id, self.thirdParty.id)
            }
        }
        XCTAssertThrowsError(try BrowserCatalog().destination(for: RingAction(kind: .browser)))
    }

    func testDiscoveryFiltersAndDeduplicatesInstallations() {
        let cache = InstalledBrowser(id: "com.test.Cached", name: "Build", url:
            URL(fileURLWithPath: "/Users/test/Library/Caches/tool/Build.app"))
        let helper = InstalledBrowser(id: "com.test.Helper", name: "Helper", url:
            URL(fileURLWithPath: "/Applications/Host.app/Contents/Helper.app"))
        let catalog = BrowserCatalog(candidates: [cache, thirdParty, safari, helper, thirdParty], system: thirdParty)
        XCTAssertEqual(catalog.installed, [safari, thirdParty])
        XCTAssertTrue(InstalledBrowser.supportsWeb(["other", "http", "HTTPS"]))
        XCTAssertFalse(InstalledBrowser.supportsWeb(["https", "custom"]))
        XCTAssertFalse(InstalledBrowser.supportsWeb(["file"]))
    }

    func testInvalidSettingsCannotBecomeApplicationLaunches() {
        for value in ["", "../../tmp", "file:///bad.app", "org.example.Bad\nApp", String(repeating: "x", count: 256)] {
            let action = RingAction(kind: .browser, browserID: value)
            XCTAssertNotNil(action.validationMessage)
            XCTAssertThrowsError(try BrowserCatalog(system: safari).destination(for: action))
        }
        XCTAssertNotNil(RingAction(kind: .application, target: "/Apps/Example.app", browserID: safari.id).validationMessage)
        XCTAssertThrowsError(try BrowserCatalog(system: safari).destination(for:
            RingAction(kind: .website, target: "file:///tmp/demo", browserID: safari.id)))
    }

    func testSelectionRespectsLabelsAndWebTargets() {
        var action = RingAction(kind: .browser)
        action.selectBrowser(safari, previous: nil)
        XCTAssertEqual(action.displayName, "Safari")
        action.selectBrowser(thirdParty, previous: safari)
        XCTAssertEqual(action.displayName, "Example Browser")
        action.selectBrowser(nil, previous: thirdParty)
        XCTAssertEqual(action.displayName, "浏览器")
        action.name = "工作"
        action.selectBrowser(safari, previous: nil)
        XCTAssertEqual(action.displayName, "工作")
        var website = RingAction(kind: .website, name: "资料", target: web.absoluteString)
        website.selectBrowser(thirdParty, previous: nil)
        XCTAssertEqual(website.name, "资料")
        XCTAssertEqual(website.target, web.absoluteString)
        XCTAssertEqual(website.browserID, thirdParty.id)
    }

    func testOldPreferencesMigrateOnceAndPreserveApplicationActions() throws {
        let suite = "BrowserMigration.\(UUID())"
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        var old = Configuration()
        old.actions.swapAt(2, 3) // In the legacy layout the browser occupied the fourth slot.
        let slot = RingAction.originalBrowserSlot
        old.actions[3] = RingAction(id: slot, kind: .application, name: "常用", symbol: "star", target: safari.url.path)
        old.actions[4] = RingAction(kind: .application, name: "自定义", target: safari.url.path)
        let bytes = try JSONEncoder().encode(old)
        storage.set(bytes, forKey: "orbit.configuration.v2")
        var updated = Configuration.load(from: storage)
        XCTAssertEqual(updated.actions[3].kind, .browser)
        XCTAssertEqual(updated.actions[3].id, slot)
        XCTAssertEqual(updated.actions[3].name, "常用")
        XCTAssertEqual(updated.actions[3].symbol, "star")
        XCTAssertEqual(updated.actions[3].browserID, safari.id)
        XCTAssertEqual(updated.actions[4], old.actions[4])
        updated.actions[3].browserID = thirdParty.id
        updated.save(to: storage)
        XCTAssertEqual(storage.data(forKey: "orbit.configuration.v2"), bytes)
        XCTAssertEqual(Configuration.load(from: storage), updated)
    }

    func testArchiveKeepsExplicitBrowsersAndImportsOldNestedPresets() throws {
        var profile = WheelProfile.original()
        profile.actions.swapAt(2, 3)
        profile.actions[3] = RingAction(kind: .group)
        profile.actions[3].children?[1] = RingAction(kind: .application, name: "浏览器", symbol: "safari",
                                                    target: safari.url.path)
        let legacy = ProfileArchive(format: "OrbitRing", version: 1, profile: profile)
        let upgraded = try ProfileArchive.decode(JSONEncoder().encode(legacy), existing: [])
        XCTAssertEqual(upgraded.actions[3].children?[1].browserID, safari.id)
        profile.actions[3].children?[1] = RingAction(kind: .website, target: web.absoluteString,
                                                    browserID: thirdParty.id)
        let data = try ProfileArchive.encode(profile)
        XCTAssertEqual(try JSONDecoder().decode(ProfileArchive.self, from: data).version, 2)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("/Applications/"))
        let copy = try ProfileArchive.decode(data, existing: [])
        XCTAssertEqual(copy.actions[3].children?[1].browserID, thirdParty.id)
        profile.actions[3].children?[1].browserID = nil
        let compatible = try ProfileArchive.encode(profile)
        XCTAssertEqual(try JSONDecoder().decode(ProfileArchive.self, from: compatible).version, 1)
    }
}
