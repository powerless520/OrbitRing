import Foundation

/// Only the recipe crosses devices. Identity and application choices belong to the local copy.
struct SceneRecipe: Codable, Equatable {
    var format = "OrbitRingScene"
    var version = 1
    var name: String
    var steps: [PluginManifest.Step]
    var text: String

    static let templates: [SceneRecipe] = [
        SceneRecipe(name: "开始开发", steps: [
            .init(kind: .folder, value: "~/Documents"), .init(kind: .terminal, value: "~/Documents"),
            .init(kind: .website, value: "https://github.com/")
        ], text: "请先梳理今天的开发目标，列出需要验证的功能和回归测试。"),
        SceneRecipe(name: "专注学习", steps: [
            .init(kind: .website, value: "https://learn.microsoft.com/zh-cn/"), .init(kind: .folder, value: "~/Documents")
        ], text: "请根据今天的学习主题出三道由浅入深的问题，等我回答后再讲解。"),
        SceneRecipe(name: "日常办公", steps: [
            .init(kind: .website, value: "https://outlook.office.com/"),
            .init(kind: .website, value: "https://calendar.google.com/"), .init(kind: .folder, value: "~/Documents")
        ], text: "今日重点\n1. \n2. \n3. \n需要跟进的事项\n"),
        SceneRecipe(name: "设计灵感", steps: [
            .init(kind: .website, value: "https://www.figma.com/"), .init(kind: .website, value: "https://www.behance.net/")
        ], text: "请从版式、配色和可读性三个角度分析这份设计。"),
        SceneRecipe(name: "AI 工作台", steps: [
            .init(kind: .website, value: "https://chatgpt.com/"), .init(kind: .website, value: "https://claude.ai/")
        ], text: "请先问清楚我的目标、限制和交付形式，再给出两个可行方案。")
    ]

    enum Issue: LocalizedError {
        case size, format, name, text, steps, step(Int), wait, duplicateName, shortcut, prefill

        var errorDescription: String? {
            switch self {
            case .size: return "场景 JSON 不能超过 64 KB。"
            case .format: return "请使用 OrbitRingScene v1，移除本机绑定、快捷键和其他额外字段。"
            case .name: return "场景名称需要 1–32 个字符。"
            case .text: return "文本模板最多 4000 字，不能包含隐藏控制字符。"
            case .steps: return "场景需要 1–32 个步骤。"
            case .step(let index): return "第 \(index) 步的类型或参数无效。"
            case .wait: return "等待总计不能超过 120 秒，末步不能是等待。"
            case .duplicateName: return "已有同名场景，请换个名称。"
            case .shortcut: return "此快捷键不可用，请选择其他数字。"
            case .prefill: return "预填需要非空的单行文本，最后一步必须绑定本机应用。"
            }
        }
    }

    var slots: [String] {
        var seen = Set<String>()
        return steps.filter { $0.kind == .application && seen.insert($0.value).inserted }.map(\.value)
    }

    var localOnly: Bool { steps.contains { $0.rule != nil || $0.isScript } }

    // Local references are resolved by the library, never by the portable JSON decoder.
    func checkLocal() throws {
        if !localOnly { try validate(); return }
        guard (1...32).contains(steps.count) else { throw Issue.steps }
        try LocalStep.validate(steps)
        var copy = self
        copy.steps = try steps.filter(\.enabled).map { step in
            if step.isScript {
                guard step.kind == .script, UUID(uuidString: step.value) != nil else { throw Issue.format }
                return PluginManifest.Step(kind: .browser, value: "")
            }
            return PluginManifest.Step(kind: step.kind, value: step.value)
        }
        _ = try copy.encoded()
        guard try JSONEncoder().encode(self).count <= PluginManifest.limit else { throw Issue.size }
    }

    func validate() throws {
        if localOnly { throw PluginManifest.Issue.localOnly }
        #if canImport(OrbitCore)
        if CoreConfig.supportsScenes {
            _ = try CoreConfig.transform(.encodeScene, JSONEncoder().encode(self), validateOnly: true)
            return
        }
        #endif
        guard format == "OrbitRingScene", version == 1 else { throw Issue.format }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.utf16.count <= 32, !PluginManifest.unsafe(name) else { throw Issue.name }
        let plain = text.components(separatedBy: CharacterSet(charactersIn: "\n\r\t")).joined()
        guard text.utf16.count <= 4000, !PluginManifest.unsafe(plain) else { throw Issue.text }
        guard (1...32).contains(steps.count) else { throw Issue.steps }
        var delay = 0
        for (index, step) in steps.enumerated() {
            do { delay += try step.validate() }
            catch { throw Issue.step(index + 1) }
        }
        guard delay <= 120000, steps.last?.kind != .wait else { throw Issue.wait }
    }

