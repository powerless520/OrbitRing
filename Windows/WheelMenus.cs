using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.Serialization;

namespace OrbitRing
{
    [DataContract]
    internal sealed class ToolOptions
    {
        [DataMember] public bool clipboard = false, images = false, shots = false, selection = false, drag = false, rgb = false;
        [DataMember] public bool noContext = false, noFollow = false;
        [DataMember(EmitDefaultValue = false)] public string colorFormat;
        internal string DefaultColor => ColorTools.Formats.Contains(colorFormat) ? colorFormat : rgb ? "RGB" : "HEX";
        [DataMember(EmitDefaultValue = false)] public bool noWindowPreview;
        [DataMember(EmitDefaultValue = false)] public bool captureSingle, captureCursor;
        [DataMember(EmitDefaultValue = false)] public int captureDelay;
        [DataMember(EmitDefaultValue = false)] public string captureKey;
        internal static readonly int[] CaptureDelays = { 0, 3, 5, 10 };
        internal static readonly int[] PreviewTimes = { 4, 8, 15, 30 };
        [DataMember(EmitDefaultValue = false)] public int previewSeconds = 8;
        [DataMember(EmitDefaultValue = false)] public bool textSelection = false;
        [DataMember] public string editor;
        [DataMember] public List<string> excluded = new List<string>();
        [DataMember] public List<string> favorites = new List<string>();
        [DataMember] public Dictionary<string, string[]> shortcuts = new Dictionary<string, string[]>();
        internal ToolOptions Snapshot()
        {
            var copy = (ToolOptions)MemberwiseClone();
            copy.favorites = favorites.ToList();
            copy.excluded = excluded.ToList();
            copy.shortcuts = shortcuts.ToDictionary(kv => kv.Key, kv => kv.Value.ToArray());
            return copy;
        }
        internal void Normalize()
        {
            if (!CaptureDelays.Contains(captureDelay)) captureDelay = 0;
            if (!Chord.Valid(captureKey) || captureKey == "%{ENTER}") captureKey = null;
            if (!PreviewTimes.Contains(previewSeconds)) previewSeconds = 8;
            if (!clipboard) images = false;
            excluded = excluded ?? new List<string>();
            favorites = favorites ?? new List<string>();
            shortcuts = shortcuts ?? new Dictionary<string, string[]>();
            shortcuts = shortcuts.Where(kv => LocalApp.Canonical(kv.Key) != null && kv.Value != null)
                .ToDictionary(kv => kv.Key, kv => kv.Value.Where(x => !string.IsNullOrEmpty(x)).Take(3).ToArray());
            editor = LocalApp.Canonical(editor);
        }
    }

    internal static class CaptureGeometry
    {
        // WPF local coordinates are logical units. Use the actual captured dimensions per display.
        internal static int[] Region(double left, double top, double right, double bottom,
                                     double width, double height, int pixelsX, int pixelsY)
        {
            if (width <= 0 || height <= 0 || left >= right || top >= bottom) return null;
            int x = Math.Max(0, (int)Math.Floor(left * pixelsX / width));
            int y = Math.Max(0, (int)Math.Floor(top * pixelsY / height));
            int w = Math.Min(pixelsX, (int)Math.Ceiling(right * pixelsX / width)) - x;
            int h = Math.Min(pixelsY, (int)Math.Ceiling(bottom * pixelsY / height)) - y;
            return w >= 3 && h >= 3 ? new[] { x, y, w, h } : null;
        }
    }

    internal static class Chord
    {
        internal static bool Valid(string value) => value != null && value.Length <= 10 &&
            System.Text.RegularExpressions.Regex.IsMatch(value, @"\A(?:(?:\^%?\+?|%\+?)[a-z0-9]|%\{ENTER\})\z");
        internal static string Pretty(string value) => (value ?? "").ToUpperInvariant().Replace("+", "Shift + ")
            .Replace("^", "Ctrl + ").Replace("%", "Alt + ").Replace("{ENTER}", "Enter");
    }

