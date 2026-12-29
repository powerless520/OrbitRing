using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

namespace OrbitRing
{
    // Only this part can travel between users. Device bindings, clipboard consent
    // and hotkeys are never taken from a shared file or an assistant's answer.
    [DataContract]
    internal sealed class SceneRecipe
    {
        [DataMember] public string format = "OrbitRingScene";
        [DataMember] public int version = 1;
        [DataMember] public string name;
        [DataMember] public List<PluginStep> steps = new List<PluginStep>();
        [DataMember] public string text = "";

        public IEnumerable<string> Slots => steps.Where(s => s.kind == "application").Select(s => s.value).Distinct();

        internal bool HasScripts => steps?.Any(s => s?.kind == LocalScript.Reference) == true;
        internal bool LocalOnly => HasScripts || steps?.Any(s => s != null && (s.disabled || s.timeoutSeconds != 0 || s.CustomFailure || s.Linked || s.options != null)) == true;
        internal PluginStep LastEnabled => steps.LastOrDefault(s => !s.disabled);

        public void Validate() => Validate(false);

        internal void Validate(bool local)
        {
            if (LocalOnly && !local) throw new InvalidDataException("含本机步骤、流程连线或自定义失败策略的场景仅限本机。");
            if (RustCore.SupportsScenes && !LocalOnly) {
                RustCore.Config(RustCore.ConfigOp.EncodeScene, Json.Write(this), validateOnly: true);
                return;
            }
            if (format != "OrbitRingScene" || version != 1) throw new InvalidDataException("需要 OrbitRingScene 版本 1。");
            if (string.IsNullOrWhiteSpace(name) || name.Length > 32 || Plugin.Unsafe(name))
                throw new InvalidDataException("场景名称需要 1–32 个字符。");
            if (text == null || text.Length > 4000 || Plugin.Unsafe(text.Replace("\r", "").Replace("\n", "").Replace("\t", "")))
                throw new InvalidDataException("模板最多 4000 字，不能包含隐藏控制字符。");
            if (steps == null || steps.Count < 1 || steps.Count > StepLimits.Count || steps.Any(s => s == null))
                throw new InvalidDataException("每个场景需要 1–32 步。");
            int delay = 0;
            StepGraph.Validate(steps);
            if (LastEnabled == null) throw new InvalidDataException("请至少启用一个步骤。");
            for (int i = 0; i < steps.Count; i++) {
                steps[i].ValidateFailure();
                if (steps[i].disabled) continue;
                if (steps[i].kind == LocalScript.Reference) {
                    if (!Guid.TryParseExact(steps[i].value, "D", out _))
                        throw new InvalidDataException("第 " + (i + 1) + " 步 · 请选择本机脚本。");
                    continue;
                }
                try { delay += steps[i].Validate(); }
                catch (InvalidDataException e) { throw new InvalidDataException("第 " + (i + 1) + " 步 · " + e.Message); }
            }
            if (delay > StepLimits.Total || LastEnabled.kind == "wait")
                throw new InvalidDataException("累计等待不能超过 120 秒，末步不能是等待。");
            if (Json.Write(this).Length > Plugin.Limit) throw new InvalidDataException("场景不能超过 64 KB。");
        }

        internal byte[] Encoded()
        {
            if (LocalOnly) throw new InvalidDataException("含本机步骤、流程连线或自定义失败策略的场景仅限本机。");
            if (RustCore.SupportsScenes) return RustCore.Config(RustCore.ConfigOp.EncodeScene, Json.Write(this));
            Validate();
            return Json.Write(this);
        }

        public string Export() => Encoding.UTF8.GetString(Encoded());

        public static string Unwrap(string source)
        {
            string input = (source ?? "").Trim().TrimStart('\uFEFF').Trim();
            if (input.StartsWith("```", StringComparison.Ordinal) && input.EndsWith("```", StringComparison.Ordinal)) {
                int first = input.IndexOf('\n');
                if (first > 0 && first < input.Length - 4)
                    input = input.Substring(first + 1, input.Length - first - 4).Trim();
            }
            return input;
        }

        public static SceneRecipe Parse(string input)
        {
            var data = Encoding.UTF8.GetBytes(Unwrap(input));
            if (data.Length == 0 || data.Length > Plugin.Limit) throw new InvalidDataException("请粘贴 64 KB 以内的场景 JSON。");
            try {
                if (RustCore.SupportsScenes)
                    return Json.Read<SceneRecipe>(RustCore.Config(RustCore.ConfigOp.ReadScene, data), Plugin.Limit);
                var document = new XmlDocument { XmlResolver = null };
                using (var reader = JsonReaderWriterFactory.CreateJsonReader(data,
                    new XmlDictionaryReaderQuotas { MaxDepth = 10, MaxStringContentLength = Plugin.Limit }))
                    document.Load(reader);
                var root = document.DocumentElement;
                Plugin.Shape(root, "format", "version", "name", "steps", "text");
                foreach (XmlElement step in root["steps"].ChildNodes) Plugin.Shape(step, "kind", "value");
                var recipe = Json.Read<SceneRecipe>(data, Plugin.Limit);
                recipe.Validate();
                return recipe;
            } catch (Exception e) when (e is SerializationException || e is XmlException ||
                                        e is FormatException || e is ArgumentException || e is OverflowException) {
                throw new InvalidDataException("无法解析场景，请检查 JSON 或让 AI 重新生成。", e);
            }
        }

