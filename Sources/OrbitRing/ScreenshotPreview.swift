import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum CaptureFeedback {
    case notice(String)
    case process(CGImage, CaptureCommand)
    case recent
    // Only a deferred copy needs to keep the original bytes after the temporary
    // file is removed. An explicit retry does not have to re-encode the image.
    case preview(CGImage, String, retryPNG: Data?)

    // Encode immutable pixels with ImageIO away from AppKit. Plain captures already have PNG data.
    static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    @MainActor static func save(_ image: CGImage) async throws -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图.png"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try await Task.detached(priority: .userInitiated) {
            try encodePNG(image).write(to: url, options: .atomic)
        }.value
        return url
    }

    @MainActor static func copyPNG(_ data: Data, board: NSPasteboard = .general) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { return false }
        board.clearContents()
        return board.writeObjects([item])
    }
}

/// Reserve the clipboard at the click, before queuing any work. Only the most
/// recent explicit copy in this session may commit after the PNG is encoded.
@MainActor
final class ScreenshotCopies {
    private var revision: UInt = 0

    func invalidate() { revision &+= 1 }

    func prepare(_ image: CGImage, board: NSPasteboard = .general) -> @MainActor () async -> Bool {
        invalidate()
        let request = revision
        let previous = board.changeCount
        return { [self] in
            guard !Task.isCancelled, revision == request, previous == board.changeCount else { return false }
            let data = await Task.detached(priority: .userInitiated) { try? CaptureFeedback.encodePNG(image) }.value
            guard !Task.isCancelled, revision == request, previous == board.changeCount, let data else { return false }
            invalidate()
            return CaptureFeedback.copyPNG(data, board: board)
        }
    }
}

private final class PreviewHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Display pixels only. The editor, clipboard, pins and recognition keep the original.
struct ScreenshotPreviewSize {
    private let width: Int
    private let height: Int
    static let thumbnail = Self(width: 800, height: 256)
    static let text = Self(width: 1280, height: 320)

    func fits(_ image: CGImage) -> Bool { image.width <= width && image.height <= height }

    // Run away from the main actor, in the caller's cancellable task.
    func render(_ image: CGImage) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if fits(image) { return image }
        let scale = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Task.isCancelled ? nil : context.makeImage() ?? image
    }
}

/// Each card or history entry owns its thumbnail for as long as it is visible.
struct ScreenshotThumbnail: View {
    let image: CGImage
    @State private var thumbnail: CGImage?

    var body: some View {
        if let pixels = ScreenshotPreviewSize.thumbnail.fits(image) ? image : thumbnail {
            Image(decorative: pixels, scale: 1).resizable().scaledToFit()
        } else {
            Color.clear.task {
                let result = await ScreenshotPreviewSize.thumbnail.render(image)
                if !Task.isCancelled { thumbnail = result }
            }
        }
    }
}

