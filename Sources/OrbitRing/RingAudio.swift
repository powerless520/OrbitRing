import AVFoundation

enum SoundTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case glass, tactile, synth

    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: return "清透玻璃"
        case .tactile: return "轻机械"
        case .synth: return "电子脉冲"
        }
    }
}

@MainActor
final class RingAudio: ObservableObject {
    private let library: SoundLibrary
    @Published private(set) var custom: [SoundSlot: CustomClip]
    init(library: SoundLibrary = SoundLibrary(), loadFiles: Bool = true) {
        self.library = library
        custom = loadFiles ? library.load() : [:]
    }

    func replace(_ slot: SoundSlot, from url: URL) throws {
        let clip = try library.store(url, for: slot)
        custom[slot] = clip
    }

    func restore(_ slot: SoundSlot) throws {
        try library.reset(slot)
        custom[slot] = nil
    }
    var theme: SoundTheme = .glass
    var volume: Double = 0.45 { didSet { if oldValue != volume { update() } } }
    var isEnabled = true { didSet { if oldValue != isEnabled { update() } } }

    private let playback = Playback()
    private var lastHover = -Double.infinity

    func open() {
        lastHover = -.infinity
        update(.open)
    }

    func hover(_ index: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHover >= 0.055 else { return }
        lastHover = now
        update(index.isMultiple(of: 2) ? .tick : .tock)
    }

    func confirm() { update(.confirm) }
    func cancel() { update(.cancel) }
    func preview() {
        guard isEnabled else { return }
        playback.update(gain: Float(min(1, max(0, volume))), theme: theme, cue: .confirm, clip: nil)
    }
    func preview(_ slot: SoundSlot) {
        switch slot {
        case .open: open()
        case .hover: update(.tick)
        case .confirm: confirm()
        case .cancel: cancel()
        }
    }

    private func update(_ cue: Cue? = nil) {
        let gain = isEnabled && volume.isFinite ? min(1, max(0, volume)) : 0
        if gain == 0 && cue != nil { return }
        playback.update(gain: Float(gain), theme: theme, cue: cue, clip: cue.flatMap { custom[$0.slot]?.data })
    }
}

// Only synthesize cues the user actually plays. A custom clip bypasses this cache.
struct CueCache {
    private var theme: SoundTheme?
    private(set) var buffers: [Cue: Data] = [:]

    mutating func data(for cue: Cue, theme: SoundTheme) -> Data {
        if self.theme != theme {
            buffers.removeAll()
            self.theme = theme
        }
        if let data = buffers[cue] { return data }
        let data = cue.wave(theme)
        buffers[cue] = data
        return data
    }
}

// Both synthesizing and opening an audio device can otherwise stall the event tap.
// Only the serial queue accesses the cache and the short-lived players.
private final class Playback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "OrbitRing.audio", qos: .userInitiated)
    private var cache = CueCache()
    private var players: [AVAudioPlayer] = []
    private weak var lastHover: AVAudioPlayer?

    func update(gain: Float, theme: SoundTheme, cue: Cue?, clip: Data?) {
        queue.async { [self] in
            guard gain > 0 else {
                players.forEach { $0.stop() }
                players.removeAll()
                cache = CueCache()
                return
            }
            players.forEach { $0.volume = gain }
            guard let cue else { return }
            let data = clip ?? cache.data(for: cue, theme: theme)
            guard let player = try? AVAudioPlayer(data: data) else { return }
            if clip != nil || cue.slot != .hover {
                lastHover?.stop()
            }
            if cue.slot == .hover { lastHover = player }
            players.removeAll { !$0.isPlaying }
            if players.count >= 4 { players.removeFirst().stop() }
            player.volume = gain
            guard player.play() else { return }
            players.append(player)
            queue.asyncAfter(deadline: .now() + player.duration + 0.2) { [weak self] in
                self?.players.removeAll { !$0.isPlaying }
            }
        }
    }
}

enum Cue: CaseIterable, Sendable {
    case open, tick, tock, confirm, cancel

