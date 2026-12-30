import AppKit
import SwiftUI

// Standalone, opt-in test for an already running copy of Vekori. No event tap,
// simulated keyboard input, screen capture, window titles or persistent data.
private final class TestWindow: NSWindow {
    var optionChanged: ((Bool, TimeInterval) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow, event.type == .flagsChanged {
            optionChanged?(event.modifierFlags.contains(.option), event.timestamp)
        }
        super.sendEvent(event)
    }
}

@MainActor private final class Measurement: ObservableObject {
    @Published var status = "等待按下 Option"
    @Published private(set) var samples: [Double] = []
    private var pressed = false
    private var timer: Timer?
    private let bundleID = "com.cyrusidea.OrbitRing"

    static func matches(_ row: [String: Any], pid: pid_t) -> Bool {
        guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
              (row[kCGWindowLayer as String] as? NSNumber)?.intValue == NSWindow.Level.popUpMenu.rawValue,
              let bounds = row[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
        return rect.width >= 200 && abs(rect.width - rect.height) < 2
    }

    private func visible(_ pid: pid_t) -> Bool? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return list.contains { Self.matches($0, pid: pid) }
    }

    func cancel() {
        if timer != nil { status = "本次未检测到轮盘，松开后请重新长按" }
        timer?.invalidate()
        timer = nil
        pressed = false
    }

    func clear() {
        cancel()
        samples.removeAll()
        status = "等待按下 Option"
    }

    func optionChanged(_ down: Bool, at start: TimeInterval) {
        guard down != pressed else { return }
        guard down else { cancel(); return }
        pressed = true
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard apps.count == 1, let app = apps.first else {
            status = "请只运行一份 Vekori，再回到这里测试"
            return
        }
        let pid = app.processIdentifier
        let now = ProcessInfo.processInfo.systemUptime
        guard (0...1).contains(now - start), visible(pid) == false else {
            status = "窗口或事件时间不可用，请松开后再试"
            return
        }
        status = "保持按住，看到轮盘后松开"
        var previous = now
        let next = Timer(timeInterval: 0.008, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.timer === timer, NSApp.keyWindow is TestWindow else {
                    timer.invalidate()
                    return
                }
                let found = self.visible(pid)
                let end = ProcessInfo.processInfo.systemUptime
                if found == true, end - start <= 1.5 {
                    if self.samples.count == 256 { self.samples.removeFirst() }
                    self.samples.append((end - start) * 1000)
                    self.status = String(format: "上次 %.1f ms  ·  末次采样间隔 %.1f ms",
                                         (end - start) * 1000, (end - previous) * 1000)
                } else if found == nil || end - start > 1.5 {
                    self.status = "未发现轮盘，请检查 Vekori 是否正在监听 Option"
                } else {
                    previous = end
                    return
                }
                timer.invalidate()
                self.timer = nil
            }
        }
        next.fireDate = Date(timeIntervalSinceNow: 0.06)
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    func percentile(_ p: Int) -> String {
        guard !samples.isEmpty else { return "—" }
        return String(format: "%.1f", samples.sorted()[(samples.count * p + 99) / 100 - 1])
    }
}

private struct TestView: View {
    @ObservedObject var test: Measurement
    var body: some View {
        VStack(spacing: 15) {
            Label("Option 唤起测速", systemImage: "stopwatch").font(.title2.bold())
            Text("让此窗口保持在前台。把鼠标停在屏幕中央，单独按住 ⌥ Option，看到轮盘后原地松开。移动鼠标可能会选中并执行动作。")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 32) {
                metric("有效次数", String(test.samples.count))
                metric("P50 · 毫秒", test.percentile(50))
                metric("P95 · 毫秒", test.percentile(95))
            }.padding(.vertical, 8)
            Text(test.status).foregroundStyle(.secondary).monospacedDigit()
            Divider()
            Text("从本窗口收到的按键事件时间戳计到系统首次列出轮盘窗口，包含长按和采样等待。建议测 20 次以上。只在内存中保留最近 256 次结果。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("清空", action: test.clear)
                Spacer()
                Button("结束测试") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
            }
        }.padding(24).frame(width: 482)
            .background(Color(nsColor: .windowBackgroundColor))
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title.monospacedDigit().bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }.frame(minWidth: 80)
    }
}

@main @MainActor private final class OptionLatency: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let test = Measurement()
    private var window: TestWindow?

    static func main() {
        let delegate = OptionLatency()
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let host = NSHostingView(rootView: TestView(test: test))
        let win = TestWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "Vekori · 本机测试"
        win.contentView = host
        win.delegate = self
        win.optionChanged = test.optionChanged
        window = win
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func windowDidResignKey(_ notification: Notification) { test.cancel() }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}
