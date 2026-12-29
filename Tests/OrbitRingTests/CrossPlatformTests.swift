import XCTest
@testable import OrbitRing

final class CrossPlatformTests: XCTestCase {
    private var samples: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared")
    }

    func testSharedPresetMenu() throws {
        let data = try Data(contentsOf: samples.appendingPathComponent("Fixtures/Presets.json"))
        XCTAssertEqual(Preset.allCases.map(\.rawValue), try JSONDecoder().decode([String].self, from: data))
        let current = WheelProfile.original(actions: RingAction.dailyDefaults)
        for preset in Preset.allCases {
            let items = preset.items(copying: current)
            XCTAssertTrue(Set(items.map(\.id)).isDisjoint(with: current.actions.map(\.id)))
            XCTAssertTrue(WheelProfile(name: preset.rawValue, actions: items).isValid)
        }
    }

    func testEightSectorToolsAndCustomizedCapture() throws {
        let config = Configuration.fresh
        let original = config.actions
        XCTAssertEqual(original.map(\.kind), [.terminal, .captureClipboard, .browser, .color, .search, .group, .clipboard, .group])
        XCTAssertTrue(config.profiles[0].needsPasteTarget)
        let items = original.map { $0.forPresentation(plan: nil, displays: 2) }
        XCTAssertFalse(items[0].hasSubmenu)
        XCTAssertEqual(items[3].primaryAction, original[3])
        XCTAssertEqual(items[3].children?.map(\.kind), [.colorHex, .colorRGB, .colorHSL, .recentColors])
        XCTAssertEqual(items[6].children?.map(\.kind), [.pastePlain, .clipboardHistory, .pasteSmart])
        XCTAssertEqual(items[6].primaryAction?.kind, .clipboardHistory)
        XCTAssertEqual(original[3].addingMenu().duplicate().primaryAction?.kind, .color)
        let group = original[1].addingMenu(includeColor: true)
        XCTAssertEqual(group.children?.count, 8)
        XCTAssertEqual(group.primaryAction?.captureCommand, .copy)
        XCTAssertEqual(group.children?.last?.kind, .color)
        XCTAssertFalse(group.children!.last!.hasSubmenu)
        XCTAssertEqual(original[1].addingMenu().children?.count, 7)
        var profile = config.profiles[0]
        profile.actions[1] = group
        let bytes = try ProfileArchive.encode(profile, crossPlatform: true)
        let copy = try ProfileArchive.decode(bytes, existing: [])
        XCTAssertEqual(copy.actions.map(\.kind), profile.actions.map(\.kind))
        XCTAssertEqual(copy.actions[1].children?.last?.kind, .color)
        if let path = ProcessInfo.processInfo.environment["ORBITRING_PACK_TEST_DIR"] {
            try bytes.write(to: URL(fileURLWithPath: path).appendingPathComponent("tools-mac.json"))
            let file = URL(fileURLWithPath: path).appendingPathComponent("tools-win.json")
            if FileManager.default.fileExists(atPath: file.path) {
                let received = try ProfileArchive.read(from: file, existing: [])
                XCTAssertEqual(received.actions.map(\.kind), profile.actions.map(\.kind))
                XCTAssertEqual(received.actions[1].children?.last?.kind, .color)
            }
        }
        profile.actions[3].target = "unexpected"
        XCTAssertThrowsError(try ProfileArchive.encode(profile, crossPlatform: true))
    }

    func testDailyProfilePortableFieldsAndWindowStates() throws {
        var profile = WheelProfile.original(actions: RingAction.dailyDefaults)
        profile.actions[2].browserCommand = .newWindow
        profile.actions[5].submenuDisabled = true
        let data = try ProfileArchive.encode(profile, crossPlatform: true)
        let archive = try JSONDecoder().decode(ProfileArchive.self, from: data)
        let actions = archive.profile.actions
        XCTAssertNil(actions[2].browserCommand)
        XCTAssertEqual(actions[3].kind, .search)
        XCTAssertNil(actions[5].primaryID)
        XCTAssertNil(actions[5].submenuDisabled)
        XCTAssertNil(actions[5].children?.first?.togglesMaximize)
        XCTAssertEqual(actions[5].children?.compactMap(\.placement), RingAction.dailyWindows)
        XCTAssertEqual(profile.actions[2].browserCommand, .newWindow)
        if let path = ProcessInfo.processInfo.environment["ORBIT_DAILY_INPUT"] {
            let returned = try ProfileArchive.read(from: URL(fileURLWithPath: path), existing: [])
            XCTAssertEqual(returned.actions.map(\.kind), actions.map(\.kind))
            XCTAssertEqual(returned.actions[5].children?.compactMap(\.placement), RingAction.dailyWindows)
        }
        if let path = ProcessInfo.processInfo.environment["ORBIT_DAILY_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    func testSharedSearchScopes() throws {
        let file = samples.appendingPathComponent("Fixtures/Search.orbitring.json")
        let imported = try ProfileArchive.read(from: file, existing: [])
        let copy = try ProfileArchive.decode(ProfileArchive.encode(imported, crossPlatform: true), existing: [])
        XCTAssertEqual(copy.actions.map(\.kind), [.search, .search, .group])
        XCTAssertEqual(copy.actions[1].searchScope, .apps)
        XCTAssertEqual(copy.actions[2].children?.compactMap(\.searchScope), [.actions, .files, .favorites, .clips])
    }

    func testWindowsRunnerExportAndSwiftRoundTrip() throws {
        let input = ProcessInfo.processInfo.environment["ORBIT_INTERCHANGE_INPUT"]
        let url = input.map { URL(fileURLWithPath: $0) } ?? samples.appendingPathComponent("FromWindows.orbitring.json")
        let windows = try ProfileArchive.read(from: url, existing: [])
        let original = try ProfileArchive.read(from: samples.appendingPathComponent("Example.orbitring.json"), existing: [])
        XCTAssertEqual(windows.name, original.name)
        XCTAssertEqual(windows.actions.map(\.kind), original.actions.map(\.kind))
        XCTAssertEqual(windows.actions.map(\.target), original.actions.map(\.target))
        let children = try XCTUnwrap(windows.actions[4].children)
        XCTAssertEqual(children.map(\.kind), [.website, .folder, .unassigned, .window])
        XCTAssertEqual(children[0].target, "https://github.com/powerless520/OrbitRing")
        XCTAssertEqual(children[1].target, "~/Documents")
        XCTAssertEqual(children[3].placement, .left)
        let data = try ProfileArchive.encode(windows, crossPlatform: true)
        let archive = try JSONDecoder().decode(ProfileArchive.self, from: data)
        XCTAssertEqual(archive.version, 7)
        XCTAssertEqual(archive.platform, "macOS")
        XCTAssertEqual(archive.portable, true)
        let copy = try ProfileArchive.decode(data, existing: [windows])
        XCTAssertNotEqual(copy.id, windows.id)
        XCTAssertNotEqual(copy.name, windows.name)
        XCTAssertEqual(copy.actions[4].children?.map(\.kind), children.map(\.kind))
        if let path = ProcessInfo.processInfo.environment["ORBIT_INTERCHANGE_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: path))
        }
    }

    func testUnknownPortableChildRetainsOnlyItsDisplayFields() throws {
        let bytes = try Data(contentsOf: samples.appendingPathComponent("Example.orbitring.json"))
        let text = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\"website\"", with: "\"futureAction\"")
        let copy = try ProfileArchive.decode(Data(text.utf8), existing: [])
        let child = try XCTUnwrap(copy.actions[4].children?.first)
        XCTAssertEqual(child.kind, .unassigned)
        XCTAssertEqual(child.name, "项目主页")
        XCTAssertTrue(child.target.isEmpty)
        XCTAssertEqual(copy.actions[4].children?.count, 4)
    }

    func testLegacyProfileFixturesRetainNativeFieldsAndConvertPrivateActions() throws {
        let kinds: [ActionKind] = [.browser, .browser, .keyPress, .clipboardHistory, .textTools, .window]
        for (index, kind) in kinds.enumerated() {
            let file = samples.appendingPathComponent("Fixtures/Profiles/mac-v\(index + 1).json")
            let native = try ProfileArchive.read(from: file, existing: [])
            XCTAssertEqual(native.actions[0].kind, kind)
            if kind == .browser { XCTAssertEqual(native.actions[0].browserID, InstalledBrowser.safariID) }
            if kind == .keyPress { XCTAssertEqual(native.actions[0].chord?.title, "⌘C") }
            XCTAssertEqual(native.actions[2].target, "~/Work Space/中文")
            let bytes = try ProfileArchive.encode(native, crossPlatform: true)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("Work Space"))
            let portable = try ProfileArchive.decode(bytes, existing: [native])
            XCTAssertEqual(portable.actions[0].kind, kind == .window ? .window : .unassigned)
            XCTAssertEqual(portable.actions[1].name, "下载 👩‍💻")
            XCTAssertEqual(portable.actions[2].kind, .unassigned)
            XCTAssertEqual(Array(portable.actions[2].name.utf8), Array("Cafe\u{301}".utf8))
            XCTAssertNotEqual(portable.actions[2].id, native.actions[2].id)
        }
    }

    func testPortableNamesCountNFCScalarsAndPreserveText() throws {
        var profile = WheelProfile.original()
        profile.actions[0] = RingAction(kind: .group)
        let label = String(repeating: "🌎", count: 128)
        let symbol = String(repeating: "e\u{301}", count: 128)
        profile.actions[0].children?[0].name = label
        profile.actions[0].children?[0].symbol = symbol
        for (text, count) in [("😀", 13), ("😀", 24), ("e\u{301}", 24), ("👩‍💻", 8), ("开发𠮷野家", 1)] {
            profile.name = String(repeating: text, count: count)
            let windows = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
            let imported = try ProfileArchive.decode(JSONEncoder().encode(windows), existing: [])
            let data = try ProfileArchive.encode(imported, crossPlatform: true)
            let copy = try ProfileArchive.decode(data, existing: [])
            XCTAssertEqual(Array(copy.name.utf8), Array(profile.name.utf8))
            XCTAssertEqual(copy.actions[0].children?[0].name, label)
            XCTAssertEqual(copy.actions[0].children?[0].symbol, symbol)
        }
        profile.name = String(repeating: "👩‍💻", count: 8)
        let data = try ProfileArchive.encode(profile, crossPlatform: true)
        let duplicate = try ProfileArchive.decode(data, existing: [profile])
        XCTAssertEqual(duplicate.name, String(repeating: "👩‍💻", count: 6) + " (2)")
        XCTAssertNoThrow(try ProfileArchive.encode(duplicate, crossPlatform: true))
        for pair in ["👍🏽", "🇭🇰", "✈️"] {
            let prefix = String(repeating: "字", count: 19)
            profile.name = prefix + pair + "123"
            let archive = try ProfileArchive.encode(profile, crossPlatform: true)
            XCTAssertEqual(try ProfileArchive.decode(archive, existing: [profile]).name, prefix + " (2)")
        }

        for name in [String(repeating: "😀", count: 25), String(repeating: "👩‍💻", count: 9),
                     "line\u{2028}break", "bad\u{202E}"] {
            profile.name = name
            let windows = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
            XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(windows), existing: []))
            XCTAssertThrowsError(try ProfileArchive.encode(profile, crossPlatform: true))
        }
        profile.name = String(repeating: "👩‍💻", count: 9)
        let native = try ProfileArchive.encode(profile)
        XCTAssertEqual(try ProfileArchive.decode(native, existing: []).name, profile.name)
        profile.name = "开发"
        profile.actions[0].children?[0].name = label + "x"
        XCTAssertThrowsError(try ProfileArchive.encode(profile, crossPlatform: true))
    }

    func testPrivateActionsAndCustomPathsAreUnboundOnlyInPortableCopy() throws {
        var profile = WheelProfile.original()
        profile.actions = [
            RingAction(kind: .application, target: "/Applications/Example.app"),
            RingAction(kind: .keyPress, chord: KeyChord.examples[0].chord),
            RingAction(kind: .browser, browserID: "com.apple.Safari"),
            RingAction(kind: .shortcut, target: "internal-workflow"),
            RingAction(kind: .terminal, target: "/Users/demo/private"),
            RingAction(kind: .folder, target: "/Users/demo/Documents"),
            RingAction(kind: .group)
        ]
        profile.actions[6].children?[0] = RingAction(kind: .clipboardHistory)
        let full = try ProfileArchive.encode(profile, home: "/Users/demo")
        let nativeCopy = try ProfileArchive.decode(full, existing: [])
        XCTAssertEqual(nativeCopy.actions.map(\.kind), profile.actions.map(\.kind))
        XCTAssertEqual(nativeCopy.actions[0].target, "/Applications/Example.app")
        let portable = try ProfileArchive.encode(profile, home: "/Users/demo", crossPlatform: true)
        let data = String(decoding: portable, as: UTF8.self)
        for value in ["private", "internal-workflow", "Example.app", "com.apple.Safari", "chord", "clipboardHistory"] {
            XCTAssertFalse(data.contains(value), value)
        }
        let copy = try ProfileArchive.decode(portable, existing: [])
        XCTAssertEqual(copy.actions.prefix(5).map(\.kind), Array(repeating: .unassigned, count: 5))
        XCTAssertEqual(copy.actions[5].target, "~/Documents")
        XCTAssertEqual(copy.actions[6].children?[0].kind, .unassigned)
        XCTAssertTrue(copy.isValid)
    }

    func testForeignTargetsCannotLaunchAsLocalPrograms() throws {
        var profile = WheelProfile.original()
        profile.actions[0] = RingAction(kind: .application, target: "C:\\Test\\App.exe")
        profile.actions[1] = RingAction(kind: .folder, target: "C:\\Users\\Someone\\Work")
        profile.actions[2] = RingAction(kind: .website, target: "https://example.org")
        let input = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
        let result = try ProfileArchive.decode(JSONEncoder().encode(input), existing: [])
        XCTAssertEqual(result.actions[0].kind, .unassigned)
        XCTAssertEqual(result.actions[1].kind, .unassigned)
        XCTAssertTrue(result.actions[0].target.isEmpty)
        XCTAssertTrue(result.actions[1].target.isEmpty)
        XCTAssertEqual(result.actions[2].kind, .website)
        var forged = input
        forged.platform = "unknown"
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(forged), existing: []))
        profile.actions[2].target = "file:///Applications/Safari.app"
        forged = ProfileArchive(format: "OrbitRing", version: 7, profile: profile, platform: "windows")
        XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(forged), existing: []))
    }

    func testV19ConfigurationCanBeRetainedForDowngrade() throws {
        let suite = "CrossPlatform.\(UUID())"
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        var old = Configuration()
        old.actions = WindowPlacement.preset()
        old.look.theme = .glass
        let bytes = try JSONEncoder().encode(old)
        storage.set(bytes, forKey: "orbit.configuration.v8")
        var current = Configuration.load(from: storage)
        XCTAssertEqual(old, current)
        current.actions[1] = RingAction(kind: .unassigned)
        current.save(to: storage)
        XCTAssertEqual(Configuration.load(from: storage), current)
        XCTAssertEqual(bytes, storage.data(forKey: "orbit.configuration.v8"))
    }

    func testReleaseURLsAreStrictAndComparedNumerically() throws {
        let latest = try XCTUnwrap(ReleaseVersion.from(tag: URL(string: ReleaseVersion.releases + "tag/v2.1.10")!))
        XCTAssertGreaterThan(latest, try XCTUnwrap(ReleaseVersion("2.1.9")))
        XCTAssertGreaterThan(try XCTUnwrap(ReleaseVersion("2.0.0")), try XCTUnwrap(ReleaseVersion("1.99.99")))
        XCTAssertEqual(latest.description, "2.1.10")
        for item in ["2.0", "2.1.0-rc1", "1.02.3", "1.2.3.4", "3.0.-1", "1.0.0?next=x", "1.2.3/"] {
            XCTAssertNil(ReleaseVersion.from(tag: URL(string: ReleaseVersion.releases + "tag/v" + item)!))
        }
        XCTAssertNil(ReleaseVersion.from(tag: URL(string: "https://github.com/another/OrbitRing/releases/tag/v9.0.0")!))
        XCTAssertNil(ReleaseVersion.from(tag: URL(string: "https://github.com.example.org/powerless520/OrbitRing/releases/tag/v9.0.0")!))
    }

    func testPastedWebsiteTrimsOnlySurroundingSpacesInPortableProfiles() throws {
        var value = WheelProfile.original()
        let url = "https://example.org/a%20b?q=1"
        let action = RingAction(kind: .website, target: "  " + url + "　")
        XCTAssertNil(action.validationMessage)
        value.actions[0] = action
        value.actions[1] = RingAction(kind: .group)
        value.actions[1].children?[0] = action.duplicate()
        let exported = try ProfileArchive.encode(value, crossPlatform: true)
        let windows = ProfileArchive(format: "OrbitRing", version: 7, profile: value, platform: "windows", portable: true)
        for data in [exported, try JSONEncoder().encode(windows)] {
            let result = try ProfileArchive.decode(data, existing: [])
            XCTAssertEqual(result.actions[0].target, url)
            XCTAssertEqual(result.actions[1].children?[0].target, url)
        }
        for invalid in [" file:///tmp/demo", "\thttps://example.org", "https://example.org\n"] {
            value.actions[0].target = invalid
            XCTAssertThrowsError(try ProfileArchive.encode(value, crossPlatform: true))
            let incoming = ProfileArchive(format: "OrbitRing", version: 7, profile: value, platform: "windows", portable: true)
            XCTAssertThrowsError(try ProfileArchive.decode(JSONEncoder().encode(incoming), existing: []))
        }
    }

    func testImportedNamesRespectMacEditorComparisonAndExistingSuffixes() throws {
        for (stored, requested) in [("Straße", "STRASSE"), ("Σ", "ς"), ("Cafe\u{301}", "CAFÉ"), ("工作", "工作")] {
            var source = WheelProfile.original()
            source.name = requested
            let existing = [stored, stored + " (2)"].map { WheelProfile(name: $0, actions: RingAction.defaults) }
            for portable in [false, true] {
                let data = try ProfileArchive.encode(source, crossPlatform: portable)
                let result = try ProfileArchive.decode(data, existing: existing)
                XCTAssertEqual(result.name, requested + " (3)")
                XCTAssertFalse(existing.contains { ProfileArchive.sameName($0.name, result.name) })
            }
        }
    }
}