        private static SceneRecipe Template(string name, string text, params string[] actions)
        {
            var recipe = new SceneRecipe { name = name, text = text };
            for (int i = 0; i < actions.Length; i += 2)
                recipe.steps.Add(new PluginStep { kind = actions[i], value = actions[i + 1] });
            return recipe;
        }

        public static SceneRecipe[] Templates() => new[] {
            Template("开始开发", "请先梳理今天的开发目标，列出需要验证的功能和回归测试。",
                "folder", "~/Documents", "terminal", "~/Documents", "website", "https://github.com/"),
            Template("专注学习", "请根据今天的学习主题出三道由浅入深的问题，等我回答后再讲解。",
                "website", "https://learn.microsoft.com/zh-cn/", "folder", "~/Documents"),
            Template("日常办公", "今日重点\n1. \n2. \n3. \n需要跟进的事项\n",
                "website", "https://outlook.office.com/", "website", "https://calendar.google.com/", "folder", "~/Documents"),
            Template("设计灵感", "请从版式、配色和可读性三个角度分析这份设计。",
                "website", "https://www.figma.com/", "website", "https://www.behance.net/"),
            Template("AI 工作台", "请先问清楚我的目标、限制和交付形式，再给出两个可行方案。",
                "website", "https://chatgpt.com/", "website", "https://claude.ai/")
        };
    }

    internal sealed class SceneCheck
    {
        public string SceneId { get; }
        private readonly List<PluginOperation> operations = new List<PluginOperation>();
        // Step numbers match the editor. Never expose a partially checked plan.
        private readonly SortedDictionary<int, string> issues = new SortedDictionary<int, string>();
        public IReadOnlyDictionary<int, string> Issues => issues;
        public string Summary => issues.Count == 0 ? "本机检查通过，未运行任何步骤。"
            : "第 " + string.Join("、", issues.Keys) + " 步需要处理，未运行任何步骤。";

        public SceneCheck(Scene scene, Func<string, bool> exists, Func<PluginOperation, string> inspect = null,
            CancellationToken token = default)
        {
            scene.Validate();
            SceneId = scene.id;
            var checks = Enumerable.Repeat(-2, scene.recipe.steps.Count).ToArray();
            var candidates = new Dictionary<int, PluginOperation>();
            for (int index = 0; index < scene.recipe.steps.Count; index++) {
                token.ThrowIfCancellationRequested();
                var step = scene.recipe.steps[index];
                if (step.disabled) continue;
                checks[index] = -1;
                try {
                    var operation = step.kind == LocalScript.Reference
                        ? new PluginOperation(Guid.Parse(step.value))
                        : new PluginOperation(step, slot => scene.bindings.TryGetValue(slot, out string path) ? path : null, exists);
                    operation.EditorIndex = index;
                    string issue = inspect?.Invoke(operation);
                    if (issue != null) issues.Add(index + 1, issue);
                    else {
                        candidates.Add(index + 1, operation);
                        checks[index] = operation.Delay;
                    }
                } catch (InvalidDataException e) { issues.Add(index + 1, e.Message); }
            }
            token.ThrowIfCancellationRequested();
            int[] order = Order(checks);
            if (issues.Count > 0) {
                if (!order.SequenceEqual(issues.Keys.Select(i => -i))) throw new InvalidDataException("场景预检结果无效。");
                return;
            }
            if (order.Length == 0 || !order.SequenceEqual(candidates.Keys.OrderBy(i => i)))
                throw new InvalidDataException("场景步骤顺序无效。");
            operations.AddRange(order.Select(i => candidates[i]));
        }

        internal static int[] Order(int[] checks)
        {
            if (RustCore.SupportsPlan) return Json.Read<int[]>(RustCore.Config(RustCore.ConfigOp.PlanScene, Json.Write(checks)), 512);
            if (checks.Length < 1 || checks.Length > 32 || checks.Any(n => n < -2 || n > 30000) ||
                checks.All(n => n == -2) || checks.Where(n => n > 0).Sum() > 120000)
                throw new InvalidDataException("场景步骤无效。");
            var rows = Enumerable.Range(1, checks.Length);
            return checks.Contains(-1) ? rows.Where(i => checks[i-1] == -1).Select(i => -i).ToArray()
                : rows.Where(i => checks[i-1] >= 0).ToArray();
        }

        public List<PluginOperation> Plan()
        {
            if (Issues.Count != 0) throw new InvalidDataException(Issues.First().Value);
            return operations;
        }
    }

    internal enum SceneMode { Serial, Parallel, Mixed }

