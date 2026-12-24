using System.Collections.Generic;
using System.Linq;

namespace OrbitRing
{
    // Keep only the edited wheel. Rules, the default profile and plugin consent
    // are independent settings and must never be restored by an editor action.
    internal sealed class WheelHistory
    {
        private const int Limit = 32;
        private sealed class Entry
        {
            public readonly List<Sector> Actions;
            public readonly int Parent, Selection;

            public Entry(Profile profile, Sector group, int selected)
            {
                Actions = profile.actions.Select(s => s.Snapshot()).ToList();
                Parent = group == null ? -1 : profile.actions.IndexOf(group);
                Selection = selected;
            }
        }

        private readonly List<Entry> past = new List<Entry>();
        private readonly List<Entry> future = new List<Entry>();
        private Profile owner;
        private string typing;
        public bool CanUndo => past.Count != 0;
        public bool CanRedo => future.Count != 0;

        public void Reset()
        {
            owner = null;
            past.Clear();
            future.Clear();
            EndTyping();
        }

        public void SwitchTo(Profile profile)
        {
            if (profile != owner) Reset();
            owner = profile;
        }

        public void EndTyping() => typing = null;

        public void Record(Profile profile, Sector group, int selected, string field = null)
        {
            SwitchTo(profile);
            string key = field == null ? null : (group?.children ?? profile.actions)[selected].id + "/" + field;
            if (key != null && key == typing) return;
            typing = key;
            if (past.Count == Limit) past.RemoveAt(0);
            past.Add(new Entry(profile, group, selected));
            future.Clear();
        }

        public bool Restore(Profile profile, ref Sector group, ref int selected, bool redo)
        {
            if (profile != owner) { Reset(); return false; }
            var source = redo ? future : past;
            if (source.Count == 0) return false;
            EndTyping();
            (redo ? past : future).Add(new Entry(profile, group, selected));
            var entry = source[source.Count - 1];
            source.RemoveAt(source.Count - 1);
            profile.actions = entry.Actions;
            group = entry.Parent < 0 ? null : profile.actions[entry.Parent];
            selected = entry.Selection;
            return true;
        }

        public bool Duplicate(Profile profile, Sector group, ref int selected)
        {
            var items = group?.children ?? profile.actions;
            if (items.Count >= 8 || selected < 0 || selected >= items.Count) return false;
            Record(profile, group, selected);
            items.Insert(selected + 1, items[selected].Duplicate());
            selected++;
            return true;
        }

        public bool Swap(Profile profile, Sector group, ref int selected, int from, int to)
        {
            var items = group?.children ?? profile.actions;
            if (from < 0 || to < 0 || from >= items.Count || to >= items.Count || from == to) return false;
            Record(profile, group, selected);
            var source = items[from];
            items[from] = items[to];
            items[to] = source;
            selected = to;
            return true;
        }
    }
}
