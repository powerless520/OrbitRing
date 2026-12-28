import Foundation

/// File-only envelope. Each embedded document goes through its own portable codec.
/// Routes use positions because import generates fresh identifiers on both platforms.
struct ScenePack: Codable {
    static let limit = 2 * 1024 * 1024
    let format: String
    let version: Int
    let minReader: Int
    let wheel: String
    let theme: String
    let recipes: [String]
    let roles: [[String]]
    let routes: [[Int]] // For each root, [root, child 0, child 1, ...]. -1 means no scene.
    let primary: [Int]
    // v2 uses -2 - commandIndex for unbound project workflows. Groups share one new local binding.
    var projects: [Project]? = nil
    struct Project: Codable {
        let group: Int
        let name: String
        let command: String
        let roles: [String]
        let steps: [PluginManifest.Step]

        static func rolesFor(_ steps: [PluginManifest.Step]) -> [String] {
            ["projectFolder"] + Set(steps.filter(\.isApp).map(\.value)).sorted()
        }
        var valid: Bool {
            steps.contains(where: \.usesProject) && roles == Self.rolesFor(steps) &&
            steps.allSatisfy { $0.rule == nil && ($0.usesProject || PluginManifest.Step.Kind.portable.contains($0.kind))
                && ($0.kind != .website || ScenePack.safeSite($0.value)) }
        }
    }

    struct Draft {
        var wheel: WheelProfile
        var scenes: [SavedScene]
        var workflows: [InstalledPlugin]
        var theme: ThemeArchive
        var summary: String
    }

    struct Issue: LocalizedError {
        var errorDescription: String? { "场景包版本、分区关联或角色清单无效。请使用完整的 OrbitRing 场景包 v1 或 v2。" }
    }

    private static func safeSite(_ text: String) -> Bool {
        ProjectWheel.validDocument(text) && !text.contains("?") && !text.contains("#")
    }

    private static func allowed(_ recipe: SceneRecipe) -> Bool {
        !recipe.localOnly && recipe.text.isEmpty && recipe.steps.allSatisfy {
            PluginManifest.Step.Kind.portable.contains($0.kind) && ($0.kind != .website || safeSite($0.value))
        }
    }

    static func export(_ source: WheelProfile, config: Configuration, plugins: [InstalledPlugin]) throws -> Data {
        var groups = [String: Int](), projects = [Project]()
        var indices = [String: Int]()
        var recipes = [String](), roles = [[String]]()
        func route(_ item: RingAction) -> Int {
            let key = item.kind.rawValue + ":" + item.target
            if let index = indices[key] { return index }
            var recipe: SceneRecipe
            if item.kind == .scene, let saved = config.scenes.first(where: { $0.id == UUID(uuidString: item.target) }) {
                recipe = saved.recipe
                recipe.text = ""
            } else if item.kind == .plugin, let ref = PluginManifest.reference(item.target),
                      let plugin = plugins.first(where: { $0.enabled && $0.id == ref.plugin }),
                      let command = plugin.manifest.commands.first(where: { $0.id == ref.command }) {
                if command.steps.contains(where: \.usesProject) {
                    let group = groups[plugin.id] ?? groups.count
                    let project = Project(group: group, name: plugin.manifest.name, command: command.name,
                                          roles: Project.rolesFor(command.steps), steps: command.steps)
                    guard project.valid else { return -1 }
                    groups[plugin.id] = group
                    let index = -2 - projects.count
                    indices[key] = index
                    projects.append(project)
                    return index
                }
                recipe = SceneRecipe(name: command.name, steps: command.steps, text: "")
            } else { return -1 }
            guard allowed(recipe), let data = try? recipe.encoded() else { return -1 }
            indices[key] = recipes.count
            roles.append(recipe.slots)
            recipes.append(String(decoding: data, as: UTF8.self))
            return recipes.count - 1
        }
        let routes = source.actions.map { ([$0] + ($0.children ?? [])).map(route) }
        let primary = source.actions.map { item in
            item.children?.firstIndex(where: { $0.id == item.primaryID }) ?? -1
        }
        func clean(_ item: RingAction) -> RingAction {
            if item.kind == .website && !safeSite(item.target) {
                return RingAction(id: item.id, kind: .unassigned, name: "待配置")
            }
            var copy = item
            copy.children = item.children?.map(clean)
            return copy
        }
        var copy = source
        copy.actions = source.actions.map(clean)
        let profile = try ProfileArchive.encode(copy, crossPlatform: true)
        let version = projects.isEmpty ? 1 : 2
        let pack = try ScenePack(format: "OrbitRingPack", version: version, minReader: version,
            wheel: String(decoding: profile, as: UTF8.self),
            theme: String(decoding: ThemeArchive(config).encoded(), as: UTF8.self),
            recipes: recipes, roles: roles, routes: routes, primary: primary, projects: projects.isEmpty ? nil : projects)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(pack)
        guard bytes.count <= limit else { throw LayoutFailure("场景包不能超过 2 MB。") }
        return bytes
    }

