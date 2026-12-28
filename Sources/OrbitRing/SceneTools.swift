import Foundation

enum SceneTools {
    static let example = "先打开文档目录，然后等待1秒，再打开浏览器"
    static let examples: [SceneRecipe] = {
        var root = Bundle.main.resourceURL?.appendingPathComponent("Scenes")
        #if SWIFT_PACKAGE
        root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Windows/Examples/Scenes")
        #endif
        guard let root, let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? SceneRecipe.decode(Data(contentsOf: $0)) }
    }()

    static func guidance(_ recipe: SceneRecipe) -> String {
        var lines = [String]()
        if !recipe.slots.isEmpty { lines.append("保存后请绑定本机应用 · " + recipe.slots.joined(separator: "、")) }
        if recipe.steps.contains(where: { $0.kind == .folder || $0.kind == .terminal }) {
            lines.append("需能访问目标目录，系统可能询问文件夹权限。")
        }
        if recipe.steps.contains(where: { $0.kind == .website || $0.kind == .browser }) {
            lines.append("主动运行时使用默认浏览器，访问网页需要网络。")
        }
        lines.append("预览、编辑和保存不会执行步骤。文本默认仅手动复制。")
        return lines.joined(separator: "\n")
    }

    // Parse complete clauses only. Unrecognized text never becomes a fallback command.
    static func draft(_ text: String) throws -> SceneRecipe {
        guard text.utf16.count <= 2048 else { throw WorkflowFailure("请将描述缩短到 2048 字符以内。") }
        let separator = #"[，,、；;\n。]|然后|接着|最后|再"#
        let parts = text.replacingOccurrences(of: separator, with: "\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard (1...32).contains(parts.count) else { throw SceneRecipe.Issue.steps }
        let paths = ["主目录": "~", "下载": "~/Downloads", "下载目录": "~/Downloads", "下载文件夹": "~/Downloads",
                     "文档": "~/Documents", "文档目录": "~/Documents", "文档文件夹": "~/Documents", "桌面": "~/Desktop"]
        var steps = [PluginManifest.Step]()
        for (i, part) in parts.enumerated() {
            let token = part.replacingOccurrences(of: #"^(请)?(先)?(打开|启动|访问)?\s*"#, with: "", options: .regularExpression)
            if let path = paths[token] { steps.append(.init(kind: .folder, value: path)) }
            else if token == "终端" || token == "命令行" { steps.append(.init(kind: .terminal, value: "~")) }
            else if token == "浏览器" || token == "默认浏览器" { steps.append(.init(kind: .browser, value: "")) }
            else if let role = ["编辑器": "editor", "笔记": "notes", "聊天工具": "chat", "邮件": "mail"][token] {
                steps.append(.init(kind: .application, value: role))
            } else if token.hasPrefix("https://"), token.unicodeScalars.allSatisfy({ $0.isASCII }),
                      !token.contains("?"), !token.contains("#"), ProjectWheel.validDocument(token) {
                steps.append(.init(kind: .website, value: token))
            } else if token.range(of: #"^等待[ ]*[1-9][0-9]{0,4}[ ]*(毫秒|秒)$"#, options: .regularExpression) != nil,
                      let n = Int(token.filter(\.isNumber)) {
                steps.append(.init(kind: .wait, value: String(token.hasSuffix("毫秒") ? n : n * 1000)))
            } else {
                throw WorkflowFailure("第 \(i+1) 项无法识别。试试「\(example)」。可用编辑器、终端、下载、桌面或不含参数的 HTTPS 网址。")
            }
        }
        let recipe = SceneRecipe(name: "本地草稿", steps: steps, text: "")
        return try SceneRecipe.decode(recipe.encoded())
    }
}
