using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;

namespace OrbitRing
{
    internal static class Product
    {
        public const string Version = "3.1.0";
        public const string Releases = "https://github.com/powerless520/OrbitRing/releases/";
        public static Version ReleaseVersion(Uri location)
        {
            const string prefix = Releases + "tag/v";
            if (location == null || !location.IsAbsoluteUri || !location.AbsoluteUri.StartsWith(prefix, StringComparison.Ordinal))
                return null;
            string text = location.AbsoluteUri.Substring(prefix.Length);
            Version version;
            return text.Split('.').Length == 3 && System.Version.TryParse(text, out version) &&
                version.ToString() == text ? version : null;
        }
    }

    [DataContract]
    internal sealed class Sector
    {
        [DataMember] public string id = Guid.NewGuid().ToString();
        [DataMember] public string kind;
        [DataMember] public string name = "";
        [DataMember] public string target = "";
        [DataMember] public string symbol = "";
        [DataMember(EmitDefaultValue = false)] public string iconMode, customIconId;
        [DataMember(EmitDefaultValue = false)] public string browserID = null;
        [DataMember(EmitDefaultValue = false)] public string placement;
        [DataMember(EmitDefaultValue = false)] public List<Sector> children;
        [DataMember(EmitDefaultValue = false)] public string primaryId, terminalOverride, browserMode, searchScope;
        // Only for displayed search and color fans. Editable groups use a real child as primary.
        internal Sector release;
        [DataMember(EmitDefaultValue = false)] public bool noDwell, toggleZoom;
        internal string[] selection = null;
        internal Sector Primary => release ?? children?.FirstOrDefault(c => c.id == primaryId && c.kind != "unassigned");

        public static readonly Dictionary<string, string> Titles = new Dictionary<string, string> {
            {"captureClipboard","截图到剪贴板"}, {"screenshot","截图存桌面"}, {"folder","打开文件夹"},
            {"color","屏幕取色"}, {"colorHex","取色 HEX"}, {"colorRGB","取色 RGB"}, {"colorHSL","取色 HSL"},
            {"recentColors","最近颜色"}, {"clipboard","剪贴板"},
            {"search","超级搜索"}, {"terminal","打开终端"}, {"application","打开应用"}, {"browser","打开浏览器"},
            {"website","打开网址"}, {"window","窗口管理"}, {"trash","回收站"},
            {"scene","启动场景"}, {LocalScript.Reference,"运行脚本"}, {"layoutRef","组合布局"}, {"plugin","插件动作"}, {"group","二级轮盘"}, {"shortcut","快捷键"},{"utility","效率工具"}, {"unassigned","待配置"}
        };
        public static readonly Dictionary<string, string> Placements = new Dictionary<string, string> {
            {"left","左半屏"}, {"right","右半屏"}, {"top","上半屏"}, {"bottom","下半屏"},
            {"topLeft","左上角"}, {"topRight","右上角"}, {"bottomLeft","左下角"}, {"bottomRight","右下角"},
            {"maximize","最大化"}, {"center","居中"}, {"previousDisplay","上一屏"},
            {"nextDisplay","下一屏"}, {"restore","还原窗口"},
            {"minimize","最小化"}, {"toggleTopmost","置顶"},
            {"leftThird","左 1/3"}, {"rightThird","右 1/3"}, {"leftTwoThirds","左 2/3"}, {"rightTwoThirds","右 2/3"}
        };

        public Sector(string type, string label = "", string path = "")
        {
            kind = type;
            name = label;
            target = path;
            if (kind == "window") placement = "left";
            if (kind == "group") children = new List<Sector> {
                new Sector("folder", "下载", "~/Downloads"), new Sector("folder", "桌面", "~/Desktop"),
                new Sector("folder", "文档", "~/Documents"), new Sector("folder", "主目录", "~")
            };
        }

        public string Label {
            get {
                if (!string.IsNullOrWhiteSpace(name)) return name.Trim();
                if (kind == "window" && placement != null && Placements.ContainsKey(placement)) return Placements[placement];
                if (kind == "search") return SearchScopes.Label(searchScope);
                if (kind == "shortcut" && Chord.Valid(target)) return Chord.Pretty(target);
                if (kind == "utility" && WheelMenus.Tools.TryGetValue(target, out var title)) return title;
                return kind != null && Titles.ContainsKey(kind) ? Titles[kind] : "待配置";
            }
        }

