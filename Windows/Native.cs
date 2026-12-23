using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static class Native
    {
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern int SetWindowLong(IntPtr window, int index, int value);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr insert, int x, int y, int w, int h, uint flags);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Point point, uint flags);
        [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
        [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
        private static extern int AssocQueryString(uint flags, int str, string association, string extra, StringBuilder result, ref uint size);
        [DllImport("shell32.dll")] private static extern int SHGetKnownFolderPath(ref Guid folder, uint flags, IntPtr token, out IntPtr path);

        [StructLayout(LayoutKind.Sequential)]
        private struct Rect { public int Left, Top, Right, Bottom; }

        public static bool Pressed(int key) => (GetAsyncKeyState(key) & 0x8000) != 0;
        public static void MakePassive(IntPtr hwnd) =>
            SetWindowLong(hwnd, -20, GetWindowLong(hwnd, -20) | 0x08000000 | 0x20 | 0x80);
        public static void PlaceOverlay(IntPtr hwnd, int x, int y, int size) =>
            SetWindowPos(hwnd, new IntPtr(-1), x, y, size, size, 0x10);

        public static double Scale(int x, int y)
        {
            uint dpi, ignored;
            return GetDpiForMonitor(MonitorFromPoint(new Point(x, y), 2), 0, out dpi, out ignored) == 0 && dpi > 0
                ? dpi / 96.0 : 1.0;
        }

        public static string Expand(string path)
        {
            switch (path) {
                case "~": return Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                case "~/Desktop": return Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                case "~/Documents": return Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
                case "~/Downloads":
                    var id = new Guid("374DE290-123F-4565-9164-39C4925E467B");
                    IntPtr result;
                    if (SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out result) == 0) {
                        try { return Marshal.PtrToStringUni(result); } finally { Marshal.FreeCoTaskMem(result); }
                    }
                    return Path.Combine(Expand("~"), "Downloads");
                default: return path;
            }
        }

        private static string DefaultBrowser()
        {
            uint size = 4096;
            var result = new StringBuilder((int)size);
            if (AssocQueryString(0x1000, 2, "https", "open", result, ref size) == 0 && File.Exists(result.ToString()))
                return result.ToString();
            throw new InvalidOperationException("没有找到默认浏览器。请在 Windows 中设置默认浏览器，或改用「打开应用」。");
        }

        public static void Run(Sector sector, IntPtr original)
        {
            string problem = sector.InvalidReason;
            if (problem != null) throw new InvalidOperationException(problem);
            string value = Expand(sector.target);
            switch (sector.kind) {
                case "screenshot": case "captureClipboard":
                    new Snip(sector.kind == "captureClipboard").Show(); return;
                case "folder":
                    if (!Directory.Exists(value)) throw new DirectoryNotFoundException("文件夹不存在。");
                    Process.Start(new ProcessStartInfo(value) { UseShellExecute = true }); return;
                case "terminal":
                    if (string.IsNullOrWhiteSpace(value)) value = Expand("~");
                    if (!Directory.Exists(value)) throw new DirectoryNotFoundException("工作目录不存在。");
                    Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"), "/D") {
                        WorkingDirectory = value, UseShellExecute = false }); return;
                case "application": case "browser":
                    string app = sector.kind == "browser" ? DefaultBrowser() : value;
                    if (!File.Exists(app)) throw new FileNotFoundException("找不到指定程序。");
                    Process.Start(new ProcessStartInfo(app) { UseShellExecute = false }); return;
                case "website":
                    Process.Start(new ProcessStartInfo(new Uri(value).AbsoluteUri) { UseShellExecute = true }); return;
                case "trash":
                    Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"),
                        "shell:RecycleBinFolder") { UseShellExecute = false }); return;
                case "window": Arrange(original, sector.placement); return;
                default: throw new InvalidOperationException("请先在编辑器中配置此动作。");
            }
        }

        private static readonly Dictionary<IntPtr, Tuple<uint,Rectangle>> history = new Dictionary<IntPtr, Tuple<uint,Rectangle>>();
        private static void Arrange(IntPtr hwnd, string op)
        {
            uint pid;
            Rect rect;
            if (hwnd == IntPtr.Zero || hwnd != GetForegroundWindow() || hwnd == GetShellWindow() ||
                GetWindowThreadProcessId(hwnd, out pid) == 0 || pid == Process.GetCurrentProcess().Id ||
                !GetWindowRect(hwnd, out rect))
                throw new InvalidOperationException("请先选中要整理的窗口，再唤出轮盘。");
            var screen = Forms.Screen.FromHandle(hwnd);
            var area = screen.WorkingArea;
            var displays = Forms.Screen.AllScreens.OrderBy(d => d.Bounds.Left).ThenBy(d => d.Bounds.Top).ToList();
            if ((op == "nextDisplay" || op == "previousDisplay") && displays.Count < 2)
                throw new InvalidOperationException("请连接另一台扩展显示器。");
            Tuple<uint, Rectangle> previous;
            if (history.TryGetValue(hwnd, out previous) && previous.Item1 != pid) {
                history.Remove(hwnd); previous = null;
            }
            if (op == "restore" && previous == null) throw new InvalidOperationException("此窗口没有还原记录。");
            if (IsZoomed(hwnd)) {
                ShowWindow(hwnd, 9);
                if (!GetWindowRect(hwnd, out rect)) return;
            }
            var before = Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
            var target = area;
            int midX = area.Left + area.Width / 2, midY = area.Top + area.Height / 2;
            switch (op) {
                case "restore":
                    target = previous.Item2;
                    if (!displays.Any(d => d.WorkingArea.Contains(target.Left + 30, target.Top + 20))) target = area;
                    break;
                case "nextDisplay": case "previousDisplay":
                    int source = displays.FindIndex(d => d.DeviceName == screen.DeviceName);
                    int index = (source + displays.Count + (op == "nextDisplay" ? 1 : -1)) % displays.Count;
                    var next = displays[index].WorkingArea;
                    double sx = next.Width / (double)area.Width, sy = next.Height / (double)area.Height;
                    int w = Math.Max(1, Math.Min(next.Width, (int)Math.Round(before.Width * sx)));
                    int h = Math.Max(1, Math.Min(next.Height, (int)Math.Round(before.Height * sy)));
                    target = new Rectangle(next.Left + Math.Max(0, Math.Min(next.Width-w, (int)((before.Left-area.Left)*sx))),
                        next.Top + Math.Max(0, Math.Min(next.Height-h, (int)((before.Top-area.Top)*sy))), w, h);
                    break;
                case "center":
                    int width = Math.Min(area.Width, before.Width), height = Math.Min(area.Height, before.Height);
                    target = new Rectangle(area.Left + (area.Width-width)/2, area.Top+(area.Height-height)/2, width, height);
                    break;
                default:
                    string lower = op.ToLowerInvariant();
                    target = Rectangle.FromLTRB(lower.EndsWith("right") ? midX : area.Left,
                        lower.StartsWith("bottom") ? midY : area.Top, lower.EndsWith("left") ? midX : area.Right,
                        lower.StartsWith("top") ? midY : area.Bottom);
                    break;
            }
            if (hwnd != GetForegroundWindow() || !SetWindowPos(hwnd, IntPtr.Zero, target.Left, target.Top,
                                                               target.Width, target.Height, 0x14))
                throw new InvalidOperationException("该窗口不支持调整，或焦点已切换。");
            if (op == "restore") history.Remove(hwnd);
            else if (previous == null) {
                if (history.Count >= 32) history.Remove(history.Keys.First());
                history[hwnd] = Tuple.Create(pid, before);
            }
        }
    }

    // Poll only modifier/button state. During a hold the temporary event callbacks look
    // exclusively at message types, never at the keys typed by the user.
    internal sealed class Monitor : IDisposable
    {
        private delegate IntPtr Callback(int code, IntPtr message, IntPtr data);
        [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr SetWindowsHookExW(int type, Callback callback, IntPtr module, uint thread);
        [DllImport("user32.dll")] private static extern bool UnhookWindowsHookEx(IntPtr handle);
        [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr handle, int code, IntPtr message, IntPtr data);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string name);

        private readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        private readonly Settings settings;
        private readonly Func<bool> blocked;
        private readonly Action<Sector, IntPtr> finished;
        private readonly Callback keyboard, mouse;
        private static readonly int[] Keys = { 0xA4, 0xA2, 0xA0 };
        private IntPtr keyHook, mouseHook, foreground;
        private bool held, interrupted;
        private readonly Stopwatch watch = new Stopwatch();
        private Overlay overlay;

        public Monitor(Settings settings, Func<bool> blocked, Action<Sector, IntPtr> finished)
        {
            this.settings = settings; this.blocked = blocked; this.finished = finished;
            keyboard = (code, msg, data) => {
                if (code >= 0 && (msg.ToInt32() == 0x100 || msg.ToInt32() == 0x104)) interrupted = true;
                return CallNextHookEx(IntPtr.Zero, code, msg, data);
            };
            mouse = (code, msg, data) => {
                if (code >= 0 && msg.ToInt32() != 0x200) interrupted = true;
                return CallNextHookEx(IntPtr.Zero, code, msg, data);
            };
            timer.Tick += Tick;
            timer.Start();
        }

        private void Tick(object sender, EventArgs args)
        {
            int trigger = Keys[settings.trigger];
            bool down = Native.Pressed(trigger);
            if (!held && !down) return;
            if (down && !held) {
                held = true;
                foreground = Native.GetForegroundWindow();
                interrupted = settings.paused || blocked() || foreground == IntPtr.Zero;
                if (!interrupted) {
                    watch.Restart();
                    IntPtr module = GetModuleHandle(null);
                    keyHook = SetWindowsHookExW(13, keyboard, module, 0);
                    mouseHook = SetWindowsHookExW(14, mouse, module, 0);
                    if (keyHook == IntPtr.Zero || mouseHook == IntPtr.Zero) interrupted = true;
                }
            }
            if (settings.paused || blocked() || foreground != Native.GetForegroundWindow() ||
                Native.Pressed(1) || Native.Pressed(2) || Native.Pressed(4) || Native.Pressed(27) ||
                Native.Pressed(0x5B) || Native.Pressed(0x5C) || Native.Pressed(0xA1) ||
                Native.Pressed(0xA3) || Native.Pressed(0xA5) || Keys.Any(k => k != trigger && Native.Pressed(k)))
                interrupted = true;

            if (interrupted || !down) {
                ReleaseHooks();
                var active = overlay;
                overlay = null;
                if (!down) held = false;
                active?.Complete(!interrupted && !down);
                return;
            }
            if (overlay == null && watch.ElapsedMilliseconds >= settings.delay) {
                overlay = new Overlay(settings.Active.actions, settings.size, false, settings.sound, item => {
                    if (item != null) finished(item, foreground);
                });
                overlay.Show();
            }
        }

        private void ReleaseHooks()
        {
            if (keyHook != IntPtr.Zero) UnhookWindowsHookEx(keyHook);
            if (mouseHook != IntPtr.Zero) UnhookWindowsHookEx(mouseHook);
            mouseHook = keyHook = IntPtr.Zero;
        }
        public void Dispose()
        {
            timer.Stop(); ReleaseHooks(); overlay?.Complete(false); overlay = null;
        }
    }
}