    func encoded() throws -> Data {
        if localOnly { throw PluginManifest.Issue.localOnly }
        #if canImport(OrbitCore)
        if CoreConfig.supportsScenes {
            return try CoreConfig.transform(.encodeScene, JSONEncoder().encode(self))
        }
        #endif
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= PluginManifest.limit else { throw Issue.size }
        return data
    }

    static func decode(_ data: Data) throws -> Self {
        typealias Object = [String: Any]
        guard data.count <= PluginManifest.limit else { throw Issue.size }
        #if canImport(OrbitCore)
        if CoreConfig.supportsScenes {
            return try JSONDecoder().decode(Self.self, from: CoreConfig.transform(.readScene, data))
        }
        #endif
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object,
              Set(root.keys) == ["format", "version", "name", "steps", "text"],
              let items = root["steps"] as? [Object],
              items.allSatisfy({ Set($0.keys) == ["kind", "value"] }),
              let recipe = try? JSONDecoder().decode(Self.self, from: data) else { throw Issue.format }
        try recipe.validate()
        return recipe
    }

    func uniqueName(existing: [SavedScene]) throws -> String {
        #if canImport(OrbitCore)
        if CoreConfig.supportsScenes {
            let input = try JSONEncoder().encode([name] + existing.map(\.recipe.name))
            let output = try CoreConfig.transform(.sceneName, input)
            guard let result = String(data: output, encoding: .utf8) else { throw Issue.name }
            return result
        }
        #endif
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = base
        var number = 2
        while existing.contains(where: { ProfileArchive.sameName($0.recipe.name, candidate) }) {
            let suffix = " (\(number))"
            var prefix = base
            while prefix.utf16.count + suffix.utf16.count > 32 { prefix.removeLast() }
            candidate = prefix.trimmingCharacters(in: .whitespaces) + suffix
            number += 1
        }
        return candidate
    }

    func copy(existing: [SavedScene]) throws -> SavedScene {
        var recipe = self
        recipe.name = try uniqueName(existing: existing)
        return SavedScene(recipe: recipe)
    }
}

struct SavedScene: Codable, Identifiable, Equatable {
    var id = UUID()
    var recipe: SceneRecipe
    var bindings: [String: String] = [:]
    var shortcut: Int?
    // Missing keys retain the system's existing launch behavior and manual copying.
    var reuseApps: Bool?
    var copyText: Bool?
    var prefill: Bool?
    var runMode: Int?

    enum Delivery: Hashable {
        case manual, clipboard, prefill
        var title: String {
            switch self {
            case .manual: return "文本模板 · 仅手动复制"
            case .clipboard: return "文本模板 · 运行完成后自动复制"
            case .prefill: return "文本模板 · 预填末步新应用的空白输入框"
            }
        }
    }
    var delivery: Delivery {
        get { prefill == true ? .prefill : (copyText == true ? .clipboard : .manual) }
        set {
            prefill = newValue == .prefill ? true : nil
            copyText = newValue == .clipboard ? true : nil
        }
    }

    var lastAppSlot: String? {
        guard let last = recipe.steps.last(where: \.enabled), last.kind == .application else { return nil }
        return last.value
    }

    var validPrefill: Bool {
        guard prefill == true else { return true }
        return copyText != true && lastAppSlot.flatMap { bindings[$0] } != nil &&
            !recipe.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !PluginManifest.unsafe(recipe.text)
    }

    mutating func bindApplication(_ path: String, to slot: String) {
        if slot == lastAppSlot && bindings[slot] != nil && bindings[slot] != path && delivery == .prefill {
            delivery = .manual
        }
        bindings[slot] = path
    }

    var shortcutTitle: String { shortcut.map { "⌃⌥\($0)" } ?? "未设置" }

    func prepared(existing: [SavedScene]) throws -> Self {
        var copy = self
        copy.recipe.name = recipe.name.trimmingCharacters(in: .whitespacesAndNewlines)
        try copy.recipe.checkLocal()
        let others = existing.filter { $0.id != id }
        guard try copy.recipe.uniqueName(existing: others) == copy.recipe.name
        else { throw SceneRecipe.Issue.duplicateName }
        if let shortcut, !(1...9).contains(shortcut) || others.contains(where: { $0.shortcut == shortcut }) {
            throw SceneRecipe.Issue.shortcut
        }
        copy.bindings = bindings.filter { recipe.slots.contains($0.key) }
        guard copy.validPrefill else { throw SceneRecipe.Issue.prefill }
        if copy.recipe.slots.isEmpty { copy.reuseApps = nil }
        if copy.recipe.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { copy.copyText = nil }
        guard copy.valid else { throw SceneRecipe.Issue.format }
        return copy
    }

    var valid: Bool {
        (0...2).contains(runMode ?? 0) && validPrefill && (shortcut.map { (1...9).contains($0) } ?? true) &&
        (try? recipe.checkLocal()) != nil && bindings.allSatisfy {
            recipe.slots.contains($0.key) && $0.value.hasPrefix("/") && $0.value.hasSuffix(".app")
        }
    }
}