        public static bool ValidWeb(string text)
        {
            Uri uri;
            return !string.IsNullOrWhiteSpace(text) && !text.Any(char.IsControl) &&
                !text.Contains("\\") && Uri.TryCreate(text, UriKind.Absolute, out uri) &&
                (uri.Scheme == Uri.UriSchemeHttps || uri.Scheme == Uri.UriSchemeHttp) &&
                uri.Host.Length > 0 && uri.UserInfo.Length == 0 && uri.Port > 0;
        }

        public static bool CommonPath(string path) =>
            path == "~" || path == "~/Desktop" || path == "~/Documents" || path == "~/Downloads";

        public bool NeedsPath => kind == "folder" || kind == "terminal" || kind == "application" || kind == "website";
        public bool UsesBrowser => kind == "website" || kind == "browser";

        internal Sector Snapshot()
        {
            var copy = (Sector)MemberwiseClone();
            copy.children = children?.Select(child => child.Snapshot()).ToList();
            return copy;
        }

        internal Sector Duplicate()
        {
            var copy = (Sector)MemberwiseClone();
            copy.id = Guid.NewGuid().ToString();
            copy.children = children?.Select(child => child.Duplicate()).ToList();
            if (release != null) {
                copy.release = release.Snapshot();
                copy.release.id = copy.id;
            } else if (Primary != null) copy.primaryId = copy.children[children.IndexOf(Primary)].id;
            return copy;
        }

        public Sector ChangeType(string type)
        {
            var next = new Sector(type) { id = id };
            if (kind == "unassigned") {
                next.name = name == Titles["unassigned"] ? "" : name;
                next.symbol = symbol;
            }
            if (UsesBrowser && next.UsesBrowser) next.browserID = browserID;
            return next;
        }

        public void ChooseBrowser(string path, string title, string previousTitle)
        {
            if (!UsesBrowser) return;
            if (kind == "browser" && (string.IsNullOrWhiteSpace(name) || name == "浏览器" ||
                (!string.IsNullOrEmpty(browserID) && name == previousTitle)))
                name = string.IsNullOrEmpty(path) ? "浏览器" : title;
            browserID = string.IsNullOrEmpty(path) ? null : LocalApp.Canonical(path);
        }

        public string InvalidReason {
            get {
                if (ColorTools.IsTool(kind) && target != "") return "该工具不接受外部参数。";
                if (kind == "search" && (!SearchScopes.Valid(searchScope) || target != "")) return "搜索范围无效。";
                if (kind == "shortcut" && !Chord.Valid(target)) return "请录制有效的组合键。";
                if (kind == "unassigned") return "请重新选择此分区的动作。";
                if (kind == "plugin" && !Plugin.Reference(target)) return "请选择已启用的插件动作。";
                if (kind == "scene" && !Guid.TryParse(target, out _)) return "请选择场景。";
                if (kind == "layoutRef" && target != "undo" && !Guid.TryParseExact(target, "D", out _) && ProjectCommand.Parse(target, out _) == null) return "请选择组合布局。";
                if (kind == LocalScript.Reference && !Guid.TryParseExact(target, "D", out _)) return "请选择本机脚本。";
                if (!string.IsNullOrEmpty(browserID) && (!UsesBrowser || LocalApp.Canonical(browserID) == null))
                    return "指定浏览器路径无效，请重新选择。";
                if (kind == "website") return ValidWeb(target) ? null : "请输入有效的 HTTP 或 HTTPS 网址。";
                if (kind == "terminal" && string.IsNullOrWhiteSpace(target)) return null;
                if (kind == "application" || kind == "folder" || kind == "terminal") {
                    if (kind != "application" && CommonPath(target)) return null;
                    if (target.Length < 3 || !char.IsLetter(target[0]) || target[1] != ':' ||
                        (target[2] != '\\' && target[2] != '/') || target.Any(char.IsControl) || target.Contains("\""))
                        return "请选择本机绝对路径。";
                    if (kind == "application" && !target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                        return "请选择本机 .exe 程序。";
                }
                return null;
            }
        }

        // A shared profile never launches an imported executable or interprets a foreign path.
        public Sector Portable()
        {
            bool supported = Titles.ContainsKey(kind) && string.IsNullOrEmpty(browserID);
            switch (kind) {
                case "shortcut": case "layoutRef": case LocalScript.Reference: case "utility": case "scene": case "plugin": case "application": supported = false; break;
                case "folder": supported &= CommonPath(target); break;
                case "terminal": supported &= target.Length == 0 || CommonPath(target); break;
                case "window": supported &= placement != null && Placements.ContainsKey(placement); break;
                case "website":
                    if (!ValidWeb(target)) throw new InvalidDataException("方案包含无效网址。");
                    break;
            }
            if (!supported) {
                var placeholder = new Sector("unassigned", string.IsNullOrWhiteSpace(name) ? "待配置" : name);
                placeholder.symbol = symbol;
                return placeholder;
            }
            return new Sector(kind, name, NeedsPath ? target : "") {
                symbol = symbol, searchScope = kind == "search" ? searchScope : null, placement = kind == "window" ? placement : null,
                children = children?.Select(child => child.Portable()).ToList()
            };
        }
    }

