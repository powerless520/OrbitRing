import SwiftUI
import Vision
import VisionKit

enum ScreenshotOCR {
    private static let languages = ["zh-Hans", "en-US", "zh-Hant"]

    static func recognize(_ image: CGImage,
                          liveText: (CGImage) async throws -> String? = readLiveText,
                          vision: (CGImage) throws -> String = readVision) async throws -> String {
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
        let text = try result ?? vision(image)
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

    private static func readVision(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        let supported = try request.supportedRecognitionLanguages()
        let preferred = languages.filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}

struct ScreenshotText: View {
    let image: CGImage
    let translateImmediately: Bool
    let translate: (String) -> Void
    let copied: () -> Void
    @State private var loading = true
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 150)
                .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            if loading {
                ProgressView("正在本机识别文字…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TextEditor(text: $text)
                    .font(.system(size: 14, design: .monospaced))
                    .padding(8).background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.22)))
            }
            HStack {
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
        }.padding(16)
        .task {
            defer { loading = false }
            do {
                let result = try await ScreenshotOCR.recognize(image)
                guard !Task.isCancelled else { return }
                if result.isEmpty { problem = "未识别到文字，请放大原图后重新截图"; return }
                text = result
                if translateImmediately && result.utf8.count <= 65536 { translate(result) }
            } catch {
                if !Task.isCancelled { problem = "识别失败，请尝试截取更小的区域" }
            }
        }
    }
}