    var slot: SoundSlot {
        switch self {
        case .open: return .open
        case .tick, .tock: return .hover
        case .confirm: return .confirm
        case .cancel: return .cancel
        }
    }

    func wave(_ theme: SoundTheme) -> Data {
        let rate = 44_100
        let glass = theme == .glass
        let duration: Double
        switch self {
        case .open: duration = 0.155
        case .tick, .tock: duration = 0.072
        case .confirm: duration = 0.205
        case .cancel: duration = 0.125
        }

        var mono = [Double](repeating: 0, count: Int(duration * Double(rate)))
        func strike(_ offset: Double, _ frequency: Double, _ gain: Double, _ decay: Double) {
            let start = Int(offset * Double(rate))
            let pitch = theme == .synth ? frequency * 0.74 : (glass ? frequency : frequency * 0.51)
            let tail = theme == .synth ? decay * 0.8 : (glass ? decay : decay * 0.49)
            let attack = theme == .tactile ? 0.00055 : 0.0024
            var noise: UInt32 = 73
            for i in start..<mono.count {
                let t = Double(i - start) / Double(rate)
                let phase = 2 * Double.pi * pitch * t
                let envelope = min(1, t / attack) * exp(-t / tail)
                let sample: Double
                if theme == .synth {
                    let sweep = (self == .cancel ? 1.0 : -1.0) * 2.7 * (1 - exp(-t / 0.009))
                    let pulse = 0.83 + 0.17 * cos(2 * Double.pi * t * 38)
                    sample = pulse * (sin(phase + sweep) + 0.24 * sin(2 * (phase + sweep)))
                } else if glass {
                    // Slightly inharmonic, fast-decaying upper partials.
                    let sheen = 0.21 * sin(phase * 2.76) + 0.09 * sin(phase * 4.13)
                    sample = sin(phase) + sheen * exp(-t / 0.009)
                } else {
                    // A small pitch drop and a brief, repeatable contact transient.
                    noise = 1_664_525 &* noise &+ 1_013_904_223
                    let click = Double(noise) / Double(UInt32.max) - 0.5
                    let body = sin(phase + 1.4 * (1 - exp(-t / 0.003)))
                    sample = body + 0.35 * sin(phase * 3.12) + click * exp(-t / 0.002)
                }
                mono[i] += gain * envelope * sample
            }
        }

        switch self {
        case .open:
            strike(0, 523.25, 0.21, 0.027)
            strike(0.027, 784, 0.14, 0.029)
        case .tick, .tock:
            strike(0, self == .tick ? 880 : 784, 0.135, 0.009)
        case .confirm:
            strike(0, 659.25, 0.23, 0.033)
            strike(0.046, 1046.5, 0.18, 0.035)
        case .cancel:
            strike(0, 392, 0.15, 0.02)
            strike(0.023, 261.63, 0.10, 0.02)
        }

        // Two quiet early reflections give the sound width. Fade both tails to zero.
        var pcm = [Int16]()
        pcm.reserveCapacity(mono.count * 2)
        let left = Int(0.013 * Double(rate))
        let right = Int(0.019 * Double(rate))
        for i in mono.indices {
            let scale = 32_767 * min(1, Double(mono.count - i - 1) / 260)
            let l = mono[i] + (i >= left ? 0.12 * mono[i - left] : 0)
            let r = mono[i] + (i >= right ? 0.10 * mono[i - right] : 0)
            pcm.append(Int16(clamping: Int(l * scale)).littleEndian)
            pcm.append(Int16(clamping: Int(r * scale)).littleEndian)
        }

        // RIFF/WAVE, stereo signed 16-bit PCM. No audio files on disk.
        let bytes = UInt32(pcm.count * 2)
        var data = Data()
        func field<T: FixedWidthInteger>(_ n: T) {
            withUnsafeBytes(of: n.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        field(36 + bytes)
        data.append(contentsOf: "WAVEfmt ".utf8)
        field(UInt32(16))
        field(UInt16(1))
        field(UInt16(2))
        field(UInt32(rate))
        field(UInt32(rate * 4))
        field(UInt16(4))
        field(UInt16(16))
        data.append(contentsOf: "data".utf8)
        field(bytes)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
