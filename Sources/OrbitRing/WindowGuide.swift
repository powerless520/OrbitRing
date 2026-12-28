import AppKit
import SwiftUI

private final class GuidePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    }
}

@MainActor
final class WindowGuide {
    static let previewKey = "orbit.window.preview"
    static func shouldPreview(demo: Bool, defaults: UserDefaults = .standard) -> Bool {
        demo || (defaults.object(forKey: previewKey) as? Bool ?? true)
    }

    private lazy var panel = GuidePanel()
    private var visible = false
    private var scheduled: DispatchWorkItem?

    func hide() {
        scheduled?.cancel()
        scheduled = nil
        guard visible else { return }
        visible = false
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func show(_ placement: WindowPlacement, plan: WindowPlan, config: Configuration, demo: Bool) {
        guard Self.shouldPreview(demo: demo) else {
            hide()
            return
        }
        if placement.changesState {
            let pin = plan.studio.map { $0.pinned ? "取消置顶 OrbitRing" : "置顶 OrbitRing" }
            let label = placement == .minimize ? "最小化到 Dock" : (pin ?? "切换窗口置顶（需应用支持）")
            notice((demo ? "试用 · " : "松开") + label, temporary: false)
            return
        }
        do {
            let frame = try plan.previewFrame(placement)
            let label = (demo ? "试用 · " : "") + placement.title
            let detail = String(format: "%.0f × %.0f pt", frame.width, frame.height)
            let view = LayoutOutline(label: label, detail: detail, accent: config.palette.1)
            display(view, in: frame)
        } catch {
            notice((error as? LayoutIssue ?? .failed).message, temporary: false)
        }
    }

    func notice(_ message: String, temporary: Bool = true) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        let width = min(450, area.width - 24)
        let frame = CGRect(x: area.midX - width/2, y: area.maxY - 78, width: width, height: 55)
        let banner = Text(message).font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(Color.ink.opacity(0.94), in: Capsule())
        display(banner, in: frame)
        if temporary {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            scheduled = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.1, execute: work)
        }
    }

    private func display<V: View>(_ body: V, in frame: CGRect) {
        scheduled?.cancel()
        scheduled = nil
        let view = NSHostingView(rootView: body.frame(width: frame.width, height: frame.height))
        view.sizingOptions = []
        panel.contentView = view
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        visible = true
    }
}

struct LayoutOutline: View {
    let label: String
    let detail: String
    let accent: Color

    var body: some View {
        let area = RoundedRectangle(cornerRadius: 14)
        area.fill(accent.opacity(0.15))
            .overlay(area.stroke(.white.opacity(0.8), lineWidth: 5))
            .overlay(area.stroke(accent, lineWidth: 3))
            .overlay(alignment: .top) {
                HStack(spacing: 10) {
                    Image(systemName: "macwindow")
                    Text(label).fontWeight(.semibold)
                    Text(detail).monospacedDigit().foregroundStyle(Color.white.opacity(0.78))
                }
                .foregroundStyle(.white).font(.system(size: 13))
                .padding(.horizontal, 15).padding(.vertical, 9)
                .background(Color.ink.opacity(0.94), in: Capsule()).padding(.top, 15)
            }
            .padding(5)
    }
}
