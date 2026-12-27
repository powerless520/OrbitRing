using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

namespace OrbitRing
{
    internal static class StepLimits
    {
        internal const int Count = 32, Delay = 30000, Total = 120000, Parallel = 4;
        internal const int DefaultTimeout = 30, MaxTimeout = 600;
        internal static int ScriptSeconds(int seconds)
        {
            if (seconds < 0 || seconds > MaxTimeout) throw new InvalidDataException("脚本超时需为 1–600 秒。");
            return seconds == 0 ? DefaultTimeout : seconds;
        }
    }

    [DataContract]
    internal sealed class PluginStep
    {
        [DataMember] public string kind = null;
        [DataMember] public string value = null;
        [DataMember(EmitDefaultValue = false)] public bool disabled;
        [DataMember(EmitDefaultValue = false)] public int timeoutSeconds;
        [DataMember(EmitDefaultValue = false)] public FailureMode failure;
        [DataMember(EmitDefaultValue = false)] public int retries;
        [DataMember(EmitDefaultValue = false)] public ScriptOptions options;
        [DataMember(EmitDefaultValue = false)] public string node, after, match;
        [DataMember(EmitDefaultValue = false)] public StepCondition condition;
        [DataMember(EmitDefaultValue = false)] public bool passOutput;
        internal bool ScriptAction => IsScript || kind == LocalScript.Reference;
        internal bool Linked => node != null || after != null || match != null || passOutput || condition != StepCondition.Completed;
        internal bool CustomFailure => failure != FailureMode.Stop || retries != 0;
        internal string FailureLabel => failure == FailureMode.Continue ? "失败时继续" :
            failure == FailureMode.Ask ? "失败时询问" : failure == FailureMode.Retry ?
            "自动重试 " + retries + " 次" : "失败时停止";
        internal void ValidateFailure()
        {
            if (!Enum.IsDefined(typeof(FailureMode), failure) || (kind == "wait" && CustomFailure) ||
                (failure == FailureMode.Retry ? retries < 1 || retries > 5 : retries != 0))
                throw new InvalidDataException("失败处理设置无效，自动重试可选 1–5 次。");
        }
        internal PluginStep Copy()
        {
            var copy = (PluginStep)MemberwiseClone();
            copy.node = null;
            copy.options = options?.Clone();
            return copy;
        }

        public bool IsApp => kind == "application" || kind == "projectApp";
        public bool IsScript => kind == "script" || kind == "scriptFile";
        public bool UsesProject => kind == "projectApp" || kind == "projectFolder" || kind == "projectTerminal";
        public int Validate(bool local = false)
        {
            ValidateFailure();
            if (options != null && (!local || !IsScript)) throw new InvalidDataException("脚本参数仅限本机。");
            options?.Validate();
            if ((disabled && !local) || (timeoutSeconds != 0 && (!local || !IsScript)))
                throw new InvalidDataException("本机步骤设置无效。");
            StepLimits.ScriptSeconds(timeoutSeconds);
            if (local && kind == "script") {
                if (string.IsNullOrWhiteSpace(value) || Encoding.UTF8.GetByteCount(value) > 16384 ||
                    Plugin.Unsafe(value.Replace("\r", "").Replace("\n", "").Replace("\t", "")))
                    throw new InvalidDataException("请填写 16 KB 以内的脚本，不能包含隐藏控制字符。");
                return 0;
            }
            if (value == null || Encoding.UTF8.GetByteCount(value) > 2048 || Plugin.Unsafe(value))
                throw new InvalidDataException("步骤内容为空、过长或包含控制字符。");
            switch (kind) {
                case "scriptFile" when local && value.EndsWith(options?.python == true ? ".py" : ".ps1", StringComparison.OrdinalIgnoreCase) &&
                    Regex.IsMatch(value, @"^[A-Za-z]:\\"): return 0;
                case "projectFolder" when local && value == "":
                case "projectTerminal" when local && value == "": return 0;
                case "projectApp" when local && Plugin.Token(value): return 0;
                case "website":
                    if (value.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && !value.Any(char.IsWhiteSpace)
                        && Sector.ValidWeb(value)) return 0;
                    break;
                case "browser": if (value == "") return 0; break;
                case "terminal":
                case "folder": if (Sector.CommonPath(value)) return 0; break;
                case "application": if (Plugin.Token(value)) return 0; break;
                case "wait":
                    if (Regex.IsMatch(value, @"\A[1-9][0-9]{0,4}\z") &&
                        int.TryParse(value, out int delay) && delay <= StepLimits.Delay) return delay;
                    break;
            }
            throw new InvalidDataException("不支持的步骤或参数。请检查 " + kind);
        }