    internal static class ProfileText
    {
        public const int NameLimit = 24;
        public const int LabelLimit = 128;

        // Count NFC Unicode scalars, preserving the original spelling in the archive.
        public static bool Fits(string text, int limit)
        {
            if (text == null) return false;
            string normalized;
            try { normalized = text.Normalize(); }
            catch (ArgumentException) { return false; }
            for (int i = 0; i < normalized.Length; i++) {
                char c = normalized[i];
                if (--limit < 0 || char.IsControl(c) || c == '\u2028' || c == '\u2029') return false;
                if (CharUnicodeInfo.GetUnicodeCategory(normalized, i) == UnicodeCategory.Format &&
                    c != '\u200c' && c != '\u200d') return false;
                if (char.IsHighSurrogate(c)) i++;
            }
            return true;
        }

        // Framework 4.8 can report text-element boundaries inside newer emoji sequences.
        private static bool CanCut(string text, int at)
        {
            if (at == 0 || at == text.Length) return true;
            if (text[at] == '\u200d' || text[at - 1] == '\u200d') return false;
            int next = char.ConvertToUtf32(text, at);
            if (next >= 0x1F3FB && next <= 0x1F3FF) return false;
            if (next < 0x1F1E6 || next > 0x1F1FF) return true;
            // Regional indicators pair from the start of each run.
            int preceding = 0;
            for (int i = at - 2; i >= 0 && char.IsSurrogatePair(text, i); i -= 2) {
                int code = char.ConvertToUtf32(text, i);
                if (code < 0x1F1E6 || code > 0x1F1FF) break;
                preceding++;
            }
            return preceding % 2 == 0;
        }

        public static string UniqueName(string original, IEnumerable<Profile> existing)
        {
            if (RustCore.Enabled) {
                var input = new[] { original }.Concat(existing.Select(p => p.name)).ToArray();
                return Encoding.UTF8.GetString(RustCore.Config(RustCore.ConfigOp.UniqueName, Json.Write(input)));
            }
            var names = new HashSet<string>(existing.Select(p => p.name.Normalize()), StringComparer.OrdinalIgnoreCase);
            string basis = original.Trim();
            string candidate = basis;
            for (int n = 2; names.Contains(candidate.Normalize()); n++) {
                string suffix = " (" + n + ")";
                int end = Fits(basis, NameLimit - suffix.Length) ? basis.Length :
                    StringInfo.ParseCombiningCharacters(basis).Last(start =>
                        CanCut(basis, start) && Fits(basis.Substring(0, start), NameLimit - suffix.Length));
                candidate = basis.Substring(0, end).TrimEnd() + suffix;
            }
            return candidate;
        }
    }

    [DataContract]
    internal sealed class Profile
    {
        [DataMember] public string id = Guid.NewGuid().ToString();
        [DataMember] public string name;
        [DataMember] public List<Sector> actions;
        public Profile(string label, List<Sector> entries) { name = label; actions = entries; }
        internal Profile Snapshot()
        {
            var copy = (Profile)MemberwiseClone();
            copy.actions = actions.Select(item => item.Snapshot()).ToList();
            return copy;
        }

        public static Profile Default() => new Profile("通用轮盘", new List<Sector> {
            new Sector("terminal","终端"), new Sector("captureClipboard","选区截图") { symbol="camera.viewfinder" },
            new Sector("browser","浏览器"), new Sector("folder","主目录","~") { symbol="house" },
            new Sector("folder","下载","~/Downloads") { symbol="tray.and.arrow.down" }
        });

