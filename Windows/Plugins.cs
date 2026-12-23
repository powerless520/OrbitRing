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
    [DataContract]
    internal sealed class PluginStep
    {
        [DataMember] public string kind = null;
        [DataMember] public string value = null;

        public int Validate()
        {
            if (value == null || Encoding.UTF8.GetByteCount(value) > 2048 || Plugin.Unsafe(value))
                throw new InvalidDataException("步骤内容为空、过长或包含控制字符。");
            switch (kind) {
                case "website":
                    if (value.StartsWith("https://", StringComparison.OrdinalIgnoreCase) && !value.Any(char.IsWhiteSpace)
                        && Sector.ValidWeb(value)) return 0;
                    break;
                case "browser": if (value == "") return 0; break;
                case "terminal":
                case "folder": if (Sector.CommonPath(value)) return 0; break;
                case "application": if (Plugin.Token(value)) return 0; break;
                case "wait":
                    if (Regex.IsMatch(value, @"\A[1-9][0-9]{0,3}\z") &&
                        int.TryParse(value, out int delay) && delay <= 3000) return delay;
                    break;
            }
            throw new InvalidDataException("不支持的步骤或参数。请检查 " + kind);
        }

        public string Summary => kind == "wait" ? "等待 " + value + " 毫秒" :
            kind == "application" ? "本机应用 · " + value :
            kind == "browser" ? "打开默认浏览器" : Sector.Titles[kind] + "   " + value;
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

        internal static bool Unsafe(string value) =>
            value.Any(c => char.IsControl(c) || Char.GetUnicodeCategory(c) == System.Globalization.UnicodeCategory.Format ||
                c == '\u2028' || c == '\u2029');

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
            .Where(s => s.kind == "application").Select(s => s.value).Distinct();

        public void Validate()
        {
            if (format != "OrbitRingPlugin" || version != 1 || !Identifier(id) || !Caption(name) ||
                revision < 1 || revision > 999999 || commands == null || commands.Count < 1 || commands.Count > 12)
                throw new InvalidDataException("插件格式、标识、名称、修订号或动作数量无效。");
            var ids = new HashSet<string>();
            foreach (var command in commands) {
                if (command == null || !Token(command.id) || !ids.Add(command.id) || !Caption(command.name) ||
                    command.steps == null || command.steps.Count < 1 || command.steps.Count > 8 ||
                    command.steps.Any(s => s == null)) throw new InvalidDataException("动作标识须唯一，每个动作支持 1–8 步。");
                int delay = command.steps.Sum(step => step.Validate());
                if (delay > 5000 || command.steps.Last().kind == "wait")
                    throw new InvalidDataException("每个动作最多等待 5 秒，不能以等待结束。");
            }
        }

        // Reject unrecognized fields before deserialization. Do not accept embedded commands or local bindings.
        private static void Shape(XmlElement node, params string[] fields)
        {
            if (node == null || node.GetAttribute("type") != "object" || node.ChildNodes.Count != fields.Length ||
                fields.Any(field => node[field] == null)) throw new InvalidDataException("插件包含多余或缺失的字段。");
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
            if (source.Take(3).SequenceEqual(new byte[] { 239, 187, 191 })) source = source.Skip(3).ToArray();
            try {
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

        public bool Valid {
            get {
                if (manifest == null || bindings == null) return false;
                try { manifest.Validate(); }
                catch (InvalidDataException) { return false; }
                return bindings.All(kv => manifest.Slots.Contains(kv.Key) && LocalApp.Canonical(kv.Value) != null);
            }
        }

        public List<Sector> Plan(string commandID, Func<string, bool> exists)
        {
            if (!enabled || !Valid) throw new InvalidDataException("插件未启用或内容无效，请在插件管理中检查。");
            var command = manifest.commands.FirstOrDefault(c => c.id == commandID);
            if (command == null) throw new InvalidDataException("找不到此插件动作，请重新绑定。");
            var plan = new List<Sector>();
            foreach (var step in command.steps) {
                string target = step.value;
                if (step.kind == "application" && (!bindings.TryGetValue(step.value, out target) || !exists(target)))
                    throw new InvalidDataException("请先在插件管理中绑定本机应用 · " + step.value);
                plan.Add(new Sector(step.kind, "", target));
            }
            return plan;
        }
    }

    internal static class PluginFlow
    {
        public static async Task Run(Settings settings, string reference, Func<string, bool> exists,
            Action<Sector> dispatch, CancellationToken token)
        {
            if (!Plugin.Reference(reference)) throw new InvalidDataException("请选择插件动作。");
            string[] ids = reference.Split('/');
            var installed = settings.plugins.FirstOrDefault(p => p.manifest.id == ids[0]);
            if (installed == null) throw new InvalidDataException("请先安装对应插件。");
            await Execute(installed.Plan(ids[1], exists), dispatch, token);
        }

        internal static async Task Execute(IList<Sector> steps, Action<Sector> dispatch, CancellationToken token)
        {
            for (int i = 0; i < steps.Count; ++i) {
                token.ThrowIfCancellationRequested();
                var item = steps[i];
                if (item.kind == "wait") await Task.Delay(int.Parse(item.target), token);
                else {
                    try { dispatch(item); }
                    catch (Exception ex) { throw new InvalidOperationException("第 " + (i+1) + " 步失败 · " + ex.Message, ex); }
                    await Task.Yield();
                }
            }
        }
    }
}