/// The thumbnail never becomes key. Only an explicit click opens a document window.
@MainActor
final class ScreenshotPreview: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let copies = ScreenshotCopies()
    private var timeout: DispatchWorkItem?
    private var documents: [NSWindow] = []
    private var recognitions: [ObjectIdentifier: ScreenshotRecognition] = [:]
    let history = ScreenshotHistory()
    static let timeoutKey = "orbit.screenshot.previewSeconds"
    static let durations = [4, 8, 15, 30]

    static func previewSeconds(in defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: timeoutKey)
        return durations.contains(value) ? value : 8
    }
    private weak var recentWindow: NSWindow?
    var translate: ((String) -> Void)?
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
    }
    private let guide = WindowGuide()

    func dismiss() {
        timeout?.cancel()
        timeout = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        guide.hide()
    }

    func interruptPending() {
        copies.invalidate()
        dismiss()
        // A reader that already displayed its result can contain unsaved edits.
        for window in documents where recognitions[ObjectIdentifier(window)]?.pending == true {
            window.close()
        }
    }

    private func scheduleDismissal() {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Self.previewSeconds()), execute: work)
    }

    func present(_ image: CGImage, status: String, retryPNG: Data?) {
        dismiss()
        let success = retryPNG == nil
        if success { history.remember(image) }
        guard let screen else { return }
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
        let retry: (() -> Void)? = retryPNG.map { bytes in
            { [weak self, weak panel] in
                guard let self, let panel, self.panel === panel else { return }
                guard CaptureFeedback.copyPNG(bytes) else {
                    self.guide.notice("复制失败，请稍后重试")
                    return
                }
                self.history.remember(image)
                self.dismiss()
                self.guide.notice("已复制图片，按 ⌘V 粘贴")
            }
        }
        let card = ScreenshotCard(image: image, status: status, retry: retry, edit: { [weak self] in
            self?.dismiss()
            self?.edit(image)
        }, pin: { [weak self] in
            self?.dismiss()
            self?.pin(image)
        }, recognize: { [weak self] in
            self?.dismiss()
            self?.recognize(image)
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

    func process(_ image: CGImage, command: CaptureCommand) {
        switch command {
        case .pin: pin(image)
        case .edit: edit(image)
        case .recognize, .translate: recognize(image, translateImmediately: command == .translate)
        case .saveAs:
            NSApp.activate(ignoringOtherApps: true)
            Task {
                do {
                    if let url = try await CaptureFeedback.save(image) { guide.notice("已保存 · " + url.lastPathComponent) }
                } catch {
                    guide.notice("保存失败，已打开标注窗口，可重新保存")
                    edit(image)
                }
            }
        case .recent, .copy: break // Handled by ActionRunner before image processing.
        }
    }

    private func pin(_ image: CGImage) {
        guard let screen else { return }
        let panel = ScreenshotPin(image: image, screen: screen, copies: copies)
        track(panel)
        panel.orderFrontRegardless()
    }

    func track(_ window: NSWindow, recognition: ScreenshotRecognition? = nil) {
        window.isReleasedWhenClosed = false
        window.delegate = self
        documents.append(window)
        if let recognition { recognitions[ObjectIdentifier(window)] = recognition }
    }

    private func document(_ title: String, width: CGFloat, height: CGFloat) -> NSWindow {
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let size = CGSize(width: min(width, area.width * 0.95), height: min(height, area.height * 0.88))
        let rect = CGRect(x: area.midX - size.width/2, y: area.midY - size.height/2,
                          width: size.width, height: size.height)
        let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.contentMinSize = CGSize(width: min(620, size.width), height: min(380, size.height))
        return window
    }

    private func show<V: View>(_ content: V, in window: NSWindow, recognition: ScreenshotRecognition? = nil) {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        window.contentView = host
        track(window, recognition: recognition)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish(_ window: NSWindow?, previous: NSRunningApplication?, message: String) {
        window?.close()
        if previous?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous?.activate(options: [])
        }
        guide.notice(message)
    }

    private func edit(_ image: CGImage) {
        let previous = NSWorkspace.shared.frontmostApplication
        let window = document("截图标注", width: 960, height: 700)
        let editor = ScreenshotEditor(image: image, copies: copies, pin: { [weak self] in self?.pin($0) },
                                      recognize: { [weak self] in self?.recognize($0) }) { [weak self, weak window] in
            self?.finish(window, previous: previous, message: "已复制标注图片，按 ⌘V 粘贴")
        }
        show(editor, in: window)
    }

    private func recognize(_ image: CGImage, translateImmediately: Bool = false) {
        let recognition = ScreenshotRecognition(image)
        let previous = NSWorkspace.shared.frontmostApplication
        let window = document(translateImmediately ? "截图翻译" : "截图识字", width: 640, height: 510)
        let reader = ScreenshotText(recognition: recognition,
                                    close: { [weak window] in window?.close() }, translateImmediately: translateImmediately,
                                    translate: { [weak self, weak window] text in
            guard let window, window.isVisible else { return }
            window.close()
            self?.translate?(text)
        }, copied: { [weak self, weak window] in
            self?.finish(window, previous: previous, message: "已复制识别文字，按 ⌘V 粘贴")
        })
        show(reader, in: window, recognition: recognition)
    }

    func showRecent() {
        if let recentWindow {
            NSApp.activate(ignoringOtherApps: true)
            recentWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = document("最近截图", width: 720, height: 500)
        recentWindow = window
        let content = RecentScreenshots(history: history, open: { [weak self] in self?.edit($0) },
                                        pin: { [weak self] in self?.pin($0) })
        show(content, in: window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        recognitions.removeValue(forKey: ObjectIdentifier(window))?.cancel()
        if window === recentWindow { recentWindow = nil }
        documents.removeAll { $0 === window }
    }
}

private struct ScreenshotCard: View {
    let image: CGImage
    let status: String
    let retry: (() -> Void)?
    let edit: () -> Void
    let pin: () -> Void
    let recognize: () -> Void
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 8) {
                Button(action: edit) {
                    ScreenshotThumbnail(image: image)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("打开截图标注")
                HStack {
                    Image(systemName: retry == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(retry == nil ? Color.green : Color.orange)
                    Text(status).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 2)
                    if let retry {
                        Button("复制图片", action: retry).buttonStyle(.link)
                            .help("用这张截图替换当前剪贴板内容")
                    }
                }
                HStack {
                    Button(action: pin) { Label("贴图", systemImage: "pin") }
                    Button(action: recognize) { Label("识字", systemImage: "text.viewfinder") }
                    Spacer()
                    Button(action: edit) { Label("标注", systemImage: "pencil.tip") }
                        .buttonStyle(.borderedProminent)
                }.controlSize(.small)
            }.padding(11)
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
