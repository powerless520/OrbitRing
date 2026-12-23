import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import OrbitRing

final class AppearanceTests: XCTestCase {
    private func withPreferences(_ action: (UserDefaults) throws -> Void) rethrows {
        let id = "OrbitRingAppearanceTests.\(UUID())"
        let storage = UserDefaults(suiteName: id)!
        defer { storage.removePersistentDomain(forName: id) }
        try action(storage)
    }

    func testOldConfigurationKeepsLayoutAndFeedbackSettings() throws {
        try withPreferences { storage in
            var previous = Configuration()
            previous.actions = KeyChord.editorActions()
            previous.haptics = true
            previous.trigger = .optionCommand
            previous.theme = .tactile
            previous.tint = .green
            previous.volume = 0.36
            previous.rules = [AppRule(id: "com.test", name: "Test", profileID: nil)]
            let bytes = try JSONEncoder().encode(previous)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("appearance"))
            storage.set(bytes, forKey: "orbit.configuration.v4")
            var config = Configuration.load(from: storage)
            XCTAssertEqual(config, previous)
            XCTAssertEqual(config.look.theme, .classic)
            config.look.theme = .glass
            config.look.motion = .spin
            config.look.frost = 0.51
            config.look.duration = 0.27
            config.look.customRGB = 0x087bad
            config.theme = .synth
            config.save(to: storage)
            XCTAssertEqual(Configuration.load(from: storage), config)
            XCTAssertEqual(storage.data(forKey: "orbit.configuration.v4"), bytes)
        }
    }

    func testResetAppearanceDoesNotChangeProfilesOrSound() {
        var original = Configuration()
        original.actions = KeyChord.editorActions()
        original.volume = 0.11
        original.theme = .synth
        original.enabled = false
        var changed = original
        changed.look.theme = .neon
        changed.look.motion = .off
        changed.look.customRGB = 0xffcc00
        changed.useTint(.pink)
        XCTAssertNil(changed.look.customRGB)
        XCTAssertEqual(changed.tint, .pink)
        changed.resetAppearance()
        XCTAssertEqual(original, changed)
    }

    func testAppearanceRangeAndAccessibility() {
        withPreferences { storage in
            var config = Configuration()
            config.look = RingLook(theme: .glass, motion: .spin, duration: 8, frost: -1, customRGB: -13)
            config.save(to: storage)
            let actual = Configuration.load(from: storage).look
            XCTAssertEqual(actual.frost, 0.38)
            XCTAssertEqual(actual.duration, 0.32)
            XCTAssertNil(actual.customRGB)
            XCTAssertFalse(actual.usesBlur(reduceTransparency: true))
            XCTAssertTrue(actual.usesBlur(reduceTransparency: false))
            XCTAssertEqual(actual.entrance(reduceMotion: true), .off)
            XCTAssertEqual(actual.entrance(reduceMotion: false), .spin)
            config.look.frost = 3
            config.look.duration = 0
            config.look.customRGB = 0x1000000
            config.save(to: storage)
            let limited = Configuration.load(from: storage).look
            XCTAssertEqual(limited.duration, 0.08)
            XCTAssertEqual(limited.frost, 0.92)
            XCTAssertNil(limited.customRGB)
        }
    }

    func testHighlightColorsAndContrast() {
        for rgb in [0, 0xffffff, 0xabcdef, 0xc89111] {
            XCTAssertEqual(RingLook.rgb(Color(hex: rgb)), rgb)
        }
        XCTAssertTrue(RingLook.isBright(0xffdd77))
        XCTAssertFalse(RingLook.isBright(0x060833))
        for theme in WheelTheme.allCases {
            var config = Configuration()
            config.look.theme = theme
            config.look.customRGB = 0xffffff
            let paint = WheelPaint(config, opaque: true)
            XCTAssertEqual(paint.frost, 1)
            XCTAssertEqual(paint.fill(selected: true, outer: false).count, 2)
            XCTAssertEqual(paint.fill(selected: false, outer: true).count, 2)
            if theme == .classic || theme == .glass { XCTAssertEqual(paint.label(true), .ink) }
        }
    }
}

final class SoundLibraryTests: XCTestCase {
    private func temporaryLibrary(_ body: (URL, SoundLibrary) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory, SoundLibrary(folder: directory.appendingPathComponent("Clips")))
    }

    // Combine PCM frames to test the duration limits with real, decodable audio.
    private func repeatedWave(_ count: Int) -> Data {
        let data = Cue.confirm.wave(.glass)
        var wave = Data(data.prefix(44))
        for _ in 0..<count { wave.append(data.dropFirst(44)) }
        for (offset, length) in [(4, wave.count - 8), (40, wave.count - 44)] {
            var value = UInt32(length).littleEndian
            withUnsafeBytes(of: &value) { wave.replaceSubrange(offset..<offset+4, with: $0) }
        }
        return wave
    }

    func testAllCuesDecodeAndDifferWithoutPlayback() throws {
        for cue in Cue.allCases {
            let variants = SoundTheme.allCases.map { cue.wave($0) }
            XCTAssertEqual(Set(variants).count, SoundTheme.allCases.count)
            for bytes in variants {
                try SoundLibrary.validate(bytes, for: cue.slot)
                XCTAssertEqual(try AVAudioPlayer(data: bytes).numberOfChannels, 2)
            }
        }
        XCTAssertEqual(Cue.tick.slot, .hover)
        XCTAssertEqual(Cue.tock.slot, .hover)
    }

    func testImportCopiesContentAndKeepsSlotsIndependent() throws {
        try temporaryLibrary { root, library in
            let sample = root.appendingPathComponent("提示.wav")
            let data = Cue.open.wave(.synth)
            try data.write(to: sample)
            let clip = try library.store(sample, for: .open)
            XCTAssertEqual(clip.name, "提示.wav")
            try Cue.confirm.wave(.glass).write(to: sample)
            let confirmation = try library.store(sample, for: .confirm)
            try FileManager.default.removeItem(at: sample)
            let fresh = SoundLibrary(folder: library.folder)
            XCTAssertEqual(fresh.load(), [.open: clip, .confirm: confirmation])
            XCTAssertEqual(fresh.load()[.open]?.data, data)
            try fresh.reset(.open)
            XCTAssertEqual(library.load(), [.confirm: confirmation])
        }
    }

    func testDurationSizeAndBadContentRejectedBeforeReplacing() throws {
        let medium = repeatedWave(4)
        XCTAssertThrowsError(try SoundLibrary.validate(medium, for: .hover))
        try SoundLibrary.validate(medium, for: .open)
        XCTAssertThrowsError(try SoundLibrary.validate(repeatedWave(12), for: .confirm))
        XCTAssertThrowsError(try SoundLibrary.validate(Data(count: SoundLibrary.byteLimit + 1), for: .cancel))
        try temporaryLibrary { root, library in
            let sample = root.appendingPathComponent("clip.wav")
            try Cue.tick.wave(.glass).write(to: sample)
            let valid = try library.store(sample, for: .hover)
            try Data("Not audio".utf8).write(to: sample)
            XCTAssertThrowsError(try library.store(sample, for: .hover))
            XCTAssertEqual(library.load()[.hover], valid)
        }
    }

    func testAudioSettingsNotIncludedInPortableProfile() throws {
        var config = Configuration()
        config.look.theme = .glass
        config.theme = .synth
        config.look.customRGB = 0xff087a
        let json = String(decoding: try ProfileArchive.encode(config.profiles[0]), as: UTF8.self)
        for name in ["appearance", "customRGB", "synth", "customSounds"] {
            XCTAssertFalse(json.contains(name))
        }
    }
}
