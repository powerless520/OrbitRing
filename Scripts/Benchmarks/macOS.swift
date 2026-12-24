import AppKit
import SwiftUI

// Compile instead of Application.swift. Do not start the frontmost-app monitor,
// register global events, or use the user's stored profiles.
@main
@MainActor
struct Baseline {
    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    static func main() {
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
