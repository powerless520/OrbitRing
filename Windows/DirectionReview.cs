using System;
using System.Collections.Generic;
using System.Linq;

namespace OrbitRing
{
    internal static class DirectionReview
    {
        private static string Change(Sector old, Sector next)
        {
            if (next.kind == "unassigned") return "待配置";
            if (old.kind != next.kind) return "动作改变";
            if (old.target != next.target || old.browserID != next.browserID || old.placement != next.placement ||
                old.searchScope != next.searchScope || old.browserMode != next.browserMode || old.terminalOverride != next.terminalOverride || old.toggleZoom != next.toggleZoom)
                return "目标改变";
            if (next.kind == "group") {
                var before = old.children ?? new List<Sector>();
                var after = next.children ?? new List<Sector>();
                if (before.IndexOf(old.Primary)!=after.IndexOf(next.Primary) || old.noDwell!=next.noDwell) return "二级有变化";
                var changes = before.Zip(after, Change).ToList();
                if (before.Count != after.Count || changes.Any(x => x != "不变" && x != "仅外观"))
                    return "二级有变化";
                if (changes.Contains("仅外观")) return "仅外观";
            }
            return old.Label == next.Label && old.symbol == next.symbol ? "不变" : "仅外观";
        }

        private static string Describe(Sector item)
        {
            var parts = new[] { item.Label, Sector.Titles[item.kind], item.target, item.browserID,
                item.placement != null && Sector.Placements.ContainsKey(item.placement) ? Sector.Placements[item.placement] : null };
            return string.Join(" · ", parts.Where(p => !string.IsNullOrEmpty(p)).Distinct());
        }

        internal sealed class Row
        {
            internal string Text;
            internal Sector Target;
            internal bool Matches(Sector picked) => Target != null && picked != null &&
                (Target.id == picked.id || Target.children?.Any(c => c.id == picked.id) == true);
        }

        internal static IEnumerable<Row> Compare(Profile before, Profile after)
        {
            if (before == null || after == null || before.id == after.id) yield break;
            int count = before.actions.Count;
            for (int i = 0; i < count; i++) {
                double a = 2 * Math.PI * i / count - Math.PI / 2;
                int j = Aim.Direction(.36 * Math.Cos(a), .36 * Math.Sin(a), after.actions.Count);
                var old = before.actions[i];
                var next = after.actions[j];
                string change = Change(old, next);
                string row = (360.0 * i / count).ToString("0.#") + "°   ·   " + change +
                    "     " + old.Label + "  →  " + next.Label;
                if (change == "目标改变" || change == "动作改变")
                    row += "\n      " + Describe(old) + "\n   → " + Describe(next);
                if (next.kind == "group" && old.kind == "group" && change != "不变")
                    row += "\n      " + string.Join(" / ", old.children.Select(Describe)) +
                           "\n   → " + string.Join(" / ", next.children.Select(Describe));
                bool practice = change == "目标改变" || change == "动作改变" || change == "二级有变化";
                if (next.kind == "group" && !next.children.Any(c => c.kind != "unassigned")) practice = false;
                yield return new Row { Text = row, Target = practice ? next : null };
            }
        }
    }
}
