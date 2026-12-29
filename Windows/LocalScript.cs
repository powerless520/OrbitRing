using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;

namespace OrbitRing
{
    // Local identity is independent of both the display name and the source path.
    [DataContract]
    internal sealed class LocalScript
    {
        internal const string Reference = "scriptRef";
        [DataMember] public string id = Guid.NewGuid().ToString();
        [DataMember] public string name = "";
        [DataMember] public string category = "";
        [DataMember] public bool favorite = false;
        [DataMember] public bool enabled = true;
        [DataMember] public string directory = null;
        [DataMember] public string path = null;
        [DataMember] public string code = "";
        [DataMember(EmitDefaultValue = false)] public int timeoutSeconds = 0;

        [DataMember(EmitDefaultValue = false)] public ScriptOptions options;
        internal LocalScript Copy()
        {
            var copy = (LocalScript)MemberwiseClone();
            copy.options = options?.Clone();
            return copy;
        }
        internal string Language => options?.python == true ? "Python" : "PowerShell";
        internal PluginStep Source => new PluginStep {
            kind = path == null ? "script" : "scriptFile", value = path ?? code, timeoutSeconds = this.timeoutSeconds, options = options
        };

        internal void Validate()
        {
            if (!Guid.TryParseExact(id, "D", out _) || string.IsNullOrWhiteSpace(name) ||
                name.Length > 48 || Plugin.Unsafe(name) || category == null || category.Length > 24 ||
                Plugin.Unsafe(category)) throw new InvalidDataException("请填写脚本名称，最多 48 个字符。");
            if (directory != null && (directory.Length > 2048 || Plugin.Unsafe(directory) ||
                !System.Text.RegularExpressions.Regex.IsMatch(directory, @"^[A-Za-z]:\\")))
                throw new InvalidDataException("请选择本机工作目录，或留空使用用户主目录。");
            if (path != null && !string.IsNullOrEmpty(code))
                throw new InvalidDataException("文件脚本不能同时保存内联代码。");
            Source.Validate(true);
        }

        internal static void ValidateAll(IEnumerable<LocalScript> scripts)
        {
            var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var item in scripts) {
                if (item == null || !ids.Add(item.id) || !names.Add(item.name))
                    throw new InvalidDataException("脚本名称或标识重复，请换个名称。");
                item.Validate();
            }
        }

        internal static LocalScript Resolve(IEnumerable<LocalScript> scripts, string id)
        {
            var script = scripts.FirstOrDefault(s => s.id == id);
            if (script == null) throw new InvalidDataException("脚本不存在，请重新选择。");
            if (!script.enabled) throw new InvalidDataException("「" + script.name + "」已停用，请在脚本管理中启用。");
            return script;
        }

        internal WorkflowDraft Trial()
        {
            Validate();
            var draft = new WorkflowDraft { Project = directory };
            draft.Current.name = name;
            draft.Current.steps = new List<PluginStep> { Source };
            return draft;
        }

        internal IEnumerable<string> Uses(Settings settings)
        {
            foreach (var scene in settings.scenes.Where(s => s.recipe.steps.Any(step =>
                step.kind == Reference && step.value == id))) yield return "场景 · " + scene.recipe.name;
            foreach (var profile in settings.profiles)
                foreach (var sector in profile.All.Where(s => s.kind == Reference && s.target == id))
                    yield return profile.name + " · " + sector.Label;
        }
    }
}