        public IEnumerable<Sector> All => actions.Concat(actions.Where(a => a.children != null).SelectMany(a => a.children));
        public int PendingCount => All.Count(item => item.kind == "unassigned");
        public bool LocatePending(out Sector group, out int index, Sector after = null)
        {
            group = null;
            index = -1;
            var remaining = All.Where(item => item.kind == "unassigned").ToList();
            if (remaining.Count == 0) return false;
            var next = remaining[(remaining.IndexOf(after) + 1) % remaining.Count];
            index = actions.IndexOf(next);
            if (index >= 0) return true;
            foreach (var parent in actions.Where(s => s.kind == "group")) {
                index = parent.children.IndexOf(next);
                if (index >= 0) { group = parent; return true; }
            }
            return false;
        }

        public void Validate(bool imported)
        {
            // Keep older local settings readable even when their names exceed the portable limit.
            if (string.IsNullOrWhiteSpace(name) || !ValidText(name, imported, ProfileText.NameLimit, 48))
                throw new InvalidDataException("方案名称无效。");
            ValidateItems(actions, false, imported);
        }

        private static bool ValidText(string text, bool imported, int limit, int localLimit) =>
            (!imported && text != null && text.Length <= localLimit && !text.Any(char.IsControl)) ||
            ProfileText.Fits(text, limit);

        private static void ValidateItems(List<Sector> items, bool nested, bool imported)
        {
            if (items == null || items.Count < 3 || items.Count > 8) throw new InvalidDataException("每层需要 3 到 8 个分区。");
            var seen = new HashSet<Guid>();
            foreach (var item in items) {
                Guid guid;
                if (item == null || !Guid.TryParse(item.id, out guid) || !seen.Add(guid) ||
                    string.IsNullOrEmpty(item.kind) || item.kind.Length > 40 ||
                    !ValidText(item.name, imported, ProfileText.LabelLimit, 128) ||
                    !ValidText(item.symbol, imported, ProfileText.LabelLimit, 128) ||
                    item.target == null || Encoding.UTF8.GetByteCount(item.target) > 8192 || item.target.Any(char.IsControl))
                    throw new InvalidDataException("分区内容无效。");
                if (item.kind == "group" && !nested) ValidateItems(item.children, true, imported);
                else if (item.kind == "group" || item.children != null) throw new InvalidDataException("只支持两层轮盘。");
                if (ColorTools.IsTool(item.kind) && item.InvalidReason != null) throw new InvalidDataException(item.InvalidReason);
                if (item.kind == "search" && item.InvalidReason != null) throw new InvalidDataException("搜索分区无效。");
                if (!imported && (!Sector.Titles.ContainsKey(item.kind) ||
                    (item.kind == "window" && (item.placement == null || !Sector.Placements.ContainsKey(item.placement)))))
                    throw new InvalidDataException("未知本机动作。");
            }
        }
    }

    [DataContract]
    internal sealed class Archive
    {
        internal const int Limit = 512 * 1024;
        [DataMember] public string format = "OrbitRing";
        [DataMember(EmitDefaultValue = false)] public bool? portable;
        [DataMember] public int version = 7;
        [DataMember] public string platform = "windows";
        [DataMember] public Profile profile;

        public static Profile Import(byte[] data)
        {
            if (data == null || data.Length == 0 || data.Length > Limit) throw new InvalidDataException("文件大小无效。");
            if (RustCore.Enabled) data = RustCore.Config(RustCore.ConfigOp.ImportWindows, data);
            Archive archive;
            try { archive = Json.Read<Archive>(data, Limit); }
            catch (Exception error) when (error is SerializationException || error is System.Xml.XmlException ||
                                           error is FormatException || error is ArgumentException) {
                throw new InvalidDataException("方案 JSON 无效。", error);
            }
            if (archive.format != "OrbitRing" || archive.version < 1 || archive.version > 7 || archive.profile == null ||
                (archive.version == 7 && archive.platform != "windows" && archive.platform != "macOS") ||
                (archive.version < 7 && (archive.platform != null || archive.portable != null)))
                throw new InvalidDataException("不支持这个方案版本。");
            archive.profile.Validate(true);
            if (!Guid.TryParse(archive.profile.id, out _)) throw new InvalidDataException("方案标识无效。");
            if (!RustCore.Enabled)
                return new Profile(archive.profile.name, archive.profile.actions.Select(item => item.Portable()).ToList());
            // Rust returned a portable tree. Keep platform URL checks and create fresh local identities.
            var profile = archive.profile;
            foreach (var item in profile.All) item.iconMode = item.customIconId = null;
            if (profile.All.Any(item => item.kind == "shortcut" || item.kind == LocalScript.Reference || item.kind == "layoutRef"))
                throw new InvalidDataException("不能从方案导入本机快捷键、布局或脚本引用。");
            profile.Validate(false);
            if (profile.All.Any(item => item.kind == "website" && !Sector.ValidWeb(item.target)))
                throw new InvalidDataException("方案包含无效网址。");
            RenewIds(profile);
            return profile;
        }

