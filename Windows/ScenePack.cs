using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;

namespace OrbitRing
{
    // File-only envelope. Link scenes by position, never by a machine's local identifiers.
    [DataContract]
    internal sealed class ScenePack
    {
        public const int Limit = 2 * 1024 * 1024;
        [DataMember(IsRequired = true)] public string format = "OrbitRingPack";
        [DataMember(IsRequired = true)] public int version = 1, minReader = 1;
        [DataMember(IsRequired = true)] public string wheel, theme;
        [DataMember(IsRequired = true)] public List<string> recipes = new List<string>();
        [DataMember(IsRequired = true)] public List<string[]> roles = new List<string[]>();
        [DataMember(IsRequired = true)] public List<int[]> routes = new List<int[]>();
        [DataMember(IsRequired = true)] public List<int> primary = new List<int>();

        // v2 reserves route -2 - n for the nth project command. No local path or plugin id travels.
        [DataMember(EmitDefaultValue = false)] public List<Project> projects;
        [DataContract]
        internal sealed class Project
        {
            [DataMember(IsRequired = true)] public int group;
            [DataMember(IsRequired = true)] public string name, command;
            [DataMember(IsRequired = true)] public string[] roles;
            [DataMember(IsRequired = true)] public List<PluginStep> steps;
            internal string[] Roles() => new[] { "projectFolder" }.Concat(steps.Where(s => s.IsApp)
                .Select(s => s.value).Distinct().OrderBy(s => s, StringComparer.Ordinal)).ToArray();
            internal bool Valid => steps != null && steps.Count <= 32 && steps.All(s => s != null &&
                !s.ScriptAction && !s.disabled && s.timeoutSeconds == 0 && !s.CustomFailure && !s.Linked && s.options == null &&
                (s.UsesProject || WorkflowDraft.Kinds.Contains(s.kind)) && (s.kind != "website" || SafeSite(s.value))) &&
                steps.Any(s => s.UsesProject) && roles != null && roles.SequenceEqual(Roles());
        }

        internal sealed class Draft
        {
            internal Profile Wheel;
            internal List<Scene> Scenes = new List<Scene>();
            internal List<InstalledPlugin> Workflows = new List<InstalledPlugin>();
            internal ThemeSpec Theme;
            internal string Summary;
            internal byte[] Before;
        }

        private static bool SafeSite(string value) =>
            ProjectWheel.ValidDocument(value) && !value.Contains("?") && !value.Contains("#");

        private static bool Allowed(SceneRecipe recipe) => !recipe.LocalOnly && recipe.text == "" &&
            recipe.steps.All(s => s.kind == "application" || s.kind == "folder" || s.kind == "terminal" ||
                s.kind == "browser" || s.kind == "wait" || (s.kind == "website" && SafeSite(s.value)));

        private static SceneRecipe Recipe(Sector item, Settings model)
        {
            if (item.kind == "scene") {
                var scene = model.scenes.FirstOrDefault(s => s.id == item.target);
                if (scene != null) return new SceneRecipe { name = scene.recipe.name, steps = scene.recipe.steps };
            }
            return null;
        }