        public string Summary {
            get {
                if (disabled) return "已停用 · " + (Sector.Titles.TryGetValue(kind, out var caption) ? caption : kind);
                if (IsScript) return "本机脚本 · " + (kind == "script" ? (options?.python == true ? "Python" : "PowerShell") : value);
                if (UsesProject) return kind == "projectApp" ? "打开项目 · " + value :
                    kind == "projectFolder" ? "打开项目目录" : "在项目目录打开终端";
                if (kind == "wait") return "等待 " + value + " 毫秒";
                if (kind == LocalScript.Reference) return "运行本机脚本";
                if (kind == "application") return "本机应用 · " + value;
                if (kind == "browser") return "打开默认浏览器";
                if (kind == "folder" || kind == "terminal") {
                    int index = Array.IndexOf(WorkflowDraft.Folders, value);
                    if (index >= 0) return Sector.Titles[kind] + "   " + WorkflowDraft.FolderNames[index] + "  (" + value + ")";
                }
                return Sector.Titles[kind] + "   " + value;
            }
        }
    }

    // Immutable after preflight. A wait never becomes a launchable wheel sector.
    internal sealed class PluginOperation
    {
        public string Kind { get; }
        public string Target { get; }
        public int Delay { get; }
        internal int? EditorIndex { get; set; }

        internal PluginOperation(Guid scriptId)
        {
            Kind = LocalScript.Reference;
            Target = scriptId.ToString();
        }

        public PluginOperation(PluginStep step, Func<string, string> binding, Func<string, bool> exists, bool local = false)
        {
            Delay = step.Validate(local);
            Kind = step.kind;
            Target = step.value;
            if (!step.IsApp) return;
            Target = LocalApp.Canonical(binding(step.value));
            if (Target == null || !exists(Target))
                throw new InvalidDataException("请先选择有效的本机应用 · " + step.value);
        }
    }

    [DataContract]
    internal sealed class PluginCommand
    {
        [DataMember] public string id = null;
        [DataMember] public string name = null;
        [DataMember] public List<PluginStep> steps = null;
    }

    [DataContract]
    internal sealed class Plugin
    {
        public const int Limit = 65536;
        [DataMember] public string format = null;
        [DataMember] public int version = 0;
        [DataMember] public string id = null;
        [DataMember] public string name = null;
        [DataMember] public int revision = 0;
        [DataMember] public List<PluginCommand> commands = null;

        internal static bool Unsafe(string value)
        {
            for (int i = 0; i < value.Length; i++) {
                char c = value[i];
                if (char.IsControl(c) || c == '\u2028' || c == '\u2029' ||
                    System.Globalization.CharUnicodeInfo.GetUnicodeCategory(value, i) == System.Globalization.UnicodeCategory.Format)
                    return true;
                if (char.IsSurrogate(c)) {
                    if (!char.IsSurrogatePair(value, i)) return true;
                    i++;
                }
            }
            return false;
        }

        internal static bool Token(string value) => value != null && Regex.IsMatch(value, @"\A[a-z][a-z0-9_-]{0,31}\z");
        private static bool Caption(string value) =>
            !string.IsNullOrWhiteSpace(value) && value.Length <= 48 && !Unsafe(value);
        public static bool Identifier(string id) => id != null && id.Length <= 100 && id.Contains(".") && id.Split('.').All(Token);
        public static bool Reference(string target)
        {
            var parts = (target ?? "").Split('/');
            return parts.Length == 2 && Identifier(parts[0]) && Token(parts[1]);
        }
        public IEnumerable<string> Slots => commands.SelectMany(c => c.steps)
            .Where(s => s.IsApp).Select(s => s.value).Distinct();
        public bool LocalOnly => commands?.Any(c => c?.steps?.Any(s => s != null &&
            (s.IsScript || s.UsesProject || s.disabled || s.timeoutSeconds != 0 || s.CustomFailure || s.Linked || s.options != null)) == true) == true;

        [DataContract]
        private sealed class PlanRequest
        {
            [DataMember] public Plugin manifest;
            [DataMember] public string command;
        }

        internal List<PluginStep> Steps(string commandID)
        {
            if (RustCore.Enabled && !LocalOnly) {
                var request = new PlanRequest { manifest = this, command = commandID };
                var bytes = RustCore.Config(RustCore.ConfigOp.PlanCommand, Json.Write(request));
                return Json.Read<List<PluginStep>>(bytes, Limit);
            }
            Validate(true);
            var command = commands.FirstOrDefault(c => c.id == commandID);
            if (command == null) throw new InvalidDataException("找不到此插件动作，请重新绑定。");
            return command.steps.Where(s => !s.disabled).ToList();
        }

        public void Validate() => Validate(false);

