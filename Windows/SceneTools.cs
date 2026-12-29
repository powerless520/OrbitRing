using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace OrbitRing
{
    internal static class SceneTools
    {
        internal const string Example = "先打开文档目录，然后等待1秒，再打开浏览器";

        internal static IEnumerable<SceneRecipe> Examples()
        {
            var assembly = typeof(SceneTools).Assembly;
            foreach (string name in assembly.GetManifestResourceNames()
                .Where(s => s.StartsWith("Scenes.", StringComparison.Ordinal)).OrderBy(s => s, StringComparer.Ordinal)) {
                using (var stream = assembly.GetManifestResourceStream(name))
                using (var reader = new StreamReader(stream, Encoding.UTF8))
                    yield return SceneRecipe.Parse(reader.ReadToEnd());
            }
        }

        internal static string Guidance(SceneRecipe recipe)
        {
            var lines = new List<string>();
            if (recipe.Slots.Any()) lines.Add("保存后请绑定本机应用 · " + string.Join("、", recipe.Slots));
            if (recipe.steps.Any(s => s.kind == "folder" || s.kind == "terminal"))
                lines.Add("需能访问目标目录，请检查目录权限。");
            if (recipe.steps.Any(s => s.kind == "website" || s.kind == "browser"))
                lines.Add("主动运行时使用默认浏览器，访问网页需要网络。");
            lines.Add("预览、编辑和保存不会执行步骤。文本默认仅手动复制。");
            return string.Join("\n", lines);
        }

        internal static SceneRecipe Draft(string text)
        {
            if (text.Length > 2048) throw new InvalidDataException("请将描述缩短到 2048 字符以内。");
            var parts = Regex.Split(text, @"[，,、；;\n。]|然后|接着|最后|再")
                .Select(s => s.Trim()).Where(s => s != "").ToList();
            if (parts.Count < 1 || parts.Count > 32) throw new InvalidDataException("场景需要 1–32 个步骤。");
            var paths = new Dictionary<string, string> {
                ["主目录"] = "~", ["下载"] = "~/Downloads", ["下载目录"] = "~/Downloads", ["下载文件夹"] = "~/Downloads",
                ["文档"] = "~/Documents", ["文档目录"] = "~/Documents", ["文档文件夹"] = "~/Documents", ["桌面"] = "~/Desktop"
            };
            var roles = new Dictionary<string, string> {
                ["编辑器"] = "editor", ["笔记"] = "notes", ["聊天工具"] = "chat", ["邮件"] = "mail"
            };
            var recipe = new SceneRecipe { name = "本地草稿" };
            void Add(string kind, string value) => recipe.steps.Add(new PluginStep { kind = kind, value = value });
            foreach (string part in parts) {
                string token = Regex.Replace(part, @"^(请)?(先)?(打开|启动|访问)?\s*", "");
                var wait = Regex.Match(token, @"^等待[ ]*([1-9][0-9]{0,4})[ ]*(毫秒|秒)$");
                if (paths.TryGetValue(token, out string path)) Add("folder", path);
                else if (token == "终端" || token == "命令行") Add("terminal", "~");
                else if (token == "浏览器" || token == "默认浏览器") Add("browser", "");
                else if (roles.TryGetValue(token, out string role)) Add("application", role);
                else if (token.StartsWith("https://", StringComparison.Ordinal) && token.All(c => c <= 127) &&
                         !token.Contains("?") && !token.Contains("#") && ProjectWheel.ValidDocument(token)) Add("website", token);
                else if (wait.Success) Add("wait", (int.Parse(wait.Groups[1].Value) * (wait.Groups[2].Value == "秒" ? 1000 : 1)).ToString());
                else throw new InvalidDataException("第 " + (recipe.steps.Count + 1) + " 项无法识别。试试「" + Example +
                    "」。可用编辑器、终端、下载、桌面或不含参数的 HTTPS 网址。");
            }
            return SceneRecipe.Parse(recipe.Export());
        }
    }
}
