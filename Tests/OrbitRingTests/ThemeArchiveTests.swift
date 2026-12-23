import Foundation
import XCTest
@testable import OrbitRing

final class ThemeArchiveTests: XCTestCase {
    private var samples: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Shared")
    }

    func testActualWindowsExportAppliesOnlyAppearanceAndBuiltInTone() throws {
        let theme = try ThemeArchive.read(samples.appendingPathComponent("RoseGlass.theme.json"))
        var base = Configuration()
        base.actions = WindowPlacement.preset()
        base.trigger = .optionCommand
        base.size = 420
        base.sound = false
        base.volume = 0.17
        base.haptics = true
        base.quickFlick = true
        base.rules = [AppRule(id: "example.local", name: "Example", profileID: nil)]
        let result = theme.applying(to: base)
        XCTAssertEqual(result.look.theme, .glass)
        XCTAssertEqual(result.look.motion, .fade)
        XCTAssertEqual(result.look.frost, 0.54)
        XCTAssertEqual(result.look.duration, 0.22)
        XCTAssertEqual(result.theme, .tactile)
        XCTAssertEqual(result.tint, .pink)
        var expected = base
        expected.look = result.look
        expected.tint = .pink
        expected.theme = .tactile
        XCTAssertEqual(result, expected)
        XCTAssertEqual(base.look, RingLook())
    }

    func testExportAndImportAcrossAllModesWithoutUserContent() throws {
        var config = Configuration()
        config.rules = [AppRule(id: "com.private", name: "Internal", profileID: config.defaultID)]
        config.actions[0] = RingAction(kind: .folder, target: "~/private-folder")
        for style in WheelTheme.allCases {
            for entrance in Entrance.allCases {
                for sound in SoundTheme.allCases {
                    config.look = RingLook(theme: style, motion: entrance, duration: 0.32, frost: 0.38, customRGB: 0xffffff)
                    config.theme = sound
                    let archive = ThemeArchive(config)
                    let data = try archive.encoded()
                    let json = String(decoding: data, as: UTF8.self)
                    for item in ["Internal", "private-folder", "actions", "profiles", "volume", "haptics", "trigger", "customSounds"] {
                        XCTAssertFalse(json.contains(item), item)
                    }
                    XCTAssertEqual(try ThemeArchive.decode(data), archive)
                    XCTAssertEqual(try ThemeArchive.decode(data).applying(to: config), config)
                }
            }
        }
    }

    func testCustomRGBExampleAndSwiftExportForWindows() throws {
        var config = Configuration()
        config.look = RingLook(theme: .neon, motion: .spin, duration: 0.19, frost: 0.63, customRGB: 0x528bff)
        config.tint = .blue
        config.theme = .synth
        let archive = ThemeArchive(config)
        XCTAssertEqual(try ThemeArchive.read(samples.appendingPathComponent("PolarNight.theme.json")), archive)
        if let file = ProcessInfo.processInfo.environment["ORBIT_SWIFT_THEME"] {
            try archive.encoded().write(to: URL(fileURLWithPath: file))
        }
    }

    func testMalformedOrIncompatibleFilesAreRejected() throws {
        let data = try ThemeArchive(Configuration()).encoded()
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        let invalid: [(String, Any)] = [
            ("format", "OrbitRing"), ("version", 2), ("theme", "unknown"), ("tint", "unknown"),
            ("customRGB", -1), ("customRGB", 0x1000000), ("durationMS", 79), ("durationMS", 321),
            ("frostPercent", 37), ("frostPercent", 93), ("motion", "unsupported"), ("soundTheme", "unsupported")
        ]
        for (key, value) in invalid {
            var bad = original
            bad[key] = value
            XCTAssertThrowsError(try ThemeArchive.decode(JSONSerialization.data(withJSONObject: bad)), key)
        }
        XCTAssertThrowsError(try ThemeArchive.decode(Data()))
        XCTAssertThrowsError(try ThemeArchive.decode(Data(count: ThemeArchive.limit + 1)))
        XCTAssertThrowsError(try ThemeArchive.decode(ProfileArchive.encode(.original())))
        XCTAssertThrowsError(try ProfileArchive.decode(data, existing: []))
    }

    func testOldSettingsAndCustomSoundsSurviveApplyingTheme() async throws {
        let imported = try ThemeArchive.read(samples.appendingPathComponent("PolarNight.theme.json"))
        try await MainActor.run {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let library = SoundLibrary(folder: folder.appendingPathComponent("sounds"))
            let file = folder.appendingPathComponent("private.wav")
            try Cue.open.wave(.glass).write(to: file)
            let audio = RingAudio(library: library)
            try audio.replace(.confirm, from: file)
            let current = audio.custom
            let updated = imported.applying(to: Configuration())
            audio.theme = updated.theme
            XCTAssertEqual(audio.theme, .synth)
            XCTAssertEqual(audio.custom, current)
            XCTAssertEqual(library.load(), current)
        }
    }
}