        public void Validate(bool local)
        {
            if (LocalOnly && !local) throw new InvalidDataException("含本机步骤或自定义失败策略，无法导出为插件 v1。");
            if (RustCore.Enabled && !LocalOnly) {
                RustCore.Config(RustCore.ConfigOp.EncodePlugin, Json.Write(this));
                return;
            }
            if (format != "OrbitRingPlugin" || version != 1 || !Identifier(id) || !Caption(name) ||
                revision < 1 || revision > 999999 || commands == null || commands.Count < 1 || commands.Count > 12)
                throw new InvalidDataException("插件格式、标识、名称、修订号或动作数量无效。");
            var ids = new HashSet<string>();
            foreach (var command in commands) {
                if (command == null || !Token(command.id) || !ids.Add(command.id) || !Caption(command.name) ||
                    command.steps == null || command.steps.Count < 1 || command.steps.Count > StepLimits.Count ||
                    command.steps.Any(s => s == null)) throw new InvalidDataException("动作标识须唯一，每个动作支持 1–32 步。");
                StepGraph.Validate(command.steps);
                var active = command.steps.Where(s => !s.disabled).ToList();
                if (active.Count == 0) throw new InvalidDataException("每个动作至少启用一步。");
                int delay = active.Sum(step => step.Validate(local));
                if (delay > StepLimits.Total || active.Last().kind == "wait")
                    throw new InvalidDataException("每个动作最多等待 120 秒，不能以等待结束。");
            }
        }

        // Reject unrecognized fields before deserialization. Do not accept embedded commands or local bindings.
        internal static void Shape(XmlElement node, params string[] fields)
        {
            if (node == null || node.GetAttribute("type") != "object" || node.ChildNodes.Count != fields.Length ||
                fields.Any(field => node[field] == null)) throw new InvalidDataException("配置包含多余或缺失的字段。");
            foreach (string field in fields) {
                var member = node[field];
                var type = field == "revision" || field == "version" ? "number" :
                    field == "steps" || field == "commands" ? "array" : "string";
                if (member.GetAttribute("type") != type)
                    throw new InvalidDataException("字段类型错误 · " + field);
            }
        }

        public static Plugin Parse(byte[] source)
        {
            if (source == null || source.Length == 0 || source.Length > Limit)
                throw new InvalidDataException("插件文件应为 1 到 65536 字节。");
            try {
                if (RustCore.Enabled)
                    return Json.Read<Plugin>(RustCore.Config(RustCore.ConfigOp.ReadPlugin, source), Limit);
                if (source.Take(3).SequenceEqual(new byte[] { 239, 187, 191 })) source = source.Skip(3).ToArray();
                var document = new XmlDocument { XmlResolver = null };
                using (var reader = JsonReaderWriterFactory.CreateJsonReader(source,
                    new XmlDictionaryReaderQuotas { MaxDepth = 10, MaxStringContentLength = Limit, MaxArrayLength = 128 }))
                    document.Load(reader);
                var root = document.DocumentElement;
                Shape(root, "format", "version", "id", "name", "revision", "commands");
                foreach (XmlElement action in root["commands"].ChildNodes) {
                    Shape(action, "id", "name", "steps");
                    foreach (XmlElement step in action["steps"].ChildNodes) Shape(step, "kind", "value");
                }
                var plugin = Json.Read<Plugin>(source, Limit);
                plugin.Validate();
                return plugin;
            } catch (Exception ex) when (ex is XmlException || ex is SerializationException || ex is ArgumentException) {
                throw new InvalidDataException("请检查插件 JSON 格式。");
            }
        }

        public static Plugin Read(string path)
        {
            using (var file = File.OpenRead(path))
            using (var reader = new BinaryReader(file)) return Parse(reader.ReadBytes(Limit + 1));
        }

        public byte[] Export()
        {
            if (LocalOnly) throw new InvalidDataException("含本机步骤或自定义失败策略，无法导出为插件 v1。");
            if (RustCore.Enabled) return RustCore.Config(RustCore.ConfigOp.EncodePlugin, Json.Write(this));
            Validate();
            var bytes = Json.Write(this);
            if (bytes.Length > Limit) throw new InvalidDataException("导出内容超过 64 KB。");
            return bytes;
        }

