using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using TinyPinyin;

namespace OrbitRing
{
    // The catalog is fixed until application discovery completes. Keep one scope's
    // encoded rows per open panel, never clipboard history or live file matches.
    internal sealed class SearchIndex
    {
        private readonly List<SearchEntry> items;
        private List<SearchEntry> rows;
        private string activeScope;
        // Reserve a JSON token row inside the reusable request. No large per-keypress
        // allocation even when the Start menu contains thousands of shortcuts.
        private byte[] request;

        internal SearchIndex(IEnumerable<SearchEntry> source) { items = source.ToList(); }

        internal List<SearchEntry> Results(string scope, string query)
        {
            if (activeScope != scope) {
                rows = SearchEntry.Candidates(items, scope);
                activeScope = scope;
                request = null;
            }
            return SearchEntry.Rank(rows, scope, query, ref request);
        }
    }

    internal sealed class SearchEntry
    {
        internal readonly string Scope, Title, Detail;
        internal readonly Action Choose;
        private readonly string[] fields;

        internal SearchEntry(string scope, string title, string detail, Action choose, string tags = "")
        {
            Scope = scope; Title = title; Detail = detail; Choose = choose;
            string name = title.ToLowerInvariant();
            string latin = scope == "clips" || scope == "files" || name.All(c => c < 128)
                ? name : PinyinHelper.GetPinyin(title, " ").ToLowerInvariant();
            string[] words = latin.Split(new[] {' ', '-', '_', '.', '/'}, StringSplitOptions.RemoveEmptyEntries);
            fields = new[] { name, string.Concat(words), new string(words.Select(w => w[0]).ToArray()),
                             (detail + " " + tags).ToLowerInvariant() };
        }

        private int Score(string term)
        {
            if (fields[0] == term) return 0;
            // An explicit shortcut wins over incidental initials (置顶 and 终端 both match zd).
            if (fields[0].StartsWith(term, StringComparison.Ordinal) ||
                (fields[2] == term && fields[3].Split((char[])null, StringSplitOptions.RemoveEmptyEntries).Contains(term))) return 1;
            if (fields[0].Contains(term) || fields[2] == term) return 2;
            if (fields[1].StartsWith(term, StringComparison.Ordinal) || fields[2].StartsWith(term, StringComparison.Ordinal)) return 3;
            if (fields[3].Contains(term)) return 4;
            return fields[1].Contains(term) ? 5 : -1;
        }

        internal static List<SearchEntry> Candidates(IEnumerable<SearchEntry> source, string scope) =>
            source.Where(x => x.Scope == scope || (scope == "all" && x.Scope != "clips" && x.Scope != "files")).ToList();

        internal static List<SearchEntry> Results(IEnumerable<SearchEntry> source, string scope, string query)
        {
            byte[] request = null;
            return Rank(Candidates(source, scope), scope, query, ref request);
        }

        internal static List<SearchEntry> Rank(List<SearchEntry> rows, string scope, string query, ref byte[] request)
        {
            if (rows.Count == 0) return new List<SearchEntry>();
            var terms = query.ToLowerInvariant().Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            if (terms.Length == 0) return rows.Take(60).ToList();
            if (scope == "clips") return rows.Where(row => terms.All(term => row.Score(term) >= 0)).Take(60).ToList();
            if (scope != "files" && RustCore.SupportsSearch && terms.Length <= 64 && rows.Count < 7500) {
                try {
                    // Operation 11 accepts [terms, row1, ...]. Use JSON whitespace between
                    // the query and comma so a shorter query never inherits prior characters.
                    const int capacity = 2048; // 256 UTF-16 units, even when JSON-escaped.
                    var tokens = Json.Write(terms);
                    if (tokens.Length <= capacity) {
                        if (request == null) {
                            var data = Json.Write(rows.Select(r => r.fields).ToArray());
                            request = new byte[1 + capacity + data.Length];
                            request[0] = (byte)'[';
                            request[1 + capacity] = (byte)',';
                            Buffer.BlockCopy(data, 1, request, 2 + capacity, data.Length - 1);
                        }
                        Buffer.BlockCopy(tokens, 0, request, 1, tokens.Length);
                        for (int i = 1 + tokens.Length; i <= capacity; i++) request[i] = (byte)' ';
                        var indexes = Json.Read<int[]>(RustCore.Config(RustCore.ConfigOp.SearchRank, request), 512);
                        if (indexes.All(i => i >= 0 && i < rows.Count)) return indexes.Select(i => rows[i]).ToList();
                    }
                } catch (Exception e) when (e is InvalidDataException || e is SerializationException) {
                    // Earlier v4 DLLs have no ranking operation.
                }
            }
            int Rank(SearchEntry row) {
                int sum = 0;
                foreach (var term in terms) {
                    int score = row.Score(term);
                    if (score < 0) return -1;
                    sum += score;
                }
                return sum;
            }
            return rows.Select(row => new { row, score = Rank(row) }).Where(x => x.score >= 0)
                .OrderBy(x => x.score).Take(60).Select(x => x.row).ToList();
        }