    internal static class SearchScopes
    {
        internal static readonly string[] Keys = { "all", "actions", "apps", "favorites", "files", "clips" };
        internal static readonly string[] Titles = { "全部", "动作", "应用", "收藏", "文件", "剪贴板" };
        private static readonly string[] Labels = { "超级搜索", "动作搜索", "应用搜索", "收藏夹", "文件搜索", "剪贴板" };
        internal static bool Valid(string key) => key == null || Keys.Contains(key);
        internal static string Label(string key) => Labels[Math.Max(0, Array.IndexOf(Keys, key))];
        internal static bool Fan(Sector item) => item.kind == "search" && (item.searchScope ?? "all") == "all";
        internal static List<Sector> Children() => new[] { "apps", "actions", "files", "favorites", "clips" }
            .Select(key => new Sector("search") { searchScope = key }).ToList();
    }

    internal static class ColorTools
    {
        internal static readonly string[] Formats = { "HEX", "RGB", "HSL" };
        internal static readonly string[] Kinds = { "colorHex", "colorRGB", "colorHSL", "recentColors" };
        internal static bool IsTool(string kind) => kind == "color" || kind == "clipboard" || Kinds.Contains(kind);
        internal static string Format(int r, int g, int b, string format)
        {
            if (format == "RGB") return $"rgb({r}, {g}, {b})";
            if (format != "HSL") return $"#{r:X2}{g:X2}{b:X2}";
            int high = Math.Max(r, Math.Max(g,b)), low = Math.Min(r, Math.Min(g,b)), sum = high + low;
            double delta = high - low;
            double hue = delta == 0 ? 0 : high == r ? (g-b)/delta : high == g ? 2 + (b-r)/delta : 4 + (r-g)/delta;
            int Round(double value) => (int)Math.Round(value, MidpointRounding.AwayFromZero);
            int h = Round(60 * hue + 360) % 360;
            int s = delta == 0 ? 0 : Round(100 * delta / Math.Min(sum, 510-sum));
            return $"hsl({h}, {s}%, {Round(100.0 * sum / 510)}%)";
        }
    }

    internal static class WheelMenus
    {
        public static readonly Dictionary<string, string> Tools = new Dictionary<string, string> {
            {"textTools","划词工具"},{"pin","截图贴图"},{"ocr","截图识字"},{"translate","截图翻译"},{"saveAs","另存为"},
            {"recentShots","最近截图"},{"edit","直接标注"},{"clips","剪贴板"},{"plain","纯文本粘贴"},
            {"smart","智能粘贴"},{"color","屏幕取色"},{"hex","取色 HEX"},{"rgb","取色 RGB"},{"recent","最近文件"},{"favorites","收藏夹"},
            {"key:^c","复制"},{"key:^v","粘贴"},{"key:^f","查找"},{"key:^a","全选"},{"key:^z","撤销"},{"key:^y","重做"}
        };
        public static Sector Tool(string key) => new Sector("utility", Tools[key], key);
        internal static readonly string[] Presets = {
            "复制当前轮盘", "八项通用工具", "六项基础工具", "开发与文件", "文本编辑", "日常效率", "窗口管理"
        };

        internal static Profile Preset(string title, Profile current)
        {
            switch (title) {
                case "复制当前轮盘":
                    return new Profile(current.name, current.actions.Select(s => s.Duplicate()).ToList());
                case "八项通用工具":
                    var eight = Preset("六项基础工具", current);
                    eight.actions.Insert(3, new Sector("color"));
                    eight.actions.Insert(6, new Sector("clipboard"));
                    return eight;
                case "六项基础工具":
                    var daily = Profile.Default();
                    Upgrade(daily);
                    daily.actions.Insert(3, new Sector("search"));
                    return daily;
                case "开发与文件":
                    var programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
                    if (string.IsNullOrEmpty(programs)) programs = Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms);
                    return new Profile(title, new List<Sector> {
                        new Sector("captureClipboard", "选区截图") { symbol = "camera.viewfinder" },
                        new Sector("group", "常用目录") { symbol = "folder" },
                        new Sector("terminal", "终端"), new Sector("browser", "浏览器"),
                        string.IsNullOrEmpty(programs) ? new Sector("unassigned", "应用程序") : new Sector("folder", "应用程序", programs)
                    });
                case "文本编辑":
                    return new Profile(title, new[] { "key:^c", "key:^v", "key:^f", "key:^a", "key:^z", "key:^y" }.Select(Tool).ToList());
                case "日常效率":
                    return new Profile(title, new List<Sector> {
                        new Sector("captureClipboard", "选区截图") { symbol = "camera.viewfinder" },
                        Tool("recent"), Tool("favorites"), new Sector("browser", "浏览器"), Tool("clips")
                    });
                case "窗口管理": return WindowLayout.Preset();
                default: throw new ArgumentException("未知轮盘预设", nameof(title));
            }
        }

