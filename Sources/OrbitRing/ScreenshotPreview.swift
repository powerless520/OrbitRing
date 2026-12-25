import AppKit
import SwiftUI

enum CaptureFeedback {
    case notice(String)
    case preview(CGImage, String, Bool)

    @MainActor static func copyPNG(_ data: Data) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        return board.writeObjects([item])
    }
}

private final class PreviewHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The thumbnail never becomes key. Only an explicit click opens a document window.
@MainActor
final class ScreenshotPreview: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var timeout: DispatchWorkItem?
    private var editors: [NSWindow] = []
    private let guide = WindowGuide()

    func dismiss() {
        timeout?.cancel()
        timeout = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        guide.hide()
    }

    private func scheduleDismissal() {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func present(_ image: CGImage, status: String, success: Bool) {
        dismiss()
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        let frame = CGRect(x: area.maxX - 292, y: area.minY + 20, width: 272, height: 204)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let card = ScreenshotCard(image: image, status: status, success: success, edit: { [weak self] in
            self?.dismiss()
            self?.edit(image, in: area)
        }, dismiss: { [weak self] in self?.dismiss() })
        .frame(width: frame.width, height: frame.height)
        .onHover { [weak self] inside in
            if inside { self?.timeout?.cancel() }
            else if success { self?.scheduleDismissal() }
        }
        let host = PreviewHost(rootView: card)
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(frame, display: false)
        self.panel = panel
        panel.orderFrontRegardless()
        if success { scheduleDismissal() }
    }

    private func edit(_ image: CGImage, in area: CGRect) {
        let previous = NSWorkspace.shared.frontmostApplication
        let size = CGSize(width: min(960, area.width * 0.9), height: min(700, area.height * 0.88))
        let rect = CGRect(x: area.midX - size.width/2, y: area.midY - size.height/2,
                          width: size.width, height: size.height)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.title = "截图标注 · \(image.width) × \(image.height)"
        window.contentMinSize = CGSize(width: min(620, size.width), height: 320)
        let editor = ScreenshotEditor(image: image) { [weak self, weak window] in
            window?.close()
            if previous?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previous?.activate(options: [])
            }
            self?.guide.notice("已复制标注图片，按 ⌘V 粘贴")
        }
        let host = NSHostingView(rootView: editor)
        host.sizingOptions = []
        window.contentView = host
        editors.append(window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        editors.removeAll { $0 === window }
    }
}

private struct ScreenshotCard: View {
    let image: CGImage
    let status: String
    let success: Bool
    let edit: () -> Void
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: edit) {
                VStack(spacing: 10) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 9))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    HStack {
                        Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(success ? Color.green : Color.orange)
                        Text(status).font(.callout.weight(.medium))
                        Spacer()
                        Label("标注", systemImage: "pencil.tip").font(.callout.bold())
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .foregroundStyle(.white).background(Color.accentColor, in: Capsule())
                    }
                }
                .padding(11).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("\(status)，点击标注")
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .frame(width: 24, height: 24).foregroundStyle(.white)
                    .background(.black.opacity(0.7), in: Circle())
            }
            .buttonStyle(.plain).help("关闭预览").padding(15)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.3), lineWidth: 1).allowsHitTesting(false))
    }
}
