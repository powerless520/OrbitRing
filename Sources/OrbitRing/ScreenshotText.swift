import SwiftUI
import Vision
import VisionKit

enum ScreenshotOCR {
    private static let languages = ["zh-Hans", "en-US", "zh-Hant"]

    // The editor and Vision receive the exact cropped/marked pixels. Only the
    // small, non-interactive preview may be resampled, away from the UI thread.
    static func preview(_ image: CGImage) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let scale = min(1280 / Double(image.width), 320 / Double(image.height))
        guard scale < 1 else { return image }
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Task.isCancelled ? nil : context.makeImage() ?? image
    }

    static func recognize(_ image: CGImage,
                          liveText: (CGImage) async throws -> String? = readLiveText,
                          vision: (CGImage) async throws -> String = readVision) async throws -> String {
        try Task.checkCancellation()
        let result: String?
        do {
            result = try await liveText(image)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            result = nil
        }
        // An empty transcript is a successful scan. Only unsupported or failed
        // requests should pay the cost of loading a second recognition model.
        try Task.checkCancellation()
        let text: String
        if let result { text = result }
        else { text = try await vision(image) }
        try Task.checkCancellation()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readLiveText(_ image: CGImage) async throws -> String? {
        guard ImageAnalyzer.isSupported else { return nil }
        var configuration = ImageAnalyzer.Configuration([.text])
        let supported = ImageAnalyzer.supportedTextRecognitionLanguages
        configuration.locales = languages.filter { supported.contains($0) }
        let analysis = try await ImageAnalyzer().analyze(image, orientation: .up, configuration: configuration)
        return analysis.transcript
    }

    private static func readVision(_ image: CGImage) async throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        let supported = try request.supportedRecognitionLanguages()
        let preferred = languages.filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } onCancel: {
            request.cancel()
        }
        try Task.checkCancellation()
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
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
        preview = Task.detached(priority: .userInitiated) { ScreenshotOCR.preview(image) }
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
