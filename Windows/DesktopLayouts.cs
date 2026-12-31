using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using System.Windows.Threading;

namespace OrbitRing
{
    internal static partial class Native
    {
        [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr hwnd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hwnd, System.Text.StringBuilder text, int count);

        private static string LayoutCaption(IntPtr hwnd)
        {
            var text = new System.Text.StringBuilder(4096);
            int length = GetWindowText(hwnd, text, text.Capacity);
            if (length == text.Capacity - 1) throw new InvalidOperationException("窗口标题过长，无法确认目标。");
            return text.ToString();
        }

        internal static string InspectLayoutSlot(LayoutSlot slot)
        {
            var match = ReadGroupWindow(slot.path, slot.titleRule);
            string title = match == null ? null : LayoutCaption(match.handle);
            if (match == null || !LayoutTitle.Matches(title, slot.titleRule))
                return "未找到匹配的普通窗口，请检查应用、窗口状态和标题。";
            return "匹配到一个窗口，未移动。\n" + (string.IsNullOrEmpty(title) ? slot.Name : title);
        }

        internal sealed class GroupWindow
        {
            internal IntPtr handle;
            internal uint pid;
            internal string path, titleRule;
            internal Rectangle before, target, applied;

            internal bool Same(GroupWindow other) => other != null && handle == other.handle && pid == other.pid;
            internal void Move(bool undo)
            {
                var current = ReadGroupWindow(path, titleRule);
                if (!Same(current) || current.before != (undo ? applied : before))
                    throw new InvalidOperationException(Path.GetFileName(path) + " 窗口已变化，操作已取消。");
                var goal = undo ? before : target;
                // SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER
                if (!SetWindowPos(handle, IntPtr.Zero, goal.X, goal.Y, goal.Width, goal.Height, 0x214) ||
                    !GetWindowRect(handle, out var frame))
                    throw new InvalidOperationException(Path.GetFileName(path) + " 未接受窗口调整。");
                applied = Rectangle.FromLTRB(frame.Left, frame.Top, frame.Right, frame.Bottom);
            }
        }