        public static Sector Group(Sector original, List<Sector> children, int primary)
        {
            string symbol = original.symbol;
            if (string.IsNullOrEmpty(symbol))
            {
                if (original.kind == "browser") symbol = "globe";
                if (original.kind == "color") symbol = "eyedropper";
                if (original.kind == "clipboard") symbol = "doc.on.clipboard";
                if (original.kind == "terminal") symbol = "terminal";
                if (original.kind == "captureClipboard") symbol = "camera.viewfinder";
            }
            return new Sector("group", original.Label)
            {
                id = original.id,
                symbol = symbol, customIconId = original.customIconId,
                iconMode = original.iconMode ?? (original.UsesBrowser && original.browserID != null &&
                    string.IsNullOrEmpty(original.symbol) ? "native" : null),
                children = children,
                primaryId = children[primary].id
            };
        }
        public static Sector WithMenu(Sector item, bool includeColor = false)
        {
            var first = item.Duplicate();
            if (SearchScopes.Fan(item)) {
                var scopes = SearchScopes.Children();
                scopes.Insert(0, first);
                return Group(item, scopes, 0);
            }
            if (item.kind == "color")
                return Group(item, new[] { first }.Concat(ColorTools.Kinds.Select(k => new Sector(k))).ToList(), 0);
            if (item.kind == "clipboard")
                return Group(item, new List<Sector> { Tool("plain"), Tool("clips"), Tool("smart") }, 1);
            if (item.kind == "captureClipboard") {
                var entries = new List<Sector>{ Tool("pin"), Tool("ocr"), Tool("translate"), Tool("saveAs"),
                    Tool("recentShots"), new Sector("captureClipboard","复制截图"), Tool("edit") };
                if (includeColor) entries.Add(new Sector("color"));
                return Group(item, entries, 5);
            }
            if (item.kind == "browser")
            {
                var list = new List<Sector>();
                foreach (var mode in new[] { "tab", "switch", "new" })
                {
                    var child = item.Duplicate();
                    child.browserMode = mode;
                    child.name = mode == "tab" ? "新建标签页" : mode == "new" ? "新建窗口" : "切换浏览器";
                    list.Add(child);
                }
                return Group(item, list, item.browserMode == "switch" ? 1 : item.browserMode == "new" ? 2 : 0);
            }
            return Group(item, new List<Sector> { first, new Sector("unassigned"), new Sector("unassigned") }, 0);
        }

        private static readonly string[] DailyWindows = {
            "maximize", "right", "nextDisplay", "minimize", "toggleTopmost", "center", "left"
        };
        private static readonly string[] LegacyWindows = { "maximize", "right", "nextDisplay", "center", "left" };

        private static Sector WindowAction(string placement) =>
            new Sector("window") { placement = placement, toggleZoom = placement == "maximize" };

        private static void UpgradeWindowMenu(Profile profile)
        {
            if (profile.name != "通用轮盘" || (profile.actions.Count != 5 && profile.actions.Count != 6)) return;
            var group = profile.actions.Last();
            if (group.kind != "group" || group.name != "窗口管理" || group.noDwell ||
                group.children?.Count != LegacyWindows.Length || group.primaryId != group.children[0].id) return;
            for (int i = 0; i < LegacyWindows.Length; i++) {
                var expected = WindowAction(LegacyWindows[i]);
                expected.id = group.children[i].id;
                if (!Json.Write(expected).SequenceEqual(Json.Write(group.children[i]))) return;
            }
            group.children.InsertRange(3, DailyWindows.Skip(3).Take(2).Select(WindowAction));
        }

        // Called on the presentation copy, after hiding unavailable display actions.
        internal static void AddWindowShortcuts(List<Sector> items, bool multi, IEnumerable<Sector> shortcuts)
        {
            var group = items.FirstOrDefault(item => item.kind == "group" && item.name == "窗口管理" &&
                item.children.All(c => c.kind == "window") &&
                new[] { DailyWindows, LegacyWindows }.Any(order => item.children.Select(c => c.placement)
                    .SequenceEqual(order.Where(p => multi || p != "nextDisplay"))));
            if (group == null) return;
            var extra = shortcuts.Take(Math.Min(3, 8 - group.children.Count)).ToList();
            if (extra.Count == 0) return;
            group.children.InsertRange(group.children.Count - 2, extra);
            group.name = "窗口与应用";
        }

