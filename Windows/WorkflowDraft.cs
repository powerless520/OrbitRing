using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace OrbitRing
{
    // Never edit the installed object. The editor owns a detached copy until Review accepts it.
    internal sealed class WorkflowDraft
    {
        internal static readonly string[] Kinds = { "folder", "terminal", "browser", "website", "application", "wait" };
        internal static readonly string[] EditorKinds = Kinds.Concat(new[] { "script" }).ToArray();
        internal Dictionary<string, string> Bindings = new Dictionary<string, string>();
        internal string Project;
        internal static bool SupportsProject(string path) =>
            new[] { "Code.exe", "Code - Insiders.exe", "Cursor.exe" }.Contains(Path.GetFileName(path?.Replace('\\', Path.DirectorySeparatorChar)), StringComparer.OrdinalIgnoreCase);
        internal string Fingerprint => Convert.ToBase64String(Json.Write(File)) + "|" + Project + "|" +
            Convert.ToBase64String(Json.Write(Bindings));
        internal static readonly string[] Folders = { "~", "~/Desktop", "~/Documents", "~/Downloads" };
        internal static readonly string[] FolderNames = { "主目录", "桌面", "文档", "下载" };
        internal Plugin File { get; private set; }
        internal PluginCommand Current { get; private set; }
        private static string Key() => "a" + Guid.NewGuid().ToString("N").Substring(0, 16);

        internal WorkflowDraft(Plugin original = null, InstalledPlugin installed = null)
        {
            if (original == null) {
                File = new Plugin { id = "local." + Key(), format = "OrbitRingPlugin", version = 1,
                    name = "我的工作台", revision = 1, commands = new List<PluginCommand>() };
                AddCommand();
                Current.name = "进入工作";
                Current.steps.Add(NewStep("wait"));
                Current.steps.Add(NewStep("terminal"));
            } else {
                File = Json.Read<Plugin>(Json.Write(original), Settings.MaxBytes);
                if (installed != null && installed.manifest.id == original.id) {
                    Bindings = new Dictionary<string, string>(installed.bindings);
                    Project = installed.project;
                }
                File.revision = Math.Min(999999, File.revision + 1);
                Current = File.commands[0];
            }
        }

        internal static WorkflowDraft Workspace(string directory, string app)
        {
            var draft = new WorkflowDraft { Project = directory };
            var name = new DirectoryInfo(directory).Name;
            if (name.Length > 35 || Plugin.Unsafe(name)) name = "开发项目";
            draft.File.name = name;
            draft.Bindings["editor"] = app;
            draft.File.commands.Clear();
            void Add(string title, params string[] kinds) {
                draft.File.commands.Add(new PluginCommand { id = Key(), name = title + " · " + name,
                    steps = kinds.Select(kind => new PluginStep {
                        kind = kind, value = kind == "projectApp" ? "editor" : ""
                    }).ToList() });
            }
            Add("进入工作区", "projectApp", "projectTerminal");
            Add("仅打开项目", "projectApp");
            Add("仅打开终端", "projectTerminal");
            draft.Select(0);
            return draft;
        }

        internal InstalledPlugin SaveCopy()
        {
            var problem = Problem();
            if (problem != null) throw new InvalidDataException(problem);
            return new InstalledPlugin {
                manifest = Json.Read<Plugin>(Json.Write(File), Plugin.Limit),
                bindings = Bindings.Where(pair => File.Slots.Contains(pair.Key)).ToDictionary(pair => pair.Key, pair => pair.Value),
                project = File.LocalOnly ? Project : null
            };
        }

        internal static WorkflowDraft Resume(InstalledPlugin saved)
        {
            var copy = new WorkflowDraft(saved.manifest, saved);
            copy.File.revision = saved.manifest.revision;
            return copy;
        }

        internal void LoadSource(byte[] data)
        {
            var parsed = Plugin.Parse(data);
            if (parsed.id != File.id) Bindings.Clear();
            foreach (var key in Bindings.Keys.Except(parsed.Slots).ToArray()) Bindings.Remove(key);
            Current = parsed.commands.FirstOrDefault(c => c.id == Current.id) ?? parsed.commands[0];
            File = parsed;
        }

        internal void Select(int index) { Current = File.commands[index]; }

        internal void AddCommand()
        {
            if (File.commands.Count >= 12) return;
            Current = new PluginCommand { id = Key(), name = "新动作 " + (File.commands.Count + 1),
                steps = new List<PluginStep> { NewStep("folder") } };
            File.commands.Add(Current);
        }

        internal void RemoveCommand()
        {
            if (File.commands.Count <= 1) return;
            int i = File.commands.IndexOf(Current);
            File.commands.RemoveAt(i);
            Select(Math.Min(i, File.commands.Count - 1));
        }

        internal static PluginStep NewStep(string kind, string previous = "")
        {
            string value;
            switch (kind) {
                case "folder": case "terminal": value = Sector.CommonPath(previous) ? previous : "~/Downloads"; break;
                case "application": value = "editor"; break;
                case "website": value = "https://"; break;
                case "wait": value = "350"; break;
                case "browser": value = ""; break;
                case "script": value = ""; break;
                default: throw new InvalidDataException("不支持此步骤");
            }
            return new PluginStep { kind = kind, value = value };
        }

        internal PluginStep Create(string kind, string previous = "")
        {
            var next = NewStep(kind, previous);
            int n = 1;
            while (next.IsApp && (File.Slots.Contains(next.value) || Bindings.ContainsKey(next.value))) next.value = "app" + n++;
            return next;
        }

        internal void AddStep(string kind)
        {
            if (Current.steps.Count < StepLimits.Count) Current.steps.Add(Create(kind));
        }

        internal void RemoveStep(int index)
        {
            if (Current.steps.Count > 1) Current.steps.RemoveAt(index);
        }

        internal bool Move(int from, int to)
        {
            var steps = Current.steps;
            if (from == to || from < 0 || to < 0 || from >= steps.Count || to >= steps.Count) return false;
            var item = steps[from];
            steps.RemoveAt(from);
            steps.Insert(to, item);
            return true;
        }

        internal string Problem()
        {
            if (string.IsNullOrWhiteSpace(File.name) || File.name.Length > 48 || Plugin.Unsafe(File.name))
                return "请填写 1–48 个字符的插件名称";
            int n = 0;
            foreach (var command in File.commands) {
                string prefix = "动作 " + (++n) + " · ";
                if (string.IsNullOrWhiteSpace(command.name) || command.name.Length > 48 || Plugin.Unsafe(command.name))
                    return prefix + "请填写 1–48 个字符的动作名称";
                int wait = 0;
                for (int i = 0; i < command.steps.Count; ++i) {
                    var step = command.steps[i];
                    if (step.disabled) continue;
                    string at = prefix + "第 " + (i+1) + " 步 · ";
                    try { wait += step.Validate(true); }
                    catch (InvalidDataException error) {
                        if (step.IsScript) return at + error.Message;
                        return at + (step.kind == "website" ? "请输入完整的 HTTPS 网址" :
                            step.kind == "application" ? "应用代号需以小写字母开头，最多 32 位" :
                            step.kind == "wait" ? "等待时长需为 1–30000 的整数" : "请检查参数");
                    }
                    if (wait > StepLimits.Total) return at + "累计等待超过 120 秒";
                }
                var last = command.steps.LastOrDefault(s => !s.disabled);
                if (last == null) return prefix + "请至少启用一步";
                if (last.kind == "wait") return prefix + "最后一步不能是等待";
            }
            try {
                File.Validate(true);
                if (Json.Write(File).Length > Plugin.Limit) return "工作流内容超过 64 KB";
                return null;
            }
            catch (InvalidDataException e) { return e.Message; }
        }

        // Check the two independent bindings even if one cannot be resolved.
        internal IEnumerable<string> ProjectProblems(PluginStep step, string temporaryApp,
            Func<string, bool> fileExists, Func<string, bool> directoryExists)
        {
            if (!step.UsesProject) yield break;
            if (step.IsApp) {
                string app = LocalApp.Canonical(temporaryApp ??
                    (Bindings.TryGetValue(step.value, out var path) ? path : null));
                if (app == null || !fileExists(app)) yield return "请选择有效的本机应用。";
                else if (!SupportsProject(app)) yield return "打开项目仅支持 VS Code 或 Cursor，请更换应用或改为仅启动。";
            }
            if (string.IsNullOrEmpty(Project) || !directoryExists(Project)) yield return "请选择有效的项目目录。";
        }

        internal PluginOperation TrialStep(int index, string selectedApp, Func<string, bool> exists)
        {
            if (index < 0 || index >= Current.steps.Count) throw new InvalidDataException("试运行步骤不存在。");
            return new PluginOperation(Current.steps[index], slot => selectedApp ??
                (Bindings.TryGetValue(slot, out var app) ? app : null), exists, true);
        }
    }
}
