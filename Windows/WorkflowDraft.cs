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
        internal static readonly string[] Folders = { "~", "~/Desktop", "~/Documents", "~/Downloads" };
        internal Plugin File { get; private set; }
        internal PluginCommand Current { get; private set; }
        private static string Key() => "a" + Guid.NewGuid().ToString("N").Substring(0, 16);

        internal WorkflowDraft(Plugin original = null)
        {
            if (original == null) {
                File = new Plugin { id = "local." + Key(), format = "OrbitRingPlugin", version = 1,
                    name = "我的工作台", revision = 1, commands = new List<PluginCommand>() };
                AddCommand();
                Current.name = "进入工作";
                Current.steps.Add(NewStep("wait"));
                Current.steps.Add(NewStep("terminal"));
            } else {
                File = Plugin.Parse(original.Export());
                File.revision = Math.Min(999999, File.revision + 1);
                Current = File.commands[0];
            }
        }

        internal void LoadSource(byte[] data)
        {
            var parsed = Plugin.Parse(data);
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
                default: throw new InvalidDataException("不支持此步骤");
            }
            return new PluginStep { kind = kind, value = value };
        }

        internal void AddStep(string kind)
        {
            if (Current.steps.Count < 8) Current.steps.Add(NewStep(kind));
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
                    string at = prefix + "第 " + (i+1) + " 步 · ";
                    try { wait += step.Validate(); }
                    catch (InvalidDataException) {
                        return at + (step.kind == "website" ? "请输入完整的 HTTPS 网址" :
                            step.kind == "application" ? "应用代号需以小写字母开头，最多 32 位" :
                            step.kind == "wait" ? "等待时长需为 1–3000 的整数" : "请检查参数");
                    }
                    if (wait > 5000) return at + "累计等待超过 5 秒";
                }
                if (command.steps.Last().kind == "wait") return prefix + "最后一步不能是等待";
            }
            try { File.Export(); return null; }
            catch (InvalidDataException e) { return e.Message; }
        }

        internal Sector TrialStep(int index, string selectedApp, Func<string, bool> exists)
        {
            File.Export();
            var step = Current.steps[index];
            if (step.kind != "application") return new Sector(step.kind, "", step.value);
            string path = LocalApp.Canonical(selectedApp);
            if (path == null || !exists(path)) throw new InvalidDataException("请先为本次试运行选择有效的本机应用。");
            return new Sector("application", "", path);
        }
    }
}
