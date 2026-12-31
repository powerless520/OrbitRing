import SwiftUI
import Vision
import VisionKit

enum ScreenshotOCR {
    private static let languages = ["zh-Hans", "en-US", "zh-Hant"]
    private static let analyzer = ImageAnalyzer()
    private static let configuration: ImageAnalyzer.Configuration = {
        var config = ImageAnalyzer.Configuration([.text])
        let supported = ImageAnalyzer.supportedTextRecognitionLanguages
        config.locales = languages.filter { supported.contains($0) }
        return config
    }()
    private static let session = OCRSession()

    static func recognize(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        guard ImageAnalyzer.isSupported else {
            return try await scan(image, using: readVision)
        }
        if await session.preferVision() {
            let bands = try OCRTextBands.locate(in: image)
            // Whole-image Vision is vulnerable to slow, partial reads at this scale.
            // Give Live Text the full view before considering individual line bands.
            if bands.tinyRows {
                return try await recognize(image, liveText: readLiveText, vision: readVision, bands: bands)
            }
            let text = try await readPrepared(image)
            return try await recoverSmallText(image, transcript: text, bands: bands) { tile in
                if await session.preferVision() { return try await readPrepared(tile) }
                return try await readLiveText(tile)
            }
        }
        let text = try await recognize(image, liveText: readLiveText, vision: readVision)
        if !text.isEmpty && !Task.isCancelled { await session.recordSuccess() }
        return text
    }

    // A warm model may still stall on a different script or resolution. The
    // deadline also applies to rescue tiles. Do not wait for Vision to unwind.
    private static func readPrepared(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        let budget = image.width * image.height < 1_000_000 ? 150 : 450
        if let text = try await boundedVision(milliseconds: budget, operation: { try await readVision(image) }) {
            return text
        }
        await session.suspendVision()
        return try await readLiveText(image)
    }

    static func recognize(_ image: CGImage,
                          liveText: (CGImage) async throws -> String?,
                          vision: (CGImage) async throws -> String,
                          bands: OCRTextBands? = nil) async throws -> String {
        try Task.checkCancellation()
        let result: String?
        do {
            result = try await liveText(image)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            result = nil
        }
        try Task.checkCancellation()
        guard let result else { return try await scan(image, using: vision) }
        return try await recoverSmallText(image, transcript: result, bands: bands) { try await liveText($0) ?? "" }
    }

    private static func scan(_ image: CGImage, using read: (CGImage) async throws -> String) async throws -> String {
        try Task.checkCancellation()
        let text = try await read(image)
        return try await recoverSmallText(image, transcript: text, using: read)
    }

    static func recoverSmallText(_ image: CGImage, transcript: String,
                                 bands: OCRTextBands? = nil,
                                 using read: (CGImage) async throws -> String) async throws -> String {
        try Task.checkCancellation()
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Do not re-scan a normal selection or a narrow strip with a result.
        guard text.isEmpty || min(image.width, image.height) >= 2048 else { return text }
        let original = text.split(whereSeparator: \.isNewline)
        let layout = try bands ?? OCRTextBands.locate(in: image)
        if !text.isEmpty {
            guard layout.tinyRows, layout.regions.count > original.count else { return text }
        }
        var lines = [String]()
        for rect in layout.regions {
            try Task.checkCancellation()
            guard let tile = image.cropping(to: rect) else { continue }
            let part: String
            do {
                part = try await read(tile).trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                try Task.checkCancellation()
                if text.isEmpty || error is CancellationError { throw error }
                return text
            }
            try Task.checkCancellation()
            if part.isEmpty && !text.isEmpty { return text }
            if !part.isEmpty { lines.append(part) }
        }
        let recovered = lines.joined(separator: "\n")
        // Require every original line exactly once, in order, with unchanged
        // punctuation. Never append a competing transcript or guess at repeats.
        if !text.isEmpty {
            let known = Set(original)
            guard lines.count == layout.regions.count, known.count == original.count,
                  recovered.split(whereSeparator: \.isNewline).filter(known.contains) == original else { return text }
        }
        return recovered
    }

    static func boundedVision(milliseconds: Int, operation: @escaping @Sendable () async throws -> String) async throws -> String? {
        try Task.checkCancellation()
        let (stream, continuation) = AsyncStream<String>.makeStream()
        let worker = Task {
            defer { continuation.finish() }
            if let value = try? await operation() { continuation.yield(value) }
        }
        let timer = Task {
            try await Task.sleep(for: .milliseconds(milliseconds))
            continuation.finish()
        }
        defer { worker.cancel(); timer.cancel() }
        var iterator = stream.makeAsyncIterator()
        let result = await iterator.next()
        try Task.checkCancellation()
        return result
    }

    private static func readLiveText(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        let analysis = try await analyzer.analyze(image, orientation: .up, configuration: configuration)
        return analysis.transcript
    }

    fileprivate static func readVision(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        let supported = try request.supportedRecognitionLanguages()
        let preferred = languages.filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            try Task.checkCancellation()
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        } onCancel: {
            request.cancel()
        }
    }
}

