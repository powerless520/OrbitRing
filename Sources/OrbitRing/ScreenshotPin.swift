import AppKit

/// An image-only floating panel. Moving or zooming it never activates Vekori.
@MainActor final class ScreenshotPin: NSPanel {
    private let source: CGImage
    private let copies: ScreenshotCopies
    private let originalSize: CGSize
    private var zoom: CGFloat = 1
    private let controls = NSVisualEffectView()
    private let guide = WindowGuide()
    private var copyTask: Task<Void, Never>?

    init(image: CGImage, screen: NSScreen, copies: ScreenshotCopies) {
        source = image
        self.copies = copies
        let scale = screen.backingScaleFactor
        originalSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "Vekori 贴图"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = true
        level = .floating
        backgroundColor = .windowBackgroundColor
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let picture = PinImageView()
        picture.image = NSImage(cgImage: image, size: originalSize)
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.toolTip = "拖动移动 · 滚动或捏合缩放 · 双击关闭"
        picture.controls = controls
        contentView = picture
        let stack = NSStackView()
        stack.spacing = 3
        let buttons: [(String, String, Selector)] = [
            ("minus.magnifyingglass", "缩小", #selector(shrink)),
            ("plus.magnifyingglass", "放大", #selector(enlarge)),
            ("doc.on.doc", "复制原尺寸图片", #selector(copyPin)),
            ("xmark", "关闭贴图", #selector(closePin))
        ]
        for (symbol, label, selector) in buttons {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(),
                                  target: self, action: selector)
            button.isBordered = false
            button.toolTip = label
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            stack.addArrangedSubview(button)
        }
        controls.material = .hudWindow
        controls.blendingMode = .withinWindow
        controls.state = .active
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 9
        controls.isHidden = true
        picture.addSubview(controls)
        controls.addSubview(stack)
        controls.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: picture.topAnchor, constant: 5),
            controls.trailingAnchor.constraint(equalTo: picture.trailingAnchor, constant: -5),
            controls.widthAnchor.constraint(equalToConstant: 132),
            controls.heightAnchor.constraint(equalToConstant: 30),
            stack.centerXAnchor.constraint(equalTo: controls.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: controls.centerYAnchor)
        ])
        resize(factor: 1, screen: screen, center: NSEvent.mouseLocation)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private func resize(factor: CGFloat, screen: NSScreen, center: CGPoint) {
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let limit = min(area.width / originalSize.width, area.height / originalSize.height)
        let minimum = min(1, 80 / max(originalSize.width, originalSize.height))
        zoom = min(limit, min(8, max(minimum, zoom * factor)))
        let width = max(144, (originalSize.width * zoom).rounded())
        let height = max(40, (originalSize.height * zoom).rounded())
        let rect = CGRect(x: max(area.minX, min(center.x - width/2, area.maxX - width)),
                          y: max(area.minY, min(center.y - height/2, area.maxY - height)),
                          width: width, height: height)
        setFrame(rect, display: true)
    }

    func zoomBy(_ factor: CGFloat) {
        guard let screen = screen ?? NSScreen.main else { return }
        resize(factor: factor, screen: screen, center: CGPoint(x: frame.midX, y: frame.midY))
    }

    @objc private func shrink() { zoomBy(0.8) }
    @objc private func enlarge() { zoomBy(1.25) }
    @objc private func closePin() { close() }
    @objc private func copyPin() {
        guard copyTask == nil else { return }
        let copy = copies.prepare(source)
        copyTask = Task {
            defer { copyTask = nil }
            let copied = await copy()
            if isVisible { guide.notice(copied ? "贴图已复制" : "未复制，请重试") }
        }
    }

    override func close() {
        copyTask?.cancel()
        super.close()
    }
}

private final class PinImageView: NSImageView {
    weak var controls: NSView?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { controls?.isHidden = false }
    override func mouseExited(with event: NSEvent) { controls?.isHidden = true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.close() }
        else { window?.performDrag(with: event) }
    }
    override func magnify(with event: NSEvent) {
        (window as? ScreenshotPin)?.zoomBy(1 + event.magnification)
    }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
        let rate: CGFloat = event.hasPreciseScrollingDeltas ? 0.009 : 0.1
        (window as? ScreenshotPin)?.zoomBy(exp(max(-0.25, min(0.25, event.scrollingDeltaY * rate))))
    }
}
