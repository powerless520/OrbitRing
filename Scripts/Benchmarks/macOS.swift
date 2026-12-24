import AppKit
import SwiftUI

// Compile instead of Application.swift. Do not start the frontmost-app monitor,
// register global events, or use the user's stored profiles.
@main
@MainActor
struct Baseline {
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    // Same trace, advancing millisecond clock and digest as the Windows harness.
    private static func traceReplay() {
        let file = try! String(contentsOfFile: "Shared/Fixtures/benchmark.csv", encoding: .utf8)
        let samples = file.split(whereSeparator: \.isNewline).dropFirst().map { line -> (Double, CGPoint) in
            let fields = line.split(separator: ",").map { Double($0)! }
            return (fields[0], CGPoint(x: 700 + fields[1], y: 500 - fields[2]))
        }
        var items = RingAction.defaults
        items[0] = RingAction(kind: .group)
        var wheel = WheelGesture(items: items, size: 320, origin: CGPoint(x: 700, y: 500),
                                 frame: CGRect(x: 0, y: 0, width: 1400, height: 1000), preview: false)
        var offset = 0.0
        func replay(_ passes: Int) -> UInt32 {
            var sum: UInt32 = 0
            for _ in 0..<passes {
                for (ms, point) in samples {
                    wheel.track(point, time: (offset + ms) / 1000)
                    let a = wheel.aim
                    let state = ((a.root ?? -1) + 1) * 100 + ((a.branch ?? -1) + 1) * 10 + ((a.leaf ?? -1) + 1)
                    sum = sum &* 31 &+ UInt32(state)
                }
                offset += 1200
            }
            return sum
        }
        let digest = replay(1)
        _ = replay(200)
        var checksum: UInt32 = 0
        var times = [Double]()
        for _ in 0..<31 {
            let start = now
            checksum &+= replay(2000)
            times.append((now - start) * 1e9 / Double(samples.count * 2000))
        }
        precondition(digest == 166605165 && checksum == 1152260336)
        times.sort()
        let engine = GestureEngine.rust ? "rust" : "native"
        precondition(engine == ProcessInfo.processInfo.environment["ORBITRING_ENGINE"])
        print("\(engine),\(times[15]),\(times[29]),\(digest),\(checksum)")
    }

    static func main() {
        if CommandLine.arguments.contains("--trace") { traceReplay(); return }
        let start = now
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.main else { fatalError("A logged-in desktop is required") }
        let center = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
        let model = AppModel(config: Configuration(), persists: false)
        model.audio.isEnabled = false
        autoreleasepool {
            let editor = NSWindow(contentRect: CGRect(x: 0, y: 0, width: StudioView.width, height: StudioView.height),
                                  styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
            editor.isReleasedWhenClosed = false
            editor.contentView = NSHostingView(rootView: StudioView(model: model))
            editor.center()
            editor.orderFrontRegardless()
            editor.display()
            print("main_to_editor_display_ms=\((now - start) * 1000)")
            editor.close()
            editor.contentView = nil
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 2))
        let cpu = clock()
        let wall = now
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 15))
        let elapsed = now - wall
        let usage = Double(clock() - cpu) / Double(CLOCKS_PER_SEC) / elapsed
        print("idle_seconds=\(elapsed) cpu_one_core_pct=\(usage * 100)")
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "rss", "-p", String(ProcessInfo.processInfo.processIdentifier)]
        do { try ps.run() } catch { fatalError("Failed to measure RSS: \(error)") }
        ps.waitUntilExit()
        precondition(ps.terminationStatus == 0)

        let overlay = WheelOverlay(audio: model.audio)
        var samples: [Double] = []
        for iteration in 0...20 {
            autoreleasepool {
                let before = now
                overlay.present(at: center, config: model.config, items: model.config.actions, preview: false) {
                    precondition($0 == nil)
                }
                guard let window = app.windows.first(where: { $0.isVisible && $0.level == .popUpMenu && $0 is NSPanel })
                else { fatalError("Missing wheel") }
                window.display()
                let duration = (now - before) * 1000
                overlay.dismiss()
                if iteration == 0 { print("first_overlay_display_ms=\(duration)") }
                else { samples.append(duration) }
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        samples.sort()
        print("warm_overlay_display_ms n=20 p50=\(samples[9]) p95=\(samples[18])")
    }
}