        private static void RenewIds(Profile profile)
        {
            profile.id = Guid.NewGuid().ToString();
            foreach (var item in profile.All) item.id = Guid.NewGuid().ToString();
        }

        public static byte[] Export(Profile profile)
        {
            profile.Validate(false);
            if (profile.All.Any(item => item.kind != "unassigned" && item.kind != "plugin" && item.kind != "scene" &&
                item.kind != LocalScript.Reference && item.kind != "layoutRef" && item.InvalidReason != null))
                throw new InvalidDataException("请先完善方案中的目标地址。");
            if (RustCore.Enabled) {
                var copy = profile.Snapshot();
                foreach (var item in copy.All) {
                    item.iconMode = item.customIconId = null;
                    item.terminalOverride = item.primaryId = item.browserMode = null;
                    item.noDwell = item.toggleZoom = false;
                }
                foreach (var scene in copy.All.Where(s => s.kind == "scene" || s.kind == "shortcut" || s.kind == "utility" || s.kind == LocalScript.Reference || s.kind == "layoutRef")) {
                    scene.kind = "unassigned";
                    scene.target = "";
                }
                RenewIds(copy);
                return RustCore.Config(RustCore.ConfigOp.ExportPortable,
                    Json.Write(new Archive { profile = copy, portable = true }));
            }
            var share = new Profile(profile.name, profile.actions.Select(item => item.Portable()).ToList());
            share.Validate(true);
            var data = Json.Write(new Archive { profile = share, portable = true });
            if (data.Length > Limit) throw new InvalidDataException("导出文件超过 512 KB。");
            return data;
        }
    }

    internal static class LocalApp
    {
        public static readonly StringComparer Comparer = StringComparer.OrdinalIgnoreCase;