    static func preview(_ data: Data, config: Configuration, installed: [InstalledPlugin] = []) throws -> Draft {
        guard data.count <= limit, let pack = try? JSONDecoder().decode(Self.self, from: data),
              pack.format == "OrbitRingPack", pack.version == pack.minReader,
              (pack.version == 1 && pack.projects == nil) || (pack.version == 2 && pack.projects?.isEmpty == false),
              (pack.projects?.count ?? 0) <= 64,
              pack.recipes.count <= 64, pack.roles.count == pack.recipes.count,
              pack.wheel.first(where: { !$0.isWhitespace }) == "{",
              case .wheel(var wheel) = try PortableImport.preview(pack.wheel, config: config),
              pack.routes.count == wheel.actions.count, pack.primary.count == wheel.actions.count else { throw Issue() }
        let theme = try ThemeArchive.decode(Data(pack.theme.utf8))
        let original = try JSONSerialization.jsonObject(with: Data(pack.wheel.utf8)) as? [String: Any]
        guard original?["portable"] as? Bool == true else { throw Issue() }
        let originalName = (original?["profile"] as? [String: Any])?["name"] as? String
        let color = theme.customRGB.map { String(format: "#%06X", $0) } ?? theme.tint.title
        var lines = ["轮盘 · " + wheel.name, "主题 · \(theme.theme.title) / \(color) / \(theme.motion.title)"]
        if originalName != wheel.name { lines.append("轮盘重名，已改名为「\(wheel.name)」") }
        var scenes = [SavedScene]()
        for (i, json) in pack.recipes.enumerated() {
            let recipe = try SceneRecipe.decode(Data(json.utf8))
            guard allowed(recipe), recipe.slots == pack.roles[i] else { throw Issue() }
            let scene = try recipe.copy(existing: config.scenes + scenes)
            scenes.append(scene)
            lines.append("\n场景 \(i+1) · " + scene.recipe.name + (scene.recipe.name == recipe.name ? "" : "（重名副本）"))
            if !recipe.slots.isEmpty { lines.append("需绑定应用 · " + recipe.slots.joined(separator: "、")) }
            for (n, step) in recipe.steps.enumerated() { lines.append("  \(n+1). \(step.title)  \(step.value)") }
        }
        var workflows = [InstalledPlugin](), sources = [String]()
        var references = [Int: (String, String)]()
        for (n, project) in (pack.projects ?? []).enumerated() {
            guard project.valid, project.group >= 0, project.group <= workflows.count,
                  project.name.utf16.count <= 48, !PluginManifest.unsafe(project.name),
                  !project.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw Issue() }
            if project.group == workflows.count {
                var draft = WorkflowDraft()
                let names = (installed + workflows).map { $0.manifest.name }
                var name = project.name, suffix = 1
                while names.contains(where: { ProfileArchive.sameName($0, name) }) {
                    suffix += 1
                    var prefix = project.name
                    while (prefix + " (\(suffix))").utf16.count > 48 { prefix.removeLast() }
                    name = prefix + " (\(suffix))"
                }
                draft.file.name = name
                draft.file.commands = []
                sources.append(project.name)
                workflows.append(draft.entry)
            }
            guard sources[project.group] == project.name else { throw Issue() }
            let cmd = PluginManifest.Command(id: WorkflowDraft.key(), name: project.command, steps: project.steps)
            var manifest = workflows[project.group].manifest
            manifest.commands.append(cmd)
            try manifest.validate(local: true)
            guard try JSONEncoder().encode(manifest).count <= PluginManifest.limit else { throw Issue() }
            workflows[project.group] = InstalledPlugin(manifest: manifest)
            let title = manifest.name + " / " + cmd.name
            references[-2 - n] = (manifest.id + "/" + cmd.id, title)
            lines.append("\n项目工作流 · " + title + (manifest.name == project.name ? "" : "（重名副本）"))
            lines.append("默认停用 · 在插件管理中编辑并绑定项目目录和应用，再手动启用")
            for (i, step) in cmd.steps.enumerated() {
                lines.append("  \(i+1). " + (step.usesProject ? "项目目录 · " : "") + step.title + " " + step.value)
            }
        }
        var used = Set<Int>()
        func connect(_ input: RingAction, _ index: Int, _ number: String) throws -> RingAction {
            var item = input
            if let (ref, label) = references[index] {
                guard item.kind == .unassigned else { throw Issue() }
                used.insert(index)
                lines.append(number + "  " + item.displayName + " → " + label)
                return RingAction(id: item.id, kind: .plugin, name: item.name, symbol: item.symbol, target: ref)
            }
            if index != -1 {
                guard scenes.indices.contains(index), item.kind == .unassigned else { throw Issue() }
                used.insert(index)
                item = RingAction(id: item.id, kind: .scene, name: item.name, symbol: item.symbol,
                                  target: scenes[index].id.uuidString)
            }
            guard item.kind != .website || safeSite(item.target) else { throw Issue() }
            let destination = index == -1 ? item.kind.title + " " + item.target : "场景 \(index+1) · " + scenes[index].recipe.name
            lines.append("\(number)  \(item.displayName) → \(destination)")
            return item
        }
        lines.append("\n分区 · 从正上方顺时针")
        for i in wheel.actions.indices {
            let row = pack.routes[i], primary = pack.primary[i]
            guard row.count == 1 + (wheel.actions[i].children?.count ?? 0) else { throw Issue() }
            var root = try connect(wheel.actions[i], row[0], "\(i+1)")
            if var children = root.children {
                for j in children.indices {
                    children[j] = try connect(children[j], row[j+1], "  \(i+1).\(j+1)")
                }
                root.children = children
                root.primaryID = nil
                if primary != -1 {
                    guard children.indices.contains(primary) else { throw Issue() }
                    if children[primary].kind != .unassigned {
                        root.primaryID = children[primary].id
                        lines.append("  松开执行 · " + children[primary].displayName)
                    }
                }
            } else if primary != -1 { throw Issue() }
            wheel.actions[i] = root
        }
        guard used.count == scenes.count + references.count, wheel.isValid else { throw Issue() }
        lines.insert("场景 \(scenes.count) 个 · 项目工作流 \(workflows.count) 个 · 待配置分区 \(wheel.pending.count) 个", at: 1)
        return Draft(wheel: wheel, scenes: scenes, workflows: workflows, theme: theme, summary: lines.joined(separator: "\n"))
    }
}