        internal static SearchEntry ActionRow(Sector item, bool pinned, Action run)
        {
            bool pin = item.kind == "window" && item.placement == "toggleTopmost";
            var tags = item.kind + " " + item.placement;
            if (pin) tags += " 置顶 取消置顶 zd qxzd";
            if (item.placement == "minimize") tags += " 最小化 zxh";
            var result = new SearchEntry("actions", pin && pinned ? "取消置顶" : item.Label, Sector.Titles[item.kind], run, tags);
            // Keep the same shortcut when the visible command changes to 取消置顶.
            if (pin && pinned) result.fields[2] = "zd";
            return result;
        }

        internal static IEnumerable<Sector> Actions(Settings settings, Profile profile)
        {
            var covered = new HashSet<string>();
            if (profile != null) {
                foreach (var root in WheelMenus.Present(profile.actions, settings.tools, true)) {
                    if (root.release?.kind == "color") { covered.Add("color"); yield return root.release; }
                    foreach (var action in root.kind == "group" ? root.children : new List<Sector> { root }) {
                        if (action.kind == "layoutRef" || action.kind == "search" || action.kind == "scene" || action.kind == "plugin" ||
                            action.kind == LocalScript.Reference || action.InvalidReason != null) continue;
                        covered.Add(action.kind + action.placement);
                        yield return action;
                    }
                }
            }
            foreach (var placement in Sector.Placements.Keys)
                if (!covered.Contains("window" + placement)) yield return new Sector("window") { placement = placement };
            foreach (string kind in new[] { "terminal", "browser", "captureClipboard", "screenshot", "color", "colorHex", "colorRGB", "colorHSL", "recentColors" })
                if (!covered.Contains(kind)) yield return new Sector(kind) { browserMode = kind == "browser" ? "tab" : null };
            foreach (var scene in settings.scenes) yield return new Sector("scene", scene.recipe.name, scene.id);
            foreach (var plugin in settings.plugins.Where(p => p.enabled))
                foreach (var command in plugin.manifest.commands)
                    yield return new Sector("plugin", command.name, plugin.manifest.id + "/" + command.id);
        }
    }
}

namespace OrbitRing
{
    internal static class PreferenceIndex
    {
        private static readonly string[] Categories = {
            "触发与手势 按住时长 鼠标 快速划选 连续划选 轮盘直径 子菜单停留 转向距离 转角 Alt 诊断 试按 练习 边界保护 防误触",
            "外观与反馈 动效 主题 音量 声音 音效",
            "应用规则 专属 轮盘方案 默认轮盘",
            "窗口管理 组合布局 项目工作区 项目窗口 返回编辑器 返回终端 补开 窗口标题 检查匹配 自动排窗 还原整组 1/3 2/3 划选时预览窗口位置 窗口布局 最小化 置顶 取消置顶 快捷操作 分屏 左半屏 右半屏 最大化 还原 居中 多显示器",
            "划词工具 选中文字 划词轮盘 搜索 翻译 大小写 JSON 时间戳",
            "截图与贴图 冻结 快照 延时 指针 截图快捷键 预览 停留 时长 标注 识字 OCR 翻译 历史 取色",
            "剪贴板 历史 智能粘贴 纯文本 图片 排除 HEX RGB HSL 取色 格式 最近颜色",
            "文件与资源管理器 终端 默认 terminal powershell Git Bash Windows Terminal Ghostty cmd 命令提示符 目录 跟随当前路径 选中项 拖拽 收藏夹 编辑器",
            "插件与工作流 场景 脚本管理 自动化 条件 Python",
            "快捷键 超级搜索 Ctrl 空格 全局 撤销 重做 复制分区",
            "通用设置 检查更新 版本 效率工具"
        };
        internal static string[] Find(string query)
        {
            var terms = query.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            return Categories.Where(c => terms.All(t => c.IndexOf(t, StringComparison.OrdinalIgnoreCase) >= 0))
                .Select(c => c.Split(' ')[0]).ToArray();
        }
    }
}
