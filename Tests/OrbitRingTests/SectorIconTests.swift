import AppKit
import ImageIO
import XCTest
@testable import OrbitRing

final class SectorIconTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("orbit-icons-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testOldProfilesAndManuallyChosenSymbols() throws {
        let legacy = #"{"id":"5707FE9A-59B6-46BA-BA31-69DBA8CABD64","kind":"application","name":"Editor","target":"/Applications/Editor.app","symbol":"star"}"#
        var app = try JSONDecoder().decode(RingAction.self, from: Data(legacy.utf8))
        XCTAssertEqual(app.effectiveIconMode, .minimal)
        XCTAssertEqual(app.displaySymbol, "star")
        XCTAssertNil(app.iconSource)
        app.iconMode = .native
        XCTAssertEqual(app.iconSource, .app(app.target))
        app.target = "/Applications/Updated.app"
        XCTAssertEqual(app.iconSource, .app("/Applications/Updated.app"))
        app.iconMode = .minimal
        XCTAssertNil(app.iconSource)
        XCTAssertEqual(app.displaySymbol, "star")
        app.resetIcon()
        XCTAssertEqual(app.effectiveIconMode, .native)
        XCTAssertEqual(app.displayName, "Editor")
    }

    func testAutomaticSourcesAndFallbacks() {
        var app = RingAction(kind: .application)
        XCTAssertEqual(app.effectiveIconMode, .native)
        XCTAssertNil(app.iconSource)
        app.target = "/tmp/not-an-app"
        XCTAssertNil(app.iconSource)
        var folder = RingAction(kind: .folder, target: "~/Downloads")
        XCTAssertEqual(folder.effectiveIconMode, .minimal)
        folder.iconMode = .native
        XCTAssertEqual(folder.iconSource, .folder("~/Downloads"))
        var terminal = RingAction(kind: .terminal, target: "~/Documents")
        terminal.iconMode = .native
        terminal.terminalID = TerminalApp.systemID
        XCTAssertEqual(terminal.iconSource, .terminal(TerminalApp.systemID))
        terminal.terminalID = "com.mitchellh.ghostty"
        XCTAssertEqual(terminal.iconSource, .terminal("com.mitchellh.ghostty"))
        var screenshot = RingAction(kind: .captureClipboard)
        screenshot.iconMode = .native
        XCTAssertEqual(screenshot.iconSource, .app("/System/Applications/Utilities/Screenshot.app"))
        XCTAssertFalse(RingAction(kind: .group).supportsNativeIcon)
    }

    func testBrowserSelectionFollowsBrowserWithoutChangingWebsiteOrManualIcon() {
        let installed = InstalledBrowser(id: "example.app", name: "Example", url: URL(fileURLWithPath: "/Applications/Example.app"))
        var web = RingAction(kind: .website, target: "https://example.org")
        web.selectBrowser(installed, previous: nil)
        XCTAssertEqual(web.iconSource, .browser(installed.id))
        web.iconMode = .native
        web.selectBrowser(nil, previous: installed)
        XCTAssertEqual(web.iconSource, .browser(nil))
        web.useMinimalIcon("globe")
        web.selectBrowser(installed, previous: nil)
        XCTAssertNil(web.iconSource)
        XCTAssertEqual(web.browserID, installed.id)
        XCTAssertEqual(web.target, "https://example.org")
    }

    @MainActor
    func testAppDropUsesNativeUnlessIconWasExplicitlyChosen() throws {
        let file = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let app = try XCTUnwrap(RingAction.fromDrop(file))
        let model = AppModel(config: Configuration(), persists: false)
        XCTAssertTrue(model.proposeDrop(file, at: 2))
        model.applyDrop(try XCTUnwrap(model.drop))
        XCTAssertEqual(model.items[2].iconSource, .app(file.path))
        var custom = RingAction(kind: .website, target: "https://example.org")
        let id = UUID()
        custom.useCustomIcon(id)
        let new = custom.rebound(to: app)
        XCTAssertEqual(new.kind, .application)
        XCTAssertEqual(new.target, file.path)
        XCTAssertEqual(new.iconSource, .custom(id))
        custom.useMinimalIcon("bolt")
        XCTAssertEqual(custom.rebound(to: app).displaySymbol, "bolt")
    }

    func testImportPNGAndICNSAndKeepLocalCopies() throws {
        let dir = try temporary()
        let library = SectorIconLibrary(folder: dir.appendingPathComponent("icons"))
        for name in ["Docs/Icon.png", "Resources/OrbitRing.icns"] {
            let original = root.appendingPathComponent(name)
            let copy = dir.appendingPathComponent(original.lastPathComponent)
            try FileManager.default.copyItem(at: original, to: copy)
            let id = try library.store(copy)
            try FileManager.default.removeItem(at: copy)
            let img = try XCTUnwrap(library.image(for: .custom(id)))
            XCTAssertEqual(img.width, 96)
            XCTAssertEqual(img.height, 96)
            let png = try Data(contentsOf: library.folder.appendingPathComponent(id.uuidString + ".png"))
            XCTAssertTrue(png.starts(with: [137,80,78,71,13,10,26,10]))
            XCTAssertLessThan(png.count, 65536)
            library.remove(id)
            XCTAssertNil(library.image(for: .custom(id)))
        }
    }

    func testNativeAndIconOnlyAppImport() throws {
        let library = SectorIconLibrary(folder: try temporary())
        let path = "/System/Applications/Calculator.app"
        XCTAssertEqual(library.image(for: .app(path))?.width, 96)
        let id = try library.store(URL(fileURLWithPath: path))
        var item = RingAction(kind: .terminal, target: "~/Downloads")
        let actionID = item.id
        item.useCustomIcon(id)
        XCTAssertEqual(item.kind, .terminal)
        XCTAssertEqual(item.target, "~/Downloads")
        XCTAssertEqual(item.id, actionID)
        XCTAssertEqual(library.image(for: .custom(id))?.height, 96)
        XCTAssertNil(library.image(for: .app("/Applications/OrbitRingTestMissing.app")))
        XCTAssertNil(library.image(for: .browser("bad/id")))
        XCTAssertNil(library.image(for: .folder("/OrbitRingTestMissingDirectory")))
    }

    func testInvalidAndOversizedImportsLeaveNoFiles() throws {
        let dir = try temporary()
        let library = SectorIconLibrary(folder: dir.appendingPathComponent("icons"))
        let bad = dir.appendingPathComponent("bad.png")
        try Data("invalid".utf8).write(to: bad)
        XCTAssertThrowsError(try library.store(bad))
        let wrong = dir.appendingPathComponent("wrong.icns")
        try FileManager.default.copyItem(at: root.appendingPathComponent("Docs/Icon.png"), to: wrong)
        XCTAssertThrowsError(try library.store(wrong))
        XCTAssertThrowsError(try library.store(URL(string: "https://example.org/file.png")!))
        let huge = dir.appendingPathComponent("large.png")
        XCTAssertTrue(FileManager.default.createFile(atPath: huge.path, contents: nil))
        let handle = try FileHandle(forWritingTo: huge)
        try handle.truncate(atOffset: UInt64(SectorIconLibrary.maxBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try library.store(huge))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.folder.path))
    }

    func testLocalConfigurationSurvivesReloadButArchivesDoNotContainCustomReferences() throws {
        let suite = "OrbitRingTests.Icons.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var config = Configuration()
        let a = UUID(), b = UUID()
        config.actions[0].useCustomIcon(a)
        config.actions[2] = RingAction(kind: .group)
        config.actions[2].children?[1].useCustomIcon(b)
        config.actions[1].iconMode = .native
        config.actions[3].useCustomIcon(a)
        config.actions[3].useMinimalIcon("house")
        config.save(to: defaults)
        XCTAssertEqual(Configuration.load(from: defaults), config)
        for portable in [false, true] {
            let data = try ProfileArchive.encode(config.profiles[0], crossPlatform: portable)
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains(a.uuidString))
            XCTAssertFalse(text.contains(b.uuidString))
            XCTAssertFalse(text.contains("customIconID"))
            let imported = try ProfileArchive.decode(data, existing: [])
            XCTAssertEqual(imported.actions[0].effectiveIconMode, .minimal)
            XCTAssertNil(imported.actions[2].children?[1].customIconID)
            XCTAssertEqual(imported.actions[3].displaySymbol, "house")
        }
        let foreign = ProfileArchive(format: "OrbitRing", version: 7, profile: config.profiles[0], platform: "macOS")
        let copy = try ProfileArchive.decode(JSONEncoder().encode(foreign), existing: [])
        XCTAssertNil(copy.actions[0].customIconID)
        XCTAssertNil(copy.actions[2].children?[1].customIconID)
    }

    func testPortableV7OmitsMacIconModesAtBothLevels() throws {
        var profile = WheelProfile.original()
        profile.actions[0].iconMode = .native
        profile.actions[1].useMinimalIcon("camera")
        profile.actions[2] = RingAction(kind: .group)
        profile.actions[2].children?[0].useCustomIcon(UUID())
        let bytes = try ProfileArchive.encode(profile, crossPlatform: true)
        let archive = try JSONDecoder().decode(ProfileArchive.self, from: bytes)
        let actions = archive.profile.actions
        let entries = actions + actions.flatMap { $0.children ?? [] }
        XCTAssertTrue(entries.allSatisfy { $0.iconMode == nil && $0.customIconID == nil })
        XCTAssertEqual(actions[1].symbol, "camera")
        let native = try ProfileArchive.decode(ProfileArchive.encode(profile), existing: [])
        XCTAssertEqual(native.actions[0].iconMode, .native)
        XCTAssertEqual(native.actions[2].children?[0].iconMode, .minimal)
    }

    func testCleanupWaitsUntilNoProfileReferencesAnImage() throws {
        let suite = "OrbitRingTests.Cleanup.\(UUID())"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }
        let library = SectorIconLibrary(folder: try temporary())
        let id = try library.store(root.appendingPathComponent("Docs/Icon.png"))
        var config = Configuration()
        let store = ConfigurationStore(defaults: storage)
        XCTAssertTrue(store.save(config))
        config.actions[0] = RingAction(kind: .group)
        config.actions[0].children?[0].useCustomIcon(id)
        config.profiles.append(WheelProfile(name: "副本", actions: Preset.copy.items(copying: config.profiles[0])))
        config.actions[0].children?[0].resetIcon()
        XCTAssertTrue(store.save(config))
        store.retireIcons([id], keeping: config.customIconIDs, library: library)
        XCTAssertNotNil(library.image(for: .custom(id)))
        config.profiles.removeLast()
        XCTAssertTrue(store.save(config))
        store.retireIcons([id], keeping: config.customIconIDs, library: library)
        XCTAssertNotNil(library.image(for: .custom(id)), "Still needed by the backup")
        config.sound.toggle()
        XCTAssertTrue(store.save(config))
        store.retireIcons([], keeping: config.customIconIDs, library: library)
        XCTAssertNil(library.image(for: .custom(id)))
    }

    @MainActor
    func testCacheCoalescesRequestsAndRefreshInvalidates() async throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var loads = 0
            func load() -> CGImage? {
                lock.lock()
                defer { lock.unlock() }
                loads += 1
                return nil
            }
        }
        let counter = Counter()
        let cache = SectorIconCache { _ in counter.load() }
        let source = SectorIconSource.custom(UUID())
        async let a = cache.image(source)
        async let b = cache.image(source)
        _ = await (a, b)
        _ = await cache.image(source)
        XCTAssertEqual(counter.loads, 1)
        cache.refresh(source)
        _ = await cache.image(source)
        XCTAssertEqual(counter.loads, 2)
    }

    @MainActor
    func testSceneBindingPreservesCustomIconThroughUndoRedoAndRemoval() throws {
        let scene = try SceneRecipe.templates[0].copy(existing: [])
        let id = UUID()
        var config = Configuration()
        config.scenes = [scene]
        config.actions[1] = RingAction(kind: .group)
        config.actions[1].children?[2].useCustomIcon(id)
        let model = AppModel(config: config, persists: false)
        model.selected = 1
        model.enterGroup()
        model.selected = 2
        model.bindScene(try XCTUnwrap(model.proposedBinding(for: scene)))
        XCTAssertEqual(model.items[2].kind, .scene)
        XCTAssertEqual(model.items[2].iconSource, .custom(id))
        model.restoreEdit(redo: false)
        XCTAssertEqual(model.config, config)
        model.restoreEdit(redo: true)
        XCTAssertEqual(model.items[2].iconSource, .custom(id))
        model.removeScene(scene.id)
        XCTAssertEqual(model.items[2].kind, .unassigned)
        XCTAssertEqual(model.items[2].iconSource, .custom(id))
    }

    func testArchiveStripsBothTerminalAndThumbnailBindings() throws {
        let id = UUID()
        let terminal = "com.mitchellh.ghostty"
        var profile = WheelProfile.original()
        profile.actions[0] = RingAction(kind: .terminal, target: "~/Documents", terminalID: terminal)
        profile.actions[0].useCustomIcon(id)
        for shared in [true, false] {
            let archive = try ProfileArchive.encode(profile, crossPlatform: shared)
            let text = String(decoding: archive, as: UTF8.self)
            XCTAssertFalse(text.contains(terminal))
            XCTAssertFalse(text.contains(id.uuidString))
            let imported = try ProfileArchive.decode(archive, existing: [])
            XCTAssertEqual(imported.actions[0].kind, .terminal)
            XCTAssertNil(imported.actions[0].terminalID)
            XCTAssertNil(imported.actions[0].customIconID)
        }
    }
}
