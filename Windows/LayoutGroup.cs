using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;

namespace OrbitRing
{
    internal sealed class ProjectCommand
    {
        internal enum State { unbound, ready, closed, uncertain, requested }
        internal enum Decision { focus, launch, confirm, keep }
        internal readonly string Key;
        internal readonly bool Terminal, Fill;
        internal string Role => Terminal ? "终端" : "编辑器";
        internal string Title => (Fill ? "补开" : "返回") + Role;
        internal string Target(string id) => Key + ":" + id;

        private ProjectCommand(bool terminal, bool fill)
        {
            Terminal = terminal;
            Fill = fill;
            Key = (fill ? "fill" : "back") + (terminal ? "Terminal" : "Editor");
        }
        internal static readonly ProjectCommand[] All = {
            new ProjectCommand(false, false), new ProjectCommand(true, false),
            new ProjectCommand(false, true), new ProjectCommand(true, true)
        };
        internal static ProjectCommand Parse(string target, out string id)
        {
            id = null;
            var parts = target?.Split(':');
            if (parts == null || parts.Length != 2 || !Guid.TryParseExact(parts[1], "D", out var guid)) return null;
            id = guid.ToString();
            return All.FirstOrDefault(c => c.Key == parts[0]);
        }

        internal static State Observed(bool alive, bool verified, bool unchangedOthers)
        {
            if (alive) return verified ? State.ready : State.uncertain;
            return unchangedOthers ? State.closed : State.uncertain;
        }

        internal Decision Decide(State state)
        {
            if (state == State.ready) return Fill ? Decision.keep : Decision.focus;
            return state == State.closed && Fill ? Decision.launch : Decision.confirm;
        }

        internal string Hint(State state)
        {
            switch (state) {
                case State.ready: return Fill ? "已打开" : Title;
                case State.closed: return Fill ? "将" + Title : "已关闭";
                case State.unbound: return "待绑定";
                case State.requested: return "已请求";
                default: return "待确认";
            }
        }
    }

    internal static class LayoutTitle
    {
        private static readonly string[] Separators = { " — ", " – ", " - ", " | ", " • " };
        internal static bool Matches(string title, string rule)
        {
            if (string.IsNullOrEmpty(rule)) return true;
            if (title == null) return false;
            string text = title.Trim();
            if (text == rule) return true;
            var parts = text.Split(Separators, StringSplitOptions.None).Select(part => part.Trim()).ToArray();
            if (parts.Length >= 2 && (parts.Last() == "Cursor" || parts.Last() == "Visual Studio Code" ||
                parts.Last() == "Visual Studio Code Insiders")) return parts[parts.Length - 2] == rule;
            return parts.Contains(rule);
        }
    }

    [DataContract]
    internal sealed class LayoutWorkspace
    {
        [DataMember] public string reference, directory, editor;

        internal static LayoutWorkspace From(WorkflowDraft draft)
        {
            var steps = draft.Current.steps.Where(step => !step.disabled);
            var app = steps.FirstOrDefault(step => step.kind == "projectApp");
            if (string.IsNullOrEmpty(draft.Project) || app == null || !steps.Any(step => step.kind == "projectTerminal") ||
                !draft.Bindings.TryGetValue(app.value, out var path)) return null;
            return new LayoutWorkspace { reference = draft.File.id + "/" + draft.Current.id, directory = draft.Project, editor = path };
        }

        internal bool Same(LayoutWorkspace other) => other != null && reference == other.reference &&
            LocalApp.Comparer.Equals(editor, other.editor) && LocalApp.Comparer.Equals(directory, other.directory);
        internal string ProjectName => Path.GetFileName(directory.TrimEnd('\\', '/'));
    }

    [DataContract]
    internal sealed class LayoutSlot
    {
        [DataMember] public string path, screen = "", placement = "left";
        [DataMember(EmitDefaultValue = false)] public string titleRule;
        // Preserve pixel edges on the original work area. Older readers use the percentages.
        [DataMember(EmitDefaultValue = false)] public int[] recordedEdges;
        [DataMember] public int x, y, width = 50, height = 100;
        internal string Name => Path.GetFileNameWithoutExtension(path);
        internal static readonly string[] Tiles = { "left", "right", "leftThird", "leftTwoThirds",
            "rightThird", "rightTwoThirds", "top", "bottom", "topLeft", "topRight", "bottomLeft", "bottomRight", "maximize" };