        internal static byte[] Export(Profile source, Settings model)
        {
            var pack = new ScenePack { theme = Encoding.UTF8.GetString(model.look.Export()) };
            var groups = new Dictionary<string, int>();
            var indices = new Dictionary<string, int>();
            int Route(Sector item)
            {
                string key = item.kind + ":" + item.target;
                if (indices.TryGetValue(key, out int index)) return index;
                var recipe = Recipe(item, model);
                if (item.kind == "plugin" && Plugin.Reference(item.target)) {
                    var ids = item.target.Split('/');
                    var plugin = model.plugins.FirstOrDefault(p => p.enabled && p.manifest.id == ids[0]);
                    var command = plugin?.manifest.commands.FirstOrDefault(c => c.id == ids[1]);
                    if (command == null) return -1;
                    if (command.steps.Any(s => s.UsesProject)) {
                        var project = new Project { name = plugin.manifest.name, command = command.name, steps = command.steps };
                        project.roles = project.Roles();
                        if (!project.Valid) return -1;
                        if (!groups.ContainsKey(ids[0])) groups.Add(ids[0], groups.Count);
                        project.group = groups[ids[0]];
                        if (pack.projects == null) pack.projects = new List<Project>();
                        pack.version = pack.minReader = 2;
                        pack.projects.Add(project);
                        return indices[key] = -1 - pack.projects.Count;
                    }
                    recipe = new SceneRecipe { name = command.name, steps = command.steps };
                }
                if (recipe == null || !Allowed(recipe)) return -1;
                try { pack.recipes.Add(recipe.Export()); }
                catch (InvalidDataException) { return -1; }
                pack.roles.Add(recipe.Slots.ToArray());
                return indices[key] = pack.recipes.Count - 1;
            }
            var copy = source.Snapshot();
            foreach (var root in copy.actions) {
                var row = new List<int> { Route(root) };
                if (root.children != null) row.AddRange(root.children.Select(Route));
                pack.routes.Add(row.ToArray());
                pack.primary.Add(root.children?.FindIndex(c => c.id == root.primaryId) ?? -1);
            }
            foreach (var item in copy.All) {
                if (item.kind == "website" && !SafeSite(item.target)) item.name = "待配置";
                else if (item.kind != "plugin" && item.kind != "scene") continue;
                item.kind = "unassigned";
                item.target = "";
                item.browserID = null;
            }
            pack.wheel = Encoding.UTF8.GetString(Archive.Export(copy));
            var bytes = Json.Write(pack);
            if (bytes.Length > Limit) throw new InvalidDataException("场景包不能超过 2 MB。");
            return bytes;
        }

        private static InvalidDataException Invalid() =>
            new InvalidDataException("场景包版本、分区关联或角色清单无效。请使用完整的 OrbitRing 场景包 v1 或 v2。");

