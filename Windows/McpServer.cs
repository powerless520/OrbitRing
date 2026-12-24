using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Web.Script.Serialization;

namespace OrbitRing
{
    // The stdio process has no Settings instance. All tool calls go through the running desktop.
    internal static class McpServer
    {
        private const int MaxLine = 4 * 1024 * 1024;
        private static JavaScriptSerializer Serializer() =>
            new JavaScriptSerializer { MaxJsonLength = MaxLine, RecursionLimit = 24 };
        internal static string Encode(object value) => Serializer().Serialize(value);

        private static object Tool(string name, string description, string argument = null)
        {
            var properties = new Dictionary<string, object>();
            if (argument != null) properties[argument] = new { type = "string", minLength = 1 };
            return new { name, description, inputSchema = new {
                type = "object", properties, required = properties.Keys.ToArray(), additionalProperties = false
            } };
        }

        private static readonly object[] Tools = {
            Tool("get_capabilities", "返回 OrbitRing 格式、限制及示例。"),
            Tool("list_scenes", "需单独授权。仅列出场景名称、步数及待绑定数量。"),
            Tool("preview_config", "传入场景或跨平台轮盘 JSON 字符串，或 orbitring:// 导入链接。在桌面批准后返回 draft_id，不写设置。", "json"),
            Tool("apply_config", "保存用户已批准的副本。仅传入 preview_config 返回的 draft_id，五分钟内有效一次。", "draft_id")
        };

        internal static string Capabilities() => Encode(new {
            platform = "windows", version = Product.Version, maxBytes = Archive.Limit, maxLinkLength = ImportLink.Limit,
            scene = new { format = "OrbitRingScene", version = 1, maxBytes = Plugin.Limit,
                maxName = 32, maxText = 4000, steps = "1-8", waitMs = "1-3000, total <= 5000, never last",
                actions = WorkflowDraft.Kinds, website = "HTTPS", application = "local slot [a-z][a-z0-9_-]{0,31}",
                example = SceneRecipe.Templates()[1].Export() },
            wheel = new { format = "OrbitRing", version = 7, maxName = 24, sectors = "3-8", layers = 2,
                actions = Sector.Titles.Keys.Except(new[] { "scene", "plugin", "application" }).ToArray(),
                example = ImportDraft.Utf8.GetString(Archive.Export(Profile.Default())) },
            folders = new[] { "~", "~/Desktop", "~/Documents", "~/Downloads" },
            policy = "Copy only. No execution. Device bindings, hotkeys and delivery permissions stay local."
        });

        private static object Call(Dictionary<string, object> parameters)
        {
            string method = Value(parameters, "name") as string;
            var args = Value(parameters, "arguments") as Dictionary<string, object>;
            if (parameters.ContainsKey("arguments") && args == null) throw new ArgumentException();
            string key;
            switch (method) {
                case "get_capabilities": case "list_scenes": key = null; break;
                case "preview_config": key = "json"; break;
                case "apply_config": key = "draft_id"; break;
                default: throw new ArgumentException();
            }
            string value = key == null ? "" : Value(args, key) as string;
            if ((args?.Count ?? 0) != (key == null ? 0 : 1) || (key != null && string.IsNullOrEmpty(value)))
                throw new ArgumentException();
            if (ImportDraft.Utf8.GetByteCount(value) > Archive.Limit)
                return Content("配置超过 512 KB。", true);
            try {
                var response = LocalBridge.Send(method, value);
                return Content(response.Substring(1), response[0] != '+');
            } catch (Exception) {
                return Content("无法连接，请打开同一路径的 OrbitRing 并在「AI 助手」中启用 MCP。", true);
            }
        }

        private static object Content(string text, bool error) =>
            new { content = new[] { new { type = "text", text } }, isError = error };

        private static object Value(Dictionary<string, object> map, string key) =>
            map != null && map.TryGetValue(key, out var value) ? value : null;

        private static string Error(object id, int code, string message) =>
            Encode(new { jsonrpc = "2.0", id, error = new { code, message } });

        private static string Handle(string line, ref bool initialized)
        {
            Dictionary<string, object> request;
            try { request = Serializer().DeserializeObject(line) as Dictionary<string, object>; }
            catch (Exception) { return Error(null, -32700, "Parse error"); }
            object id = Value(request, "id");
            string method = Value(request, "method") as string;
            if (Value(request, "jsonrpc") as string != "2.0" || method == null ||
                (request.ContainsKey("id") && !(id is string || id is int || id is long)))
                return Error(null, -32600, "Invalid request");
            if (id == null) return null;
            var parameters = Value(request, "params") as Dictionary<string, object>;
            object result;
            switch (method) {
                case "initialize":
                    if (!(Value(parameters, "protocolVersion") is string)) return Error(id, -32602, "Missing protocolVersion");
                    initialized = true;
                    result = new { protocolVersion = "2025-06-18", capabilities = new { tools = new { } },
                        serverInfo = new { name = "OrbitRing", version = Product.Version } };
                    break;
                case "ping": result = new { }; break;
                case "tools/list" when initialized: result = new { tools = Tools }; break;
                case "tools/call" when initialized:
                    try { result = Call(parameters); }
                    catch (ArgumentException) { return Error(id, -32602, "Invalid tool name or arguments"); }
                    break;
                default: return Error(id, -32601, "Method unavailable");
            }
            return Encode(new { jsonrpc = "2.0", id, result });
        }

        public static int Run()
        {
            bool initialized = false;
            try {
                using (var input = new StreamReader(Console.OpenStandardInput(), ImportDraft.Utf8, false))
                using (var output = new StreamWriter(Console.OpenStandardOutput(), ImportDraft.Utf8) { AutoFlush = true, NewLine = "\n" }) {
                    var line = new System.Text.StringBuilder();
                    int c;
                    while ((c = input.Read()) >= 0) {
                        if (c != '\n') {
                            if (line.Length < MaxLine) line.Append((char)c);
                            continue;
                        }
                        var reply = line.Length == MaxLine ? Error(null, -32600, "Message too large") :
                            Handle(line.ToString(), ref initialized);
                        line.Clear();
                        if (reply != null) output.WriteLine(reply);
                    }
                }
                return 0;
            } catch (Exception) { return 1; }
        }
    }
}