        // Use the full executable path, never just a filename. This also makes rule
        // matching deterministic when the same app has several installed editions.
        public static string Canonical(string input)
        {
            if (string.IsNullOrWhiteSpace(input) || input.Length > 32767 || input.Any(char.IsControl)) return null;
            string path = input.Trim().Replace('/', '\\');
            if (path.Length < 8 || path[1] != ':' || path[2] != '\\' ||
                !((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) ||
                !path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return null;
            var segments = path.Substring(3).Split('\\');
            if (segments.Any(part => string.IsNullOrWhiteSpace(part) || part.EndsWith(".") || part.EndsWith(" ") ||
                part.IndexOfAny(new[] { ':', '"', '*', '?', '<', '>', '|' }) >= 0)) return null;
            return path;
        }
    }

    internal sealed class Browser
    {
        public readonly string Path;
        public readonly string Name;
        public Browser(string path, string name) { Path = path; Name = name; }

        public static Browser Resolve(IEnumerable<Browser> installed, string id)
        {
            if (string.IsNullOrEmpty(id)) return null;
            var choice = installed.FirstOrDefault(b => LocalApp.Comparer.Equals(b.Path, LocalApp.Canonical(id)));
            if (choice == null) throw new InvalidOperationException("指定的浏览器已不可用。请重新选择，不会改用其他浏览器。");
            return choice;
        }

        public static string WebArgument(string address)
        {
            if (!Sector.ValidWeb(address)) throw new InvalidDataException("无效网址。");
            // One absolute HTTP(S) URI, no registry command line or shell expansion.
            return "\"" + new Uri(address).AbsoluteUri.Replace("\"", "%22") + "\"";
        }
    }

    [DataContract]
    internal sealed class AppRule
    {
        [DataMember] public string executable;
        // Null means explicitly disabled. No matching rule means use the default.
        [DataMember] public string profileID;
    }

    [DataContract]
    internal sealed class Settings
    {
        public const int MaxBytes = 8 * 1024 * 1024;
        [DataMember] public List<Profile> profiles = new List<Profile> { Profile.Default() };
        [DataMember] public int current = 0;
        [DataMember] public string defaultID;
        [DataMember] public List<AppRule> rules = new List<AppRule>();
        [DataMember] public int delay = 220;
        [DataMember] public int size = 330;
        [DataMember] public int trigger = 0;
        // Local preference only. Older settings use the first available terminal.
        [DataMember(EmitDefaultValue = false)] public string terminalPath;
        [DataMember] public bool continuous;
        [DataMember(EmitDefaultValue = false)] public int boundaryDegrees;
        [DataMember] public int dwellMs = 250;
        [DataMember] public int turnAngle = 60;
        [DataMember] public int turnDistance = 44;
        [DataMember] public bool sound = true;
        [DataMember] public ThemeSpec look = new ThemeSpec();
        [DataMember(EmitDefaultValue = false)] public InstalledPlugin workflowDraft;
        [DataMember] public List<InstalledPlugin> plugins = new List<InstalledPlugin>();
        [DataMember] public List<Scene> scenes = new List<Scene>();
        [DataMember] public List<LocalScript> scripts = new List<LocalScript>();
        [DataMember] public int? volume = 42;
        [DataMember] public bool quickFlick = false;
        [DataMember] public bool paused = false;
        [DataMember] public bool windowMenuMigrated;
        [DataMember] public bool searchMigrated, searchHotkey = false;
        [DataMember] public ToolOptions tools = new ToolOptions();
        public Profile Active => profiles[current];
        public Profile DefaultProfile => profiles.FirstOrDefault(p => p.id == defaultID) ?? profiles[0];

        public Settings() { defaultID = profiles[0].id; }
        internal static Settings Fresh()
        {
            var settings = new Settings();
            settings.profiles[0].actions = WheelMenus.Preset("八项通用工具", null).actions;
            return settings;
        }

        internal Settings Snapshot()
        {
            var copy = (Settings)MemberwiseClone();
            copy.profiles = profiles.Select(p => p.Snapshot()).ToList();
            copy.rules = rules.Select(r => new AppRule { executable = r.executable, profileID = r.profileID }).ToList();
            copy.look = look.Copy();
            copy.tools = tools.Snapshot();
            // Saved scenes are replaced as a unit. The editor mutates a detached draft.
            copy.scenes = scenes.ToList();
            copy.scripts = scripts.Select(script => script.Copy()).ToList();
            // Installed manifests are replaced as a unit. Editing always uses a detached WorkflowDraft.
            copy.plugins = plugins.Select(p => new InstalledPlugin {
                manifest = p.manifest, enabled = p.enabled, project = p.project, bindings = new Dictionary<string, string>(p.bindings)
            }).ToList();
            return copy;
        }

        public void Install(Plugin manifest, WorkflowDraft draft = null)
        {
            manifest.Validate(draft != null);
            var existing = plugins.FindIndex(p => p.manifest.id == manifest.id);
            // An external replacement starts unbound. Editor installs keep the reviewed bindings.
            var next = new InstalledPlugin { manifest = manifest };
            if (draft != null && draft.File.id == manifest.id) {
                next.bindings = draft.Bindings.Where(p => manifest.Slots.Contains(p.Key)).ToDictionary(p => p.Key, p => p.Value);
                next.project = manifest.LocalOnly ? draft.Project : null;
            }
            if (existing < 0) plugins.Add(next);
            else plugins[existing] = next;
            ForgetCommands(manifest.id, manifest.commands.Select(c => manifest.id + "/" + c.id));
        }

        public void RemovePlugin(string id)
        {
            plugins.RemoveAll(p => p.manifest.id == id);
            ForgetCommands(id, new string[0]);
        }

        private void ForgetCommands(string id, IEnumerable<string> keep)
        {
            var valid = new HashSet<string>(keep);
            foreach (var item in profiles.SelectMany(p => p.All)) {
                if (item.kind == "plugin" && item.target.StartsWith(id + "/", StringComparison.Ordinal) && !valid.Contains(item.target)) {
                    item.kind = "unassigned";
                    item.target = "";
                }
            }
        }

        public Profile Resolve(string application)
        {
            if (paused) return null;
            if (rules.Count == 0) return DefaultProfile;
            string key = LocalApp.Canonical(application);
            if (key == null) return null;
            var rule = rules.FirstOrDefault(r => LocalApp.Comparer.Equals(r.executable, key));
            if (rule == null) return DefaultProfile;
            if (rule.profileID == null) return null;
            return profiles.FirstOrDefault(p => p.id == rule.profileID) ?? DefaultProfile;
        }

        public void Bind(string application, string profileID)
        {
            var key = LocalApp.Canonical(application);
            if (key == null || (profileID != null && !profiles.Any(p => p.id == profileID)))
                throw new InvalidDataException("请选择有效的本机程序和方案。");
            var rule = rules.FirstOrDefault(r => LocalApp.Comparer.Equals(r.executable, key));
            if (rule == null) {
                rule = new AppRule { executable = key };
                rules.Add(rule);
            }
            rule.profileID = profileID;
        }

        public bool DeleteActive()
        {
            if (profiles.Count <= 1 || Active == DefaultProfile) return false;
            var deleting = Active;
            rules.RemoveAll(r => r.profileID == deleting.id);
            profiles.Remove(deleting);
            current = profiles.IndexOf(DefaultProfile);
            return true;
        }

        public static Settings Load(byte[] bytes)
        {
            var data = Json.Read<Settings>(bytes, MaxBytes);
            data.tools = data.tools ?? new ToolOptions();
            data.tools.Normalize();
            if (data.profiles == null || data.profiles.Count == 0 || data.current < 0 || data.current >= data.profiles.Count)
                throw new InvalidDataException("本机方案无效。");
            var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var profile in data.profiles) {
                if (profile == null || !Guid.TryParse(profile.id, out _) || !ids.Add(profile.id))
                    throw new InvalidDataException("本机方案标识无效。");
                profile.Validate(false);
            }
            // v2.0 used the selected editor index as the effective global profile.
            if (!data.profiles.Any(p => p.id == data.defaultID)) data.defaultID = data.Active.id;
            var saved = data.rules ?? new List<AppRule>();
            data.rules = new List<AppRule>();
            foreach (var rule in saved) {
                if (rule != null && LocalApp.Canonical(rule.executable) != null &&
                    (rule.profileID == null || data.profiles.Any(p => p.id == rule.profileID)))
                    data.Bind(rule.executable, rule.profileID);
            }
            if (!TriggerBinding.Valid(data.trigger)) data.trigger = 0;
            data.scenes = data.scenes ?? new List<Scene>();
            Scene.ValidateAll(data.scenes);
            data.scripts = data.scripts ?? new List<LocalScript>();
            LocalScript.ValidateAll(data.scripts);
            data.terminalPath = LocalApp.Canonical(data.terminalPath);
            // DataContract supplies zero for missing fields in pre-gesture settings.
            if (!GesturePractice.Thresholds.Contains(data.boundaryDegrees)) data.boundaryDegrees = 0;
            if (data.dwellMs < 100 || data.dwellMs > 600) data.dwellMs = 250;
            if (data.turnAngle < 35 || data.turnAngle > 90) data.turnAngle = 60;
            if (data.turnDistance < 24 || data.turnDistance > 80) data.turnDistance = 44;
            data.delay = Math.Max(100, Math.Min(600, data.delay));
            data.size = Math.Max(260, Math.Min(440, data.size));
            if (data.look == null || !data.look.Valid) data.look = new ThemeSpec();
            if (data.workflowDraft != null && !data.workflowDraft.Valid) data.workflowDraft = null;
            var seenPlugins = new HashSet<string>();
            data.plugins = (data.plugins ?? new List<InstalledPlugin>())
                .Where(p => p != null && p.Valid && seenPlugins.Add(p.manifest.id)).ToList();
            data.volume = Math.Min(100, Math.Max(0, data.volume ?? 42));
            return data;
        }
    }