        public string EditableSource()
        {
            var json = Encoding.UTF8.GetString(Export());
            var result = new StringBuilder();
            bool quoted = false, escaped = false;
            int indent = 0;
            void NewLine() { result.AppendLine().Append(' ', indent * 2); }
            foreach (char c in json) {
                if (quoted) {
                    result.Append(c);
                    if (escaped) escaped = false;
                    else if (c == '\\') escaped = true;
                    else if (c == '"') quoted = false;
                } else if (c == '"') { quoted = true; result.Append(c); }
                else if (c == '{' || c == '[') { result.Append(c); indent++; NewLine(); }
                else if (c == '}' || c == ']') { indent--; NewLine(); result.Append(c); }
                else if (c == ',') { result.Append(c); NewLine(); }
                else if (c == ':') result.Append(": ");
                else result.Append(c);
            }
            string formatted = result.ToString();
            return Encoding.UTF8.GetByteCount(formatted) <= Limit ? formatted : json;
        }
    }

    [DataContract]
    internal sealed class InstalledPlugin
    {
        [DataMember] public Plugin manifest;
        [DataMember] public bool enabled;
        [DataMember] public Dictionary<string, string> bindings = new Dictionary<string, string>();
        [DataMember(EmitDefaultValue = false)] public string project;

        public bool Valid {
            get {
                if (manifest == null || bindings == null) return false;
                try { manifest.Validate(true); }
                catch (InvalidDataException) { return false; }
                return ValidBindings;
            }
        }

        private bool ValidBindings => bindings != null &&
            bindings.All(kv => manifest.Slots.Contains(kv.Key) && LocalApp.Canonical(kv.Value) != null);

        public List<PluginOperation> Plan(string commandID, Func<string, bool> exists)
        {
            if (!enabled || manifest == null) throw new InvalidDataException("插件未启用或内容无效，请在插件管理中检查。");
            var steps = manifest.Steps(commandID);
            if (!ValidBindings) throw new InvalidDataException("本机应用绑定无效，请重新选择。");
            // Materialize every target now. No partial dispatch if a later slot is missing.
            return steps.Select(step => new PluginOperation(step,
                slot => bindings.TryGetValue(slot, out var path) ? path : null, exists, true)).ToList();
        }
    }

    internal static class PluginFlow
    {
        public static async Task Run(Settings settings, string reference, Func<string, bool> exists,
            Action<Sector> dispatch, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            if (!Plugin.Reference(reference)) throw new InvalidDataException("请选择插件动作。");
            string[] ids = reference.Split('/');
            var installed = settings.plugins.FirstOrDefault(p => p.manifest.id == ids[0]);
            if (installed == null) throw new InvalidDataException("请先安装对应插件。");
            await Execute(installed.Plan(ids[1], exists), dispatch, token);
        }

        internal static Task Execute(IReadOnlyList<PluginOperation> steps, Action<Sector> dispatch, CancellationToken token,
                                     int startingAt = 0) =>
            ExecuteAsync(steps, item => { dispatch(item); return Task.CompletedTask; }, token, startingAt);

        internal static async Task ExecuteAsync(IReadOnlyList<PluginOperation> steps, Func<Sector, Task> dispatch,
            CancellationToken token, int startingAt = 0, Action<int> onStep = null)
        {
            if (steps.Count < 1 || steps.Count > StepLimits.Count) throw new InvalidDataException("工作流步骤数量无效。");
            var state = new RustCore.Workflow { Count = (uint)steps.Count };
            while (state.Index < state.Count) {
                uint index = state.Index;
                var item = steps[(int)index];
                int delay = item.Delay;
                try {
                    token.ThrowIfCancellationRequested();
                    onStep?.Invoke((int)index);
                    if (RustCore.Enabled) {
                        state = RustCore.Advance(state, RustCore.Event.Begin, index, (uint)delay);
                        if (state.Phase != (delay > 0 ? RustCore.Phase.Waiting : RustCore.Phase.Opening))
                            throw new InvalidDataException("工作流步骤状态无效。");
                    }
                    if (delay > 0) await Task.Delay(delay, token);
                    else {
                        await dispatch(new Sector(item.Kind, "", item.Target));
                        await Task.Yield();
                    }
                    token.ThrowIfCancellationRequested();
                } catch (OperationCanceledException) {
                    if (RustCore.Enabled) RustCore.Advance(state, RustCore.Event.Cancel, index);
                    throw;
                } catch (Exception ex) {
                    if (RustCore.Enabled) state = RustCore.Advance(state, RustCore.Event.Failure, index);
                    throw new InvalidOperationException("第 " + ((item.EditorIndex ?? (startingAt + (int)state.Index)) + 1) + " 步失败 · " + ex.Message, ex);
                }
                if (!RustCore.Enabled) { state.Index++; continue; }
                state = RustCore.Advance(state, RustCore.Event.Success, index);
                if (state.Phase == RustCore.Phase.Complete && state.Index == state.Count) return;
                if (state.Phase != RustCore.Phase.Ready || state.Index != index + 1)
                    throw new InvalidDataException("工作流状态无效，已停止。");
            }
        }
    }
}
