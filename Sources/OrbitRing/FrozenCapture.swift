import AppKit
import ScreenCaptureKit

enum CaptureOptions {
    static let system = "orbit.capture.system"
    static let single = "orbit.capture.singleDisplay"
    static let cursor = "orbit.capture.cursor"
    static let delay = "orbit.capture.delay"
    static let shortcut = "orbit.capture.shortcut"
    static let delays = [0, 3, 5, 10]

    static func pixelRect(_ selection: CGRect, in bounds: CGRect, width: Int, height: Int) -> CGRect? {
        let box = selection.standardized.intersection(bounds)
        guard box.width > 0, box.height > 0, width > 0, height > 0 else { return nil }
        let sx = CGFloat(width) / bounds.width, sy = CGFloat(height) / bounds.height
        // The selection view is flipped, like CGImage's top-left pixel coordinates.
        let pixels = CGRect(x: (box.minX - bounds.minX) * sx, y: (box.minY - bounds.minY) * sy,
                            width: box.width * sx, height: box.height * sy).integral
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        return pixels.width >= 3 && pixels.height >= 3 ? pixels : nil
    }

    static func copyRegion(_ image: CGImage, _ rect: CGRect) -> CGImage? {
        // CGImage.cropping retains the entire desktop. Detach before preview, history or OCR.
        guard let part = image.cropping(to: rect),
              let context = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8,
                    bytesPerRow: 0, space: part.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(part, in: CGRect(origin: .zero, size: rect.size))
        return context.makeImage()
    }
}

@MainActor
final class FrozenCapture: NSObject {
    private static var current: FrozenCapture?
    static var active: Bool { current != nil }
    static func interrupt() { current?.cancel() }
    private var panels = [NSPanel]()
    private var keyMonitor: Any?
    private var escapeCheck: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var completion: ((CGImage?, String?) -> Void)?
    private var selecting = false

    static func begin(_ completion: @escaping (CGImage?, String?) -> Void) {
        guard !active else { return }
        let session = FrozenCapture()
        current = session
        session.completion = completion
        session.start()
    }

    private func start() {
        let prefs = UserDefaults.standard
        let delay = prefs.integer(forKey: CaptureOptions.delay)
        let cursor = prefs.bool(forKey: CaptureOptions.cursor)
        let single = prefs.bool(forKey: CaptureOptions.single)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(interrupted(_:)),
            name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancel(); return nil }
            return self?.selecting == true ? nil : event
        }
        // During the delay the target app keeps focus. Check only Escape, without a global key listener.
        escapeCheck = Task { [weak self] in
            while !Task.isCancelled {
                if CGEventSource.keyState(.combinedSessionState, key: 53) { self?.cancel(); return }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        task = Task {
            do {
                if delay > 0 && CaptureOptions.delays.contains(delay) { try await Task.sleep(for: .seconds(delay)) }
                let screens = NSScreen.screens
                guard let focus = screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
                else { throw CocoaError(.fileReadUnknown) }
                let targets = single ? [focus] : screens
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                let frames = try await Self.frames(targets, content: content, cursor: cursor)
                try Task.checkCancellation()
                present(targets, frames: frames, focus: focus)
            } catch {
                finish(nil, "未能冻结屏幕，请检查屏幕录制权限或切换到系统截图")
            }
        }
    }

    private static func frames(_ screens: [NSScreen], content: SCShareableContent, cursor: Bool) async throws -> [CGImage] {
        try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
            for (i, screen) in screens.enumerated() {
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                      let display = content.displays.first(where: { $0.displayID == id })
                else { throw CocoaError(.fileReadUnknown) }
                let config = SCStreamConfiguration()
                let size = screen.convertRectToBacking(CGRect(origin: .zero, size: screen.frame.size)).size
                config.width = Int(size.width)
                config.height = Int(size.height)
                config.showsCursor = cursor
                config.pixelFormat = kCVPixelFormatType_32BGRA
                let filter = SCContentFilter(display: display, excludingWindows: [])
                group.addTask {
                    let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    return (i, frame)
                }
            }
            var results = [(Int, CGImage)]()
            for try await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func present(_ screens: [NSScreen], frames: [CGImage], focus: NSScreen) {
        selecting = true
        for (screen, image) in zip(screens, frames) {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.animationBehavior = .none
            panel.sharingType = .none
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.image = image
            view.complete = { [weak self] region in
                guard let self else { return }
                guard let region else { cancel(); return }
                finish(CaptureOptions.copyRegion(image, region), "无法裁剪截图")
            }
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panels.append(panel)
            panel.orderFrontRegardless()
            if screen == focus { panel.makeKey() }
        }
    }

    @objc private func interrupted(_ notification: Notification) { cancel() }
    private func cancel() { finish(nil, "截图已取消") }

    private func finish(_ image: CGImage?, _ message: String) {
        guard let callback = completion else { return }
        completion = nil
        task?.cancel()
        task = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        escapeCheck?.cancel()
        escapeCheck = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        panels.removeAll()
        Self.current = nil
        callback(image, image == nil ? message : nil)
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class SelectionView: NSView {
    var image: CGImage?
    var complete: ((CGRect?) -> Void)?
    private var anchor: CGPoint?
    private var selection = CGRect.zero
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: bounds)
        context.restoreGState()
        let mask = NSBezierPath(rect: bounds)
        mask.append(NSBezierPath(rect: selection))
        mask.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.32).setFill()
        mask.fill()
        if !selection.isEmpty {
            NSColor.white.setStroke()
            NSBezierPath(rect: selection).stroke()
        }
    }
    override func mouseDown(with event: NSEvent) { anchor = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: anchor.x, y: anchor.y, width: point.x - anchor.x,
                           height: point.y - anchor.y).standardized.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard anchor != nil, let image else { return }
        mouseDragged(with: event)
        complete?(CaptureOptions.pixelRect(selection, in: bounds, width: image.width, height: image.height))
    }
    override func rightMouseDown(with event: NSEvent) { complete?(nil) }
}