    internal static class Json
    {
        // Local settings contain all profiles and plugins. Keep the smaller quota for interchange.
        private static DataContractJsonSerializer Serializer<T>() =>
            new DataContractJsonSerializer(typeof(T), new DataContractJsonSerializerSettings {
                MaxItemsInObjectGraph = typeof(T) == typeof(Settings) ? 1024 * 1024 : 40000
            });

        public static byte[] Write<T>(T value)
        {
            using (var stream = new MemoryStream()) {
                Serializer<T>().WriteObject(stream, value);
                return stream.ToArray();
            }
        }

        public static T Read<T>(byte[] bytes, int maximum) where T : class
        {
            if (bytes == null || bytes.Length == 0 || bytes.Length > maximum) throw new InvalidDataException("文件大小无效。");
            using (var stream = new MemoryStream(bytes))
                return Serializer<T>().ReadObject(stream) as T ?? throw new InvalidDataException("无效 JSON。");
        }
    }

    internal sealed class Aim
    {
        private readonly bool useRust;
        private RustCore.State state = RustCore.State.Empty;
        private readonly List<Sector> fixedItems;
        private readonly ulong fixedLayout;

        private readonly int dwellMs, turnAngle, turnDistance;

        public Aim(bool? rust = null, Settings settings = null, List<Sector> fixedItems = null)
        {
            useRust = rust ?? RustCore.Enabled;
            // Only cache an explicitly frozen overlay. Editors can mutate a list in place.
            this.fixedItems = fixedItems;
            if (useRust && fixedItems != null) fixedLayout = RustCore.Layout(fixedItems);
            dwellMs = settings?.dwellMs ?? 250;
            turnAngle = settings?.continuous == true ? settings.turnAngle : 0;
            turnDistance = settings?.turnDistance ?? 44;
        }