    internal static class SceneFlow
    {
        internal static readonly string[] Labels = { "串行", "并行", "混合" };
        internal static string Description(SceneMode mode, bool prefill)
        {
            if (mode == SceneMode.Serial) return "逐步打开并尝试置前，适合有先后依赖的操作。";
            if (prefill) return "同组并行，等待可分组。预填应用始终最后单独打开。";
            return mode == SceneMode.Mixed ? "每批最多并行 4 项，最后一步单独执行并尝试置前。"
                : "每批最多并行 4 项。添加等待可分组。";
        }

        // Keep the original workflow (including Rust state transitions) for serial scenes.
        // Each concurrent operation gets its own workflow state and original step number.
        internal static async Task ExecuteAsync(Scene scene, IReadOnlyList<PluginOperation> plan,
            Func<int, Sector, bool, Task> dispatch, CancellationToken token, Action<int, int> progress)
        {
            if (scene.executionMode == SceneMode.Serial) {
                int current = 0;
                await PluginFlow.ExecuteAsync(plan, item => dispatch(current, item, false), token,
                    onStep: index => { current = index; progress(index, index); });
                return;
            }
            int limit = RustCore.SupportsAutomation
                ? RustCore.Decision(RustCore.ConfigOp.ParallelEnd, (int)scene.executionMode, scene.prefill, plan.Count)
                : plan.Count - (scene.executionMode == SceneMode.Mixed || scene.prefill ? 1 : 0);
            for (int start = 0; start < plan.Count;) {
                token.ThrowIfCancellationRequested();
                int end = start + 1;
                // Script steps run alone, after all preceding launches have settled.
                bool CanGroup(int i)
                {
                    var step = scene.recipe.steps[plan[i].EditorIndex ?? i];
                    return plan[i].Delay == 0 && plan[i].Kind != LocalScript.Reference && !step.Linked && !step.CustomFailure;
                }
                if (CanGroup(start))
                    while (end < limit && CanGroup(end)) end++;
                progress(start, end - 1);
                var batch = new List<Task>();
                var apps = new HashSet<string>(LocalApp.Comparer);
                bool concurrent = end - start > 1;
                for (int i = start; i < end; i++) {
                    if (token.IsCancellationRequested) {
                        await Task.WhenAll(batch);
                        token.ThrowIfCancellationRequested();
                    }
                    int index = i;
                    var step = plan[index];
                    if (scene.reuseApps && step.Kind == "application" && !apps.Add(step.Target)) continue;
                    batch.Add(PluginFlow.ExecuteAsync(new[] { step },
                        item => dispatch(index, item, concurrent), token, index));
                    if (batch.Count == StepLimits.Parallel) {
                        await Task.WhenAll(batch);
                        batch.Clear();
                    }
                }
                await Task.WhenAll(batch);
                start = end;
            }
        }
    }

    [DataContract]
    internal sealed class Scene
    {
        [DataMember] public string id = Guid.NewGuid().ToString();
        [DataMember] public SceneRecipe recipe;
        [DataMember] public Dictionary<string, string> bindings = new Dictionary<string, string>();
        [DataMember] public int shortcut;
        [DataMember] public bool copyText;
        [DataMember] public bool prefill;
        // Old settings without this member retain their launch-a-new-process behavior.
        [DataMember] public bool reuseApps = true;
        // Local preference only. Shared recipes and legacy settings default to serial.
        [DataMember(EmitDefaultValue = false)] public SceneMode executionMode;
        public static string ShortcutName(int number) => number == 0 ? "未设置" : "Ctrl + Alt + " + number;

        public Scene Snapshot()
        {
            return Json.Read<Scene>(Json.Write(this), Settings.MaxBytes);
        }

        public void Validate()
        {
            if (!Guid.TryParse(id, out _) || recipe == null || shortcut < 0 || shortcut > 9 || bindings == null ||
                !Enum.IsDefined(typeof(SceneMode), executionMode))
                throw new InvalidDataException("场景设置无效。");
            recipe.Validate(local: true);
            if (bindings.Any(p => !recipe.Slots.Contains(p.Key) || LocalApp.Canonical(p.Value) == null))
                throw new InvalidDataException("请选择有效的本机应用。");
            if (prefill && (copyText || recipe.LastEnabled.kind != "application" ||
                !bindings.ContainsKey(recipe.LastEnabled.value) || string.IsNullOrWhiteSpace(recipe.text) ||
                recipe.text.Any(char.IsControl)))
                throw new InvalidDataException("预填需要单行文字，末步需选择本机应用。");
        }

        public List<PluginOperation> Plan(Func<string, bool> exists) => new SceneCheck(this, exists).Plan();

        public static void ValidateAll(IEnumerable<Scene> scenes)
        {
            var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var hotkeys = new HashSet<int>();
            foreach (var scene in scenes) {
                if (scene == null || !ids.Add(scene.id)) throw new InvalidDataException("场景标识重复或缺失。");
                scene.Validate();
                if (scene.shortcut != 0 && !hotkeys.Add(scene.shortcut)) throw new InvalidDataException("场景快捷键重复。");
            }
        }
    }
}