// Only repeated, explicit OCR starts a single low-priority probe. No screenshot
// or recognized text is kept here, and ordinary captures never enter this path.
struct OCRRouting {
    private var lastUse: ContinuousClock.Instant?
    private var attempted = false
    private var retryAfter: ContinuousClock.Instant?
    var ready = false

    mutating func preferVision(now: ContinuousClock.Instant) -> Bool {
        guard ready, let lastUse, now - lastUse < .seconds(90),
              retryAfter.map({ now >= $0 }) ?? true else { return false }
        self.lastUse = now
        return true
    }

    mutating func suspendVision(now: ContinuousClock.Instant) {
        retryAfter = now + .seconds(90)
    }

    mutating func shouldPrepare(now: ContinuousClock.Instant, allowed: Bool) -> Bool {
        defer { lastUse = now }
        guard !attempted, allowed, let lastUse, now - lastUse < .seconds(90) else { return false }
        attempted = true
        return true
    }
}

private actor OCRSession {
    private var route = OCRRouting()

    func preferVision() -> Bool { route.preferVision(now: .now) }
    func suspendVision() { route.suspendVision(now: .now) }

    func recordSuccess() {
        let info = ProcessInfo.processInfo
        let allowed = !info.isLowPowerModeEnabled && info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
        guard !Task.isCancelled, route.shouldPrepare(now: .now, allowed: allowed) else { return }
        Task.detached(priority: .utility) {
            guard let test = Self.probeImage(), let result = try? await ScreenshotOCR.readVision(test),
                  !result.isEmpty else { return }
            await self.markReady()
        }
    }

    private func markReady() { route.ready = true }

    private static func probeImage() -> CGImage? {
        guard let c = CGContext(data: nil, width: 720, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 720, height: 180))
        let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
        // Exercise all configured languages, not only the Latin recognizer.
        for (index, line) in ["Vekori 文字识别 123.45", "Sample = value[0] + 1", "繁體中文測試"].enumerated() {
            c.textPosition = CGPoint(x: 20, y: 22 + index * 52)
            let text = NSAttributedString(string: line, attributes: [.font: font])
            CTLineDraw(CTLineCreateWithAttributedString(text), c)
        }
        return c.makeImage()
    }
}

// Created only when the user requests text, before constructing the window.
// Closing one document must never cancel a different window's analysis.
@MainActor
final class ScreenshotRecognition {
    let result: Task<String, Error>
    let preview: Task<CGImage?, Never>
    private(set) var cancelled = false
    private(set) var pending = true

    init(_ image: CGImage, recognize: @escaping @Sendable (CGImage) async throws -> String = {
        try await ScreenshotOCR.recognize($0)
    }) {
        result = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let value = try await recognize(image)
            try Task.checkCancellation()
            return value
        }
        preview = Task.detached(priority: .userInitiated) { await ScreenshotPreviewSize.text.render(image) }
    }

    func cancel() {
        cancelled = true
        pending = false
        result.cancel()
        preview.cancel()
    }

    // Completion on the worker does not count until the UI accepts it.
    func acceptResult() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}

struct ScreenshotText: View {
    let recognition: ScreenshotRecognition
    @State private var preview: CGImage?
    let close: () -> Void
    let translateImmediately: Bool
    let translate: (String) -> Void
    let copied: () -> Void
    @State private var loading = true
    @State private var slow = false
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack {
                if let preview { Image(decorative: preview, scale: 1).resizable().scaledToFit() }
            }
            .frame(maxWidth: .infinity, maxHeight: 150)
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .task {
                let image = await recognition.preview.value
                if !Task.isCancelled && !recognition.cancelled { preview = image }
            }
            if loading {
                ProgressView("正在本机识别文字…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if !Task.isCancelled && loading { slow = true }
                    }
            } else {
                TextEditor(text: $text)
                    .font(.system(size: 14, design: .monospaced))
                    .padding(8).background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.22)))
            }
            HStack {
                if loading {
                    Text(slow ? "仍在本机处理，首次加载或大图识别可能稍久。" : "按 Esc 可取消，不会改动剪贴板。")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消识别", action: close).keyboardShortcut(.cancelAction)
                } else {
                    Text(problem ?? (text.utf8.count > 65536 ? "请先精简至 64 KB 以内再翻译" : "本地识别 · 可编辑后复制"))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("翻译…") { translate(text) }
                        .disabled(text.isEmpty || text.utf8.count > 65536)
                    Button("复制并关闭") {
                        let board = NSPasteboard.general
                        board.clearContents()
                        if board.setString(text, forType: .string) { copied() }
                        else { problem = "复制失败，请重试" }
                    }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
                }
            }
        }.padding(16)
        .task {
            guard loading else { return }
            do {
                let result = try await recognition.result.value
                guard !Task.isCancelled, recognition.acceptResult() else { return }
                loading = false
                if result.isEmpty { problem = "未识别到文字，请放大原图后重新截图"; return }
                text = result
                if translateImmediately && result.utf8.count <= 65536 { translate(result) }
            } catch {
                guard !Task.isCancelled, recognition.acceptResult() else { return }
                loading = false
                problem = "识别失败，请尝试截取更小的区域"
            }
        }
    }
}