        public int Index = -1, Branch = -1, Child = -1;
        private bool returnedToHub;
        public long? OpenAt { get; private set; }

        private void Clear()
        {
            Index = Branch = Child = -1;
            OpenAt = null;
        }

        public static double Bearing(int index, int count, int child, int children)
        {
            double turns = (double)index / count;
            if (child >= 0 && child < children) turns += (double)child / children;
            return 2 * Math.PI * turns - Math.PI / 2;
        }
        public static int Direction(double dx, double dy, int count, int previous = -1, double diameter = 330)
        {
            return RustCore.Enabled ? RustCore.Direction(dx * diameter, dy * diameter, count, previous)
                                    : NativeDirection(dx, dy, count, previous, diameter);
        }

        private static int NativeDirection(double dx, double dy, int count, int previous, double diameter)
        {
            var turn = (Math.Atan2(dy, dx) + Math.PI / 2) / (2 * Math.PI);
            int next = ((int)Math.Floor(turn * count + 0.5) + count) % count;
            if (previous < 0 || previous == next || previous >= count) return next;
            double distance = Math.Abs(turn - Math.Floor(turn) - (double)previous / count);
            distance = Math.Min(distance, 1 - distance) * 2 * Math.PI;
            double buffer = Math.Min(Math.PI / 60, 4 / (diameter * Math.Sqrt(dx * dx + dy * dy)));
            return distance < Math.PI / count + buffer ? previous : next;
        }

        public void Track(List<Sector> items, double dx, double dy, double distanceFromStart, bool bounded, long ms, double diameter = 330, bool shifted = false)
        {
            if (useRust) {
                if (state.Root == -2) return;
                ulong encoded = fixedItems == null ? RustCore.Layout(items) : items == fixedItems ? fixedLayout : 0;
                var input = new RustCore.Input {
                    Ms = ms, Dx = dx * diameter, Dy = dy * diameter, Travel = distanceFromStart,
                    DwellMs = (uint)dwellMs, TurnAngle = (uint)turnAngle, TurnDistance = turnDistance,
                    Diameter = diameter, Bounded = bounded ? 1u : 0u, Shifted = shifted ? 1u : 0u
                };
                if (RustCore.InPlace) RustCore.Update(encoded, ref state, ref input);
                else state = RustCore.Step(encoded, state, input);
                if (state.Root == -2) { Clear(); return; }
                Index = state.Root;
                Branch = state.Branch;
                Child = state.Leaf;
                OpenAt = state.OpenMs < 0 ? (long?)null : (long)state.OpenMs;
                return;
            }
            double radius = Math.Sqrt(dx * dx + dy * dy);
            // Crossing into the hub cancels immediately. Require a small deliberate move to re-arm.
            if (radius <= .17 && Index >= 0) returnedToHub = true;
            if (distanceFromStart < (shifted ? 28 : 10) || radius <= .17 + (returnedToHub ? 4 / diameter : 0) ||
                (bounded && radius > (Branch < 0 ? .50 : .79))) {
                Clear();
                return;
            }
            returnedToHub = false;
            if (Branch >= 0 && radius >= .49) {
                double a = 2 * Math.PI * Branch / items.Count;
                Child = radius < .51 ? -1 : NativeDirection(dx * Math.Cos(a) + dy * Math.Sin(a),
                    dy * Math.Cos(a) - dx * Math.Sin(a), items[Branch].children.Count, Child, diameter);
                return;
            }
            int next = NativeDirection(dx, dy, items.Count, Index, diameter);
            bool group = items[next].kind == "group";
            if (group && radius > .5) { Clear(); return; }
            Child = -1;
            if (next != Index) {
                Index = next;
                Branch = -1;
                OpenAt = group ? (long?)(ms + dwellMs) : null;
            } else if (OpenAt.HasValue && ms >= OpenAt.Value) {
                Branch = Index;
                OpenAt = null;
            }
        }

        public Sector Selected(List<Sector> items)
        {
            if (Index < 0) return null;
            var target = items[Index];
            if (target.kind == "group") target = Child < 0 ? target.Primary : target.children[Child];
            return target?.kind == "unassigned" ? null : target;
        }
    }
}