        internal static Draft Preview(byte[] bytes, Settings model)
        {
            var pack = Json.Read<ScenePack>(bytes, Limit);
            if (pack == null || pack.format != "OrbitRingPack" || pack.version != pack.minReader ||
                !((pack.version == 1 && pack.projects == null) ||
                  (pack.version == 2 && pack.projects != null && pack.projects.Count > 0 && pack.projects.Count <= 64)) ||
                pack.recipes == null || pack.recipes.Count > 64 || pack.roles?.Count != pack.recipes.Count ||
                pack.theme == null || pack.wheel == null || !pack.wheel.TrimStart().StartsWith("{", StringComparison.Ordinal))
                throw Invalid();
            var profile = ImportDraft.Parse(pack.wheel, model).Wheel;
            if (profile == null || pack.routes?.Count != profile.actions.Count || pack.primary?.Count != profile.actions.Count)
                throw Invalid();
            var archive = Json.Read<Archive>(ImportDraft.Utf8.GetBytes(pack.wheel), Archive.Limit);
            if (archive.version != 7 || archive.portable != true) throw Invalid();
            var result = new Draft { Wheel = profile, Theme = ThemeSpec.Import(ImportDraft.Utf8.GetBytes(pack.theme)),
                Before = Json.Write(model) };
            var theme = result.Theme;
            var lines = new List<string> { "轮盘 · " + profile.name,
                "主题 · " + ThemeSpec.Styles[theme.theme] + " / " + theme.ColorText + " / " + ThemeSpec.Motion[theme.motion] };
            if (profile.name != archive.profile.name) lines.Add("轮盘重名，已改名为「" + profile.name + "」");
            var scratch = model.Snapshot();
            for (int i = 0; i < pack.recipes.Count; ++i) {
                var recipe = SceneRecipe.Parse(pack.recipes[i]);
                if (!Allowed(recipe) || pack.roles[i] == null || !recipe.Slots.SequenceEqual(pack.roles[i])) throw Invalid();
                string name = recipe.name;
                recipe.name = ImportDraft.SceneName(name, scratch);
                var scene = new Scene { recipe = recipe };
                scratch.scenes.Add(scene);
                result.Scenes.Add(scene);
                lines.Add("\n场景 " + (i + 1) + " · " + recipe.name + (name == recipe.name ? "" : "（重名副本）"));
                if (recipe.Slots.Any()) lines.Add("需绑定应用 · " + string.Join("、", recipe.Slots));
                lines.AddRange(recipe.steps.Select((step, n) => "  " + (n + 1) + ". " + step.Summary));
            }
            var sources = new List<string>();
            var references = new Dictionary<int, string>();
            var labels = new Dictionary<int, string>();
            foreach (var project in pack.projects ?? new List<Project>()) {
                if (project == null || !project.Valid || project.group < 0 || project.group > result.Workflows.Count ||
                    string.IsNullOrWhiteSpace(project.name) || project.name.Length > 48 || Plugin.Unsafe(project.name)) throw Invalid();
                if (project.group == result.Workflows.Count) {
                    var file = new WorkflowDraft().File;
                    file.commands.Clear();
                    string name = project.name;
                    for (int n = 2; model.plugins.Concat(result.Workflows).Any(p =>
                            string.Equals(p.manifest.name, name, StringComparison.OrdinalIgnoreCase)); ++n) {
                        string suffix = " (" + n + ")";
                        int end = Math.Min(project.name.Length, 48 - suffix.Length);
                        if (char.IsHighSurrogate(project.name[end - 1])) end--;
                        name = project.name.Substring(0, end) + suffix;
                    }
                    file.name = name;
                    sources.Add(project.name);
                    result.Workflows.Add(new InstalledPlugin { manifest = file });
                }
                if (sources[project.group] != project.name) throw Invalid();
                var manifest = result.Workflows[project.group].manifest;
                var cmd = new PluginCommand { id = "a" + Guid.NewGuid().ToString("N").Substring(0, 16),
                    name = project.command, steps = project.steps };
                manifest.commands.Add(cmd);
                manifest.Validate(true);
                if (Json.Write(manifest).Length > Plugin.Limit) throw Invalid();
                int route = -2 - references.Count;
                references[route] = manifest.id + "/" + cmd.id;
                labels[route] = manifest.name + " / " + cmd.name;
                lines.Add("\n项目工作流 · " + labels[route] + (manifest.name == project.name ? "" : "（重名副本）"));
                lines.Add("默认停用 · 在插件管理中编辑并绑定项目目录和应用，再手动启用");
                lines.AddRange(cmd.steps.Select((step, n) => "  " + (n + 1) + ". " + step.Summary));
            }
            var used = new HashSet<int>();
            void Connect(Sector item, int index, string number)
            {
                if (references.TryGetValue(index, out string reference)) {
                    if (item.kind != "unassigned") throw Invalid();
                    used.Add(index);
                    item.kind = "plugin";
                    item.target = reference;
                    lines.Add(number + "  " + item.Label + " → " + labels[index]);
                    return;
                }
                if (index != -1) {
                    if (index < 0 || index >= result.Scenes.Count || item.kind != "unassigned") throw Invalid();
                    used.Add(index);
                    item.kind = "scene";
                    item.target = result.Scenes[index].id;
                }
                if (item.kind == "website" && !SafeSite(item.target)) throw Invalid();
                string target = index == -1 ? Sector.Titles[item.kind] + " " + item.target :
                    "场景 " + (index + 1) + " · " + result.Scenes[index].recipe.name;
                lines.Add(number + "  " + item.Label + " → " + target);
            }
            lines.Add("\n分区 · 从正上方顺时针");
            for (int i = 0; i < profile.actions.Count; ++i) {
                var root = profile.actions[i];
                var row = pack.routes[i];
                int count = root.children?.Count ?? 0, primary = pack.primary[i];
                if (row?.Length != count + 1 || primary < -1 || primary >= count) throw Invalid();
                Connect(root, row[0], (i + 1).ToString());
                root.primaryId = null;
                for (int j = 0; j < count; ++j)
                    Connect(root.children[j], row[j + 1], "  " + (i + 1) + "." + (j + 1));
                if (primary != -1 && root.children[primary].kind != "unassigned") {
                    root.primaryId = root.children[primary].id;
                    lines.Add("  松开执行 · " + root.children[primary].Label);
                }
            }
            if (used.Count != result.Scenes.Count + references.Count) throw Invalid();
            profile.Validate(false);
            lines.Insert(1, "场景 " + result.Scenes.Count + " 个 · 项目工作流 " + result.Workflows.Count + " 个 · 待配置分区 " + profile.PendingCount + " 个");
            result.Summary = string.Join(Environment.NewLine, lines);
            return result;
        }
    }
}