        internal bool Valid => LocalApp.Canonical(path) != null && screen != null &&
            (string.IsNullOrEmpty(titleRule) || (titleRule.Length <= 256 && titleRule == titleRule.Trim() &&
                !titleRule.Contains("\n") && !titleRule.Contains("\r"))) &&
            (placement != null ? Tiles.Contains(placement) :
             x >= 0 && x < 100 && y >= 0 && y < 100 && width > 0 && width <= 100-x && height > 0 && height <= 100-y);

        internal Rectangle Target(Rectangle area)
        {
            if (placement != null) return WindowLayout.Tile(placement, area, area.Size);
            var edges = recordedEdges;
            if (edges != null && edges.Length == 6 && edges[4] > 0 && edges[5] > 0 &&
                edges[0] >= -16 && edges[1] >= -16 && edges[2] > edges[0] && edges[3] > edges[1] &&
                edges[2] <= edges[4] + 16L && edges[3] <= edges[5] + 16L) {
                int Scale(int i, int extent) => (int)Math.Round((double)edges[i] * extent / edges[4 + i % 2], MidpointRounding.AwayFromZero);
                return Rectangle.FromLTRB(area.Left + Scale(0, area.Width), area.Top + Scale(1, area.Height),
                    area.Left + Scale(2, area.Width), area.Top + Scale(3, area.Height));
            }
            int Edge(int percent, int length) => (int)Math.Round(percent * length / 100.0, MidpointRounding.AwayFromZero);
            return Rectangle.FromLTRB(area.Left + Edge(x, area.Width), area.Top + Edge(y, area.Height),
                area.Left + Edge(x + width, area.Width), area.Top + Edge(y + height, area.Height));
        }

        internal void Record(Rectangle frame, Rectangle area, string id)
        {
            // A normal Windows frame includes the invisible resize border.
            if (!Rectangle.Inflate(area, 16, 16).Contains(frame))
                throw new InvalidOperationException(Name + " 超出工作区，请先移到一块屏幕内。");
            int Percent(int delta, int extent) => Math.Min(100, Math.Max(0,
                (int)Math.Round(100.0 * delta / extent, MidpointRounding.AwayFromZero)));
            x = Percent(frame.Left - area.Left, area.Width);
            y = Percent(frame.Top - area.Top, area.Height);
            width = Percent(frame.Right - area.Left, area.Width) - x;
            height = Percent(frame.Bottom - area.Top, area.Height) - y;
            recordedEdges = new[] { frame.Left - area.Left, frame.Top - area.Top, frame.Right - area.Left,
                frame.Bottom - area.Top, area.Width, area.Height };
            placement = null;
            screen = id;
            if (!Valid) throw new InvalidOperationException("无法记录 " + Name + " 的位置。");
        }
    }

    [DataContract]
    internal sealed class LayoutGroup
    {
        [DataMember] public string id = Guid.NewGuid().ToString(), name = "";
        [DataMember] public List<LayoutSlot> slots = new List<LayoutSlot>();
        [DataMember] public bool launch, automatic;
        [DataMember(EmitDefaultValue = false)] public LayoutWorkspace workspace;
        [DataMember] public int timeout = 10;

        internal void Validate()
        {
            if (!Guid.TryParseExact(id, "D", out _) || string.IsNullOrWhiteSpace(name) || name.Length > 32 ||
                timeout < 2 || timeout > 60 || slots == null || slots.Count < 1 || slots.Count > 8)
                throw new InvalidDataException("请输入 1–32 字名称，添加 1–8 个应用，等待时间为 2–60 秒。");
            if (slots.Any(s => s == null || !s.Valid)) throw new InvalidDataException("请检查应用、标题首尾空格和区域，位置与宽高之和不能超过 100%。");
            if (workspace != null && (!Plugin.Reference(workspace.reference) || string.IsNullOrWhiteSpace(workspace.directory) ||
                string.IsNullOrEmpty(workspace.editor) || slots.Any(s => LocalApp.Comparer.Equals(s.path, workspace.editor) &&
                    string.IsNullOrEmpty(s.titleRule)))) throw new InvalidDataException("请检查工作区和编辑器项目标题。");
            if (slots.Select(s => s.path).Distinct(LocalApp.Comparer).Count() != slots.Count)
                throw new InvalidDataException("同一应用只能添加一次。");
        }

        internal LayoutGroup Copy() => Json.Read<LayoutGroup>(Json.Write(this), 512 * 1024);
    }
}