        // Upgrade only the untouched pair. Keep the portable v7 example stable.
        public static void Upgrade(Profile profile)
        {
            if (profile.name != "通用轮盘" || profile.actions.Count != 5) return;
            var stock = Profile.Default();
            for (int i = 3; i <= 4; i++)
            {
                var actual = profile.actions[i]; var expected = stock.actions[i];
                if (actual.kind != expected.kind || actual.target != expected.target || actual.name != expected.name ||
                    actual.symbol != expected.symbol || actual.browserID != null || actual.terminalOverride != null) return;
            }
            var files = new Sector("folder", "文件", "~") { symbol = "folder", id = profile.actions[3].id };
            profile.actions[3] = Group(files, new List<Sector>{profile.actions[4],new Sector("folder","桌面","~/Desktop"),
                new Sector("folder","文档","~/Documents"),Tool("recent"),Tool("favorites"),new Sector("folder","主目录","~")}, 5);
            var window = new Sector("window", "窗口管理") { symbol = "app" };
            profile.actions[4] = Group(window, DailyWindows.Select(WindowAction).ToList(), 0);
        }

        internal static void UpgradeDaily(Settings settings)
        {
            var profile = settings.profiles[0];
            Upgrade(profile);
            if (!settings.windowMenuMigrated) {
                UpgradeWindowMenu(profile);
                settings.windowMenuMigrated = true;
            }
            if (settings.searchMigrated) return;
            settings.searchMigrated = true;
            if (profile.name != "通用轮盘" || profile.actions.Count != 5) return;
            var stock = Profile.Default();
            Upgrade(stock);
            // Child ids differ on every installation. Compare the primary by position.
            for (int i = 0; i < 5; i++) {
                var old = profile.actions[i];
                var expected = stock.actions[i];
                expected.id = old.id;
                expected.symbol = old.symbol;
                if (expected.children != null) {
                    if (old.children?.Count != expected.children.Count) return;
                    int primary = expected.children.IndexOf(expected.Primary);
                    for (int j = 0; j < expected.children.Count; j++)
                        expected.children[j].id = old.children[j].id;
                    expected.primaryId = expected.children[primary].id;
                }
                if (!Json.Write(expected).SequenceEqual(Json.Write(old))) return;
            }
            profile.actions.Insert(3, new Sector("search"));
        }

        public static bool BuiltIn(Sector item, ToolOptions tools) =>
            SearchScopes.Fan(item) || item.kind == "captureClipboard" || item.kind == "browser" || item.kind == "color" || item.kind == "clipboard";

        public static List<Sector> Present(List<Sector> items, ToolOptions tools, bool multi)
        {
            return items.Select(item =>
            {
                if (SearchScopes.Fan(item) || item.kind == "color") {
                    var entries = item.kind == "color" ? ColorTools.Kinds.Select(k => new Sector(k)).ToList() : SearchScopes.Children();
                    var fan = Group(item, entries, 0);
                    if (string.IsNullOrEmpty(fan.symbol)) fan.symbol = "magnifyingglass";
                    fan.primaryId = null;
                    fan.release = item.Snapshot();
                    return fan;
                }
                var root = BuiltIn(item, tools) ? WithMenu(item) : item.Snapshot();
                if (root.kind != "group") return root;
                if (root.noDwell && root.Primary != null) return root.Primary;
                if (!multi)
                {
                    var shown = root.children.Where(c => c.id == root.primaryId || c.kind != "window" ||
                        c.placement != "nextDisplay" && c.placement != "previousDisplay").ToList();
                    if (shown.Count >= 3) root.children = shown;
                }
                return root;
            }).ToList();
        }

        public const int Slots = 15;
        public static int Slot(int index, int count) => index <= count / 2 ? index : index - count;
        public static int Hit(double x, double y, int parent, int roots, int count, int previous)
        {
            double offset = Math.Atan2(y, x) - Aim.Bearing(parent, roots, -1, 0);
            double slot = Math.Atan2(Math.Sin(offset), Math.Cos(offset)) * Slots / (2 * Math.PI);
            if (slot < -(count - 1) / 2 - .5 || slot >= count / 2 + .5) return -1;
            if (previous >= 0 && previous < count && Math.Abs(slot - Slot(previous, count)) < .56) return previous;
            int n = (int)Math.Floor(slot + .5);
            return n < 0 ? n + count : n;
        }
    }
}