        internal static bool RunningForLayout(string path)
        {
            bool found = false;
            foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(path))) {
                using (process) {
                    if (LocalApp.Comparer.Equals(ExecutableForProcess((uint)process.Id), path)) found = true;
                }
            }
            return found;
        }

        internal static HashSet<IntPtr> GroupHandles() => WindowSnapshot();
        internal static string VisiblePath(IntPtr hwnd) => VisibleApp(hwnd) ? ExecutableFor(hwnd) : null;

        internal static GroupWindow ReadGroupWindow(string path, string titleRule)
        {
            var matches = WindowSnapshot().Where(h => LocalApp.Comparer.Equals(VisiblePath(h), path) &&
                (string.IsNullOrEmpty(titleRule) || LayoutTitle.Matches(LayoutCaption(h), titleRule))).Take(2).ToList();
            if (matches.Count == 0) return null;
            if (matches.Count > 1) throw new InvalidOperationException(Path.GetFileName(path) + " 匹配到多个窗口，请细化标题或只保留一个。");
            var h = matches[0];
            if (GetWindowThreadProcessId(h, out var pid) == 0 || pid == Process.GetCurrentProcess().Id ||
                !IsWindowEnabled(h) || IsIconic(h) || IsZoomed(h))
                throw new InvalidOperationException(Path.GetFileName(path) + " 请先恢复为普通窗口并关闭对话框。");
            if (!GetWindowRect(h, out var frame) || frame.Right <= frame.Left || frame.Bottom <= frame.Top) return null;
            return new GroupWindow { handle = h, pid = pid, path = path, titleRule = titleRule,
                before = Rectangle.FromLTRB(frame.Left, frame.Top, frame.Right, frame.Bottom) };
        }
    }

    internal static class DesktopLayouts
    {
        private const int Limit = 512 * 1024;
        private static string file;
        private static Func<bool> listening, enabled;
        private static readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        private static HashSet<IntPtr> visible;
        private static CancellationTokenSource running;
        private static List<Native.GroupWindow> last = new List<Native.GroupWindow>();
        private static string previousDesktop;

        internal static List<LayoutGroup> Groups { get; private set; } = new List<LayoutGroup>();
        internal static IEnumerable<Sector> Commands => Groups.Select(g => new Sector("layoutRef", g.name, g.id))
            .Concat(new[] { new Sector("layoutRef", "还原整组窗口", "undo") })
            .Concat(Groups.Where(g => g.workspace != null).SelectMany(g => ProjectCommand.All.Select(c =>
                new Sector("layoutRef", c.Title + " · " + g.name, c.Target(g.id)))));

        internal static void Start(string directory, Func<bool> listen, Func<bool> active)
        {
            file = Path.Combine(directory, "window-layouts.json");
            listening = listen;
            enabled = active;
            if (File.Exists(file)) {
                try {
                    var groups = Json.Read<List<LayoutGroup>>(File.ReadAllBytes(file), Limit);
                    foreach (var group in groups) group.Validate();
                    Groups = groups;
                } catch (Exception) {
                    file = null;
                    DesktopTools.Notify("组合布局文件无法读取，请检查 window-layouts.json。");
                }
            }
            timer.Tick += OnLaunch;
            RefreshWatcher();
        }

        internal static void Save(LayoutGroup draft, bool delete = false)
        {
            if (file == null) throw new InvalidOperationException("布局存储不可用。");
            if (running != null) throw new InvalidOperationException("请先停止当前布局。");
            var groups = Groups.Where(g => g.id != draft.id).Select(g => g.Copy()).ToList();
            if (!delete) {
                draft.name = draft.name.Trim();
                draft.Validate();
                if (groups.Any(g => g.name == draft.name)) throw new InvalidOperationException("布局名称已存在。");
                if (draft.workspace != null && groups.Any(g => g.workspace?.reference == draft.workspace.reference))
                    throw new InvalidOperationException("该工作区已绑定其他布局，请先解除原绑定。");
                if (draft.automatic) foreach (var other in groups) other.automatic = false;
                groups.Add(draft.Copy());
            }
            var bytes = Json.Write(groups);
            if (bytes.Length > Limit) throw new InvalidDataException("布局文件过大。");
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            string temp = file + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(temp, bytes);
                if (File.Exists(file)) File.Replace(temp, file, file + ".bak");
                else File.Move(temp, file);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
            if (delete || Groups.FirstOrDefault(g => g.id == draft.id)?.workspace?.Same(draft.workspace) != true)
                ProjectWindows.Forget(draft.id);
            Groups = groups;
            RefreshWatcher(reset: true);
        }

        internal static void RefreshWatcher(bool reset = false)
        {
            bool watch = listening?.Invoke() == true && Groups.Any(g => g.automatic);
            if (!reset && timer.IsEnabled == watch) return;
            timer.Stop();
            // Windows opened during pause or sleep belong to the new baseline.
            visible = watch ? Native.GroupHandles() : null;
            if (watch) timer.Start();
        }

        private static void OnLaunch(object sender, EventArgs args)
        {
            if (visible == null || running != null) return;
            var previous = visible;
            visible = Native.GroupHandles();
            if (visible.IsSubsetOf(previous) || !enabled()) return;
            var group = Groups.First(g => g.automatic);
            var added = visible.Where(handle => !previous.Contains(handle));
            var paths = new HashSet<string>(added.Select(Native.VisiblePath).Where(s => s != null), LocalApp.Comparer);
            var targets = group.slots.Where(s => paths.Contains(s.path)).ToList();
            if (targets.Count == 0) return;
            var single = group.Copy();
            single.slots = targets;
            single.launch = false;
            Begin(single);
        }

        internal static void Cancel() => running?.Cancel();

        private static async void RunSession(ProjectCommand command, string id)
        {
            try { await ProjectWindows.Run(command, id); }
            catch (Exception ex) { DesktopTools.Notify("项目窗口操作未确认。" + ex.Message); }
        }

        internal static void Run(string id)
        {
            if (running != null) { DesktopTools.Notify("正在排列窗口，请稍候。"); return; }
            var command = ProjectCommand.Parse(id, out string groupID);
            if (command != null) {
                RunSession(command, groupID);
                return;
            }
            if (id == "undo") {
                if (last.Count == 0) { DesktopTools.Notify("还没有可还原的组合布局。"); return; }
                if (previousDesktop != Desktop()) { DesktopTools.Notify("显示器已变化，请恢复原显示器后再试。"); return; }
                last = Restore(last);
                DesktopTools.Notify(last.Count == 0 ? "已还原整组窗口" : "窗口已变化，部分未能还原。");
                return;
            }
            var group = Groups.FirstOrDefault(g => g.id == id);
            if (group == null) { DesktopTools.Notify("找不到组合布局，请重新绑定。"); return; }
            Begin(group);
        }

        private static string Desktop() => string.Join("|", Screen.AllScreens.Select(s => s.DeviceName + s.WorkingArea));

        internal static LayoutGroup Capture(LayoutGroup draft)
        {
            if (draft.slots.Count == 0) throw new InvalidOperationException("请先添加应用。");
            var result = draft.Copy();
            foreach (var item in result.slots) {
                var window = Native.ReadGroupWindow(item.path, item.titleRule) ?? throw new InvalidOperationException("请先打开 " + item.Name);
                var screen = Screen.FromHandle(window.handle);
                item.Record(window.before, screen.WorkingArea, screen.DeviceName);
            }
            return result;
        }

        internal static void AfterWorkspace(WorkflowDraft draft)
        {
            string reference = draft.File.id + "/" + draft.Current.id;
            var matches = Groups.Where(g => g.workspace?.reference == reference).ToArray();
            if (matches.Length == 0) return;
            if (matches.Length != 1 || !matches[0].workspace.Same(LayoutWorkspace.From(draft))) {
                DesktopTools.Notify("项目目录或编辑器已变化，未排列窗口。请重新绑定工作区。");
                return;
            }
            if (running != null) { DesktopTools.Notify("已有布局正在运行，已跳过工作区布局。"); return; }
            Begin(matches[0], true);
        }

        private static async void Begin(LayoutGroup group, bool fromWorkspace = false)
        {
            if (DesktopTools.Session.Suspended) return;
            running = CancellationTokenSource.CreateLinkedTokenSource(DesktopTools.Session.Token);
            try {
                group.Validate();
                var token = running.Token;
                string desktop = Desktop();
                IntPtr front = Native.GetForegroundWindow();
                var clock = Stopwatch.StartNew();
                var missing = new List<LayoutSlot>();
                foreach (var item in group.slots) {
                    if (item.screen != "" && !Screen.AllScreens.Any(s => s.DeviceName == item.screen))
                        throw new InvalidOperationException(item.Name + " 的显示器未连接。");
                    if (!File.Exists(item.path)) throw new InvalidOperationException(item.Name + " 不存在。");
                    if (Native.ReadGroupWindow(item.path, item.titleRule) == null && !Native.RunningForLayout(item.path)) missing.Add(item);
                }
                if (!fromWorkspace && !group.launch && missing.Count != 0)
                    throw new InvalidOperationException("请先打开 " + string.Join("、", missing.Select(s => s.Name)));
                if (!fromWorkspace) foreach (var item in missing) {
                    token.ThrowIfCancellationRequested();
                    using (Process.Start(new ProcessStartInfo(item.path) { UseShellExecute = false })) { }
                }
                var prior = new List<Native.GroupWindow>();
                while (true) {
                    token.ThrowIfCancellationRequested();
                    var foreground = Native.GetForegroundWindow();
                    if (desktop != Desktop() || (foreground != front &&
                        !(fromWorkspace ? group.slots : missing).Any(s => LocalApp.Comparer.Equals(s.path, Native.ExecutableFor(foreground)))))
                        throw new InvalidOperationException("前台窗口或显示器已变化，操作已取消。");
                    var moves = new List<Native.GroupWindow>();
                    string waiting = group.name;
                    foreach (var item in group.slots) {
                        var window = Native.ReadGroupWindow(item.path, item.titleRule);
                        if (window == null) {
                            waiting = item.Name + (string.IsNullOrEmpty(item.titleRule) ? "" : "「" + item.titleRule + "」");
                            break;
                        }
                        var screen = item.screen == "" ? Screen.FromHandle(window.handle) :
                            Screen.AllScreens.Single(s => s.DeviceName == item.screen);
                        window.target = item.Target(screen.WorkingArea);
                        moves.Add(window);
                    }
                    if (clock.Elapsed.TotalSeconds >= group.timeout)
                        throw new InvalidOperationException("等待 " + waiting + " 窗口就绪超时，未执行布局。");
                    if (moves.Count == group.slots.Count && prior.Count == moves.Count &&
                        moves.Zip(prior, (a,b) => a.Same(b) && a.before == b.before).All(same => same)) {
                        Apply(moves, desktop, foreground);
                        return;
                    }
                    prior = moves;
                    await Task.Delay(220, token);
                }
            } catch (OperationCanceledException) { DesktopTools.Notify("已停止，已打开的应用会保留。"); }
            catch (Exception ex) { DesktopTools.Notify(ex.Message); }
            finally { running.Dispose(); running = null; if (visible != null) visible = Native.GroupHandles(); }
        }

        private static List<Native.GroupWindow> Restore(List<Native.GroupWindow> moves)
        {
            var skipped = new List<Native.GroupWindow>();
            foreach (var window in moves) {
                try { window.Move(true); if (window.applied != window.before) skipped.Add(window); }
                catch (InvalidOperationException) { skipped.Add(window); }
            }
            return skipped;
        }

        private static void Apply(List<Native.GroupWindow> moves, string desktop, IntPtr foreground)
        {
            var done = new List<Native.GroupWindow>();
            try {
                foreach (var window in moves.Where(w => w.target != w.before)) {
                    if (Native.GetForegroundWindow() != foreground || Desktop() != desktop)
                        throw new InvalidOperationException("前台窗口或显示器已变化，操作已取消。");
                    window.Move(false);
                    done.Add(window);
                }
            } catch (Exception ex) {
                var remaining = Restore(done);
                if (remaining.Count > 0) { last = remaining; previousDesktop = desktop; }
                throw new InvalidOperationException(ex.Message + (remaining.Count > 0 ? " 部分窗口未能回退。" : ""));
            }
            if (done.Count > 0) { last = done; previousDesktop = desktop; }
            DesktopTools.Notify("已排列 " + moves.Count + " 个窗口" +
                (done.Any(w => w.applied != w.target) ? "，部分尺寸受限。" : ""));
        }
    }
}
