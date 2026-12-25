using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static class Native
    {
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        private delegate bool WindowCallback(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumWindows(WindowCallback callback, IntPtr data);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr window, int command);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
        [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref LastInputInfo info);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern int SetWindowLong(IntPtr window, int index, int value);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr insert, int x, int y, int w, int h, uint flags);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(Point point, uint flags);
        [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("kernel32.dll")] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool QueryFullProcessImageName(
            IntPtr handle, uint flags, StringBuilder name, ref int length);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
        [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
        [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
        private static extern int AssocQueryString(uint flags, int str, string association, string extra, StringBuilder result, ref uint size);
        [DllImport("shell32.dll")] private static extern int SHGetKnownFolderPath(ref Guid folder, uint flags, IntPtr token, out IntPtr path);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SHDefExtractIcon(string file, int index, uint flags, out IntPtr large, IntPtr small, uint size);
        [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr icon);

        // Ask the shell for a specific frame from the EXE, including the small tray artwork.
        public static Icon ApplicationIcon(int pixels)
        {
            string file = typeof(Native).Assembly.Location;
            if (SHDefExtractIcon(file, 0, 0, out var handle, IntPtr.Zero, (uint)pixels) != 0 || handle == IntPtr.Zero)
                return Icon.ExtractAssociatedIcon(file);
            try {
                using (var icon = Icon.FromHandle(handle)) return (Icon)icon.Clone();
            } finally { DestroyIcon(handle); }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct Rect { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        private struct LastInputInfo { public uint Size, Time; }

        public static uint? LastInputTime()
        {
            var info = new LastInputInfo { Size = (uint)Marshal.SizeOf<LastInputInfo>() };
            return GetLastInputInfo(ref info) ? info.Time : (uint?)null;
        }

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

        // Resolve the full path for app rules and candidate browser windows.
        public static string ExecutableFor(IntPtr window)
        {
            uint pid;
            if (window == IntPtr.Zero || GetWindowThreadProcessId(window, out pid) == 0 || pid == 0) return null;
            const uint QueryLimitedInformation = 0x1000;
            IntPtr process = OpenProcess(QueryLimitedInformation, false, pid);
            if (process == IntPtr.Zero) return null;
            try {
                int length = 32768;
                var name = new StringBuilder(length);
                return QueryFullProcessImageName(process, 0, name, ref length) ? LocalApp.Canonical(name.ToString()) : null;
            } finally { CloseHandle(process); }
        }

        private static string AssociatedExecutable(string association, uint flags)
        {
            uint size = 4096;
            var result = new StringBuilder((int)size);
            if (AssocQueryString(flags, 2, association, "open", result, ref size) != 0) return null;
            var path = LocalApp.Canonical(result.ToString());
            return path != null && File.Exists(path) ? path : null;
        }

        public static string SystemBrowser() => AssociatedExecutable("https", 0x1000);

        public static List<Browser> Browsers()
        {
            var paths = new HashSet<string>(LocalApp.Comparer);
            var system = SystemBrowser();
            if (system != null) paths.Add(system);
            foreach (var hive in new[] { RegistryHive.CurrentUser, RegistryHive.LocalMachine })
            foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 }) {
                try {
                    using (var root = RegistryKey.OpenBaseKey(hive, view))
                    using (var clients = root.OpenSubKey(@"SOFTWARE\Clients\StartMenuInternet")) {
                        if (clients == null) continue;
                        foreach (var key in clients.GetSubKeyNames()) {
                            using (var schemes = clients.OpenSubKey(key + @"\Capabilities\URLAssociations")) {
                                string id = schemes?.GetValue("https") as string;
                                if (string.IsNullOrWhiteSpace(id) || schemes.GetValue("http") == null) continue;
                                // Resolve only registered executables. Never evaluate shell commands or icon paths.
                                var path = AssociatedExecutable(id, 0);
                                if (path != null) paths.Add(path);
                            }
                        }
                    }
                } catch (UnauthorizedAccessException) { }
                  catch (System.Security.SecurityException) { }
                  catch (IOException) { }
            }
            return paths.Select(p => new Browser(p, DisplayName(p))).OrderBy(b => b.Name).ToList();
        }

        public static string DisplayName(string path)
        {
            try {
                var name = FileVersionInfo.GetVersionInfo(path).ProductName;
                if (!string.IsNullOrWhiteSpace(name) && !name.Any(char.IsControl) && name.Length <= 80) return name;
            } catch (Exception) { }
            return Path.GetFileNameWithoutExtension(path);
        }

        private static string DefaultBrowser()
        {
            string path = SystemBrowser();
            if (path != null) return path;
            throw new InvalidOperationException("没有找到默认浏览器。请在 Windows 中设置默认浏览器，或改用「打开应用」。");
        }

        // An application can have many processes and multiple windows per process.
        // Prefer the frontmost normal window, falling back to a minimized one.
        internal static IntPtr FindApplicationWindow(string path)
        {
            var candidates = new HashSet<uint>();
            foreach (var process in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(path))) {
                using (process) candidates.Add((uint)process.Id);
            }
            if (candidates.Count == 0) return IntPtr.Zero;
            const uint GW_OWNER = 4;
            const int WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, DWMWA_CLOAKED = 14;
            IntPtr match = IntPtr.Zero;
            EnumWindows((window, _) => {
                if (GetWindowThreadProcessId(window, out uint pid) == 0 || !candidates.Contains(pid) ||
                    !IsWindowVisible(window) || GetWindow(window, GW_OWNER) != IntPtr.Zero ||
                    (GetWindowLong(window, -20) & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) != 0 ||
                    !LocalApp.Comparer.Equals(ExecutableFor(window), path)) return true;
                if (DwmGetWindowAttribute(window, DWMWA_CLOAKED, out int cloaked, sizeof(int)) == 0 && cloaked != 0)
                    return true;
                bool minimized = IsIconic(window);
                if (!minimized || match == IntPtr.Zero) match = window;
                return minimized;
            }, IntPtr.Zero);
            return match;
        }

        internal static void ActivateWindow(IntPtr window, string path, System.Threading.CancellationToken token = default)
        {
            const int SW_RESTORE = 9;
            var previous = GetForegroundWindow();
            if (IsIconic(window)) ShowWindowAsync(window, SW_RESTORE);
            if (previous == window || SetForegroundWindow(window)) return;

            // A passive wheel doesn't own the foreground. Ask the existing
            // window for focus off the dispatcher, only while the caller is unchanged.
            var input = LastInputTime();
            Task.Run(() => {
                try {
                    var target = AutomationElement.FromHandle(window);
                    if (!token.IsCancellationRequested && target != null && LocalApp.Comparer.Equals(ExecutableFor(window), path) &&
                        GetForegroundWindow() == previous && LastInputTime() == input)
                        target.SetFocus();
                } catch (ElementNotAvailableException) { }
                  catch (InvalidOperationException) { }
                  catch (COMException) { }
            });
        }

        private static void OpenBrowser(string path)
        {
            var window = FindApplicationWindow(path);
            if (window != IntPtr.Zero) { ActivateWindow(window, path); return; }

            // A background browser process may hand off to another process.
            // Wait for its first window without blocking the gesture dispatcher.
            var previous = GetForegroundWindow();
            var input = LastInputTime();
            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
            var elapsed = Stopwatch.StartNew();
            timer.Tick += (s, e) => {
                if (elapsed.ElapsedMilliseconds >= 5000 || GetForegroundWindow() != previous || LastInputTime() != input) {
                    timer.Stop();
                    return;
                }
                IntPtr created;
                try { created = FindApplicationWindow(path); }
                catch (InvalidOperationException) { timer.Stop(); return; }
                catch (System.ComponentModel.Win32Exception) { timer.Stop(); return; }
                if (created == IntPtr.Zero) return;
                timer.Stop();
                if (GetForegroundWindow() == previous && LastInputTime() == input) ActivateWindow(created, path);
            };
            timer.Start();
        }

        internal static ProcessStartInfo DesktopApp(string path, string arguments = "")
        {
            var info = new ProcessStartInfo(path, arguments) { UseShellExecute = false };
            // Electron launchers sometimes run OrbitRing with their own Node mode still set.
            info.EnvironmentVariables.Remove("ELECTRON_RUN_AS_NODE");
            return info;
        }

        public static void Run(Sector sector, IntPtr original, string terminalPath)
        {
            string problem = sector.InvalidReason;
            if (problem != null) throw new InvalidOperationException(problem);
            string value = Expand(sector.target);
            var browser = sector.UsesBrowser && !string.IsNullOrEmpty(sector.browserID)
                ? Browser.Resolve(Browsers(), sector.browserID) : null;
            switch (sector.kind) {
                case "screenshot": case "captureClipboard":
                    new Snip(sector.kind == "captureClipboard").Show(); return;
                case "folder":
                    if (!Directory.Exists(value)) throw new DirectoryNotFoundException("文件夹不存在。");
                    Process.Start(new ProcessStartInfo(value) { UseShellExecute = true })?.Dispose(); return;
                case "terminal":
                    Process.Start(Terminal.StartInfo(terminalPath, value, original))?.Dispose(); return;
                case "application": case "browser":
                    string app = sector.kind == "browser" ? (browser?.Path ?? DefaultBrowser()) : value;
                    if (!File.Exists(app)) throw new FileNotFoundException("找不到指定程序。");
                    if (sector.kind == "browser") { OpenBrowser(app); return; }
                    Process.Start(DesktopApp(app))?.Dispose(); return;
                case "website":
                    if (browser == null) Process.Start(new ProcessStartInfo(new Uri(value).AbsoluteUri) { UseShellExecute = true });
                    else Process.Start(new ProcessStartInfo(browser.Path, Browser.WebArgument(value)) { UseShellExecute = false });
                    return;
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

    // Keyboard activation polls modifier state. Mouse mode additionally reserves one
    // button. The temporary keyboard hook observes message types, never typed keys.
    internal sealed class Monitor : IDisposable
    {
        private delegate IntPtr Callback(int code, IntPtr message, IntPtr data);
        [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr SetWindowsHookExW(int type, Callback callback, IntPtr module, uint thread);
        [DllImport("user32.dll")] private static extern bool UnhookWindowsHookEx(IntPtr handle);
        [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr handle, int code, IntPtr message, IntPtr data);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string name);

        private readonly DispatcherTimer timer = new DispatcherTimer();
        private readonly TriggerPolling polling = new TriggerPolling(Native.LastInputTime);
        private readonly Settings settings;
        private readonly CuePlayer audio;
        private readonly Func<bool> blocked;
        private readonly Action<Sector, IntPtr> finished;
        private readonly Callback keyboard, mouse;
        private readonly TriggerGate gate = new TriggerGate();
        private readonly Callback buttonCallback;
        private IntPtr buttonHook, buttonWindow;
        private int capturedButton, configured = -1;
        private IntPtr keyHook, mouseHook, foreground;
        private bool held, interrupted, sessionLocked, sleeping, disposed;
        private readonly Stopwatch watch = new Stopwatch();
        private Overlay overlay;
        private Profile heldProfile;
        private Point origin;
        private Rectangle work;
        private double scale, clearance, factor;
        private bool fast;


        public Monitor(Settings settings, CuePlayer audio, Func<bool> blocked, Action<Sector, IntPtr> finished)
        {
            this.settings = settings; this.audio = audio; this.blocked = blocked; this.finished = finished;
            keyboard = (code, msg, data) => {
                if (code >= 0 && gate.InterruptsHold(msg.ToInt32(), Marshal.ReadInt32(data))) interrupted = true;
                return CallNextHookEx(IntPtr.Zero, code, msg, data);
            };
            mouse = (code, msg, data) => {
                if (code >= 0 && msg.ToInt32() != 0x200) interrupted = true;
                return CallNextHookEx(IntPtr.Zero, code, msg, data);
            };
            buttonCallback = ButtonEvent;
            timer.Tick += Tick;
            probeTimer.Tick += (_, __) => FinishProbe(probeWatch.IsRunning ?
                "试按超时，请松开触发键后再试。" : "未检测到触发，请核对偏好设置中的触发键。");
            SystemEvents.SessionSwitch += SessionChanged;
            SystemEvents.PowerModeChanged += PowerChanged;
            Refresh();
        }

        private readonly DispatcherTimer probeTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(12) };
        private Action<string> probe;
        private int probeMouse;
        private IntPtr probeWindow;
        private readonly Stopwatch probeWatch = new Stopwatch();
        private string probeProblem;
        internal bool Diagnosing => probe != null;

        internal void Diagnose(Action<string> result)
        {
            if (Diagnosing) { FinishProbe("已取消试按。"); return; }
            if (settings.paused || !timer.IsEnabled) { result("监听已暂停，请先恢复监听。"); return; }
            if (held || capturedButton != 0 || blocked()) { result("请先松开触发键并结束当前操作。"); return; }
            if (TriggerBinding.IsMouse(configured) && buttonHook == IntPtr.Zero) {
                result("未能连接鼠标监听，请重新启用监听。"); return;
            }
            probe = result;
            probeWatch.Reset();
            probeWindow = IntPtr.Zero;
            probeMouse = 0;
            probeProblem = null;
            interrupted = false;
            gate.Reset(PressedMask() != 0);
            probeTimer.Start();
        }

        private void FinishProbe(string message)
        {
            if (!Diagnosing) return;
            probeTimer.Stop();
            ReleaseHooks();
            var notify = probe;
            probe = null;
            probeMouse = 0;
            probeWatch.Reset();
            gate.Reset(PressedMask() != 0);
            notify(message);
        }

        private void ObserveProbe()
        {
            int mask = PressedMask();
            int wanted = TriggerBinding.Mask(configured);
            if (!probeWatch.IsRunning) {
                if (!gate.Down(wanted, mask, false, out var conflict)) {
                    if (conflict && (mask & wanted) == wanted) FinishProbe("触发键与其他输入同时按下。请单独试按。");
                    return;
                }
                probeWatch.Start();
                probeWindow = Native.GetForegroundWindow();
                var path = Native.ExecutableFor(probeWindow);
                if (path == null) probeProblem = "无法识别当前应用。";
                else if (settings.Resolve(path) == null) probeProblem = "当前应用已停用轮盘，请检查应用规则。";
                keyHook = SetWindowsHookExW(13, keyboard, GetModuleHandle(null), 0);
                if (!TriggerBinding.IsMouse(configured))
                    mouseHook = SetWindowsHookExW(14, mouse, GetModuleHandle(null), 0);
                if (keyHook == IntPtr.Zero) probeProblem = "键盘监听未连接，请重新启用监听。";
            }
            if (Native.GetForegroundWindow() != probeWindow) probeProblem = "试按期间前台窗口发生变化。";
            if (interrupted || (mask & ~wanted) != 0) probeProblem = "其他按键或鼠标操作打断了长按。";
            if ((mask & wanted) == wanted) return;
            long ms = probeWatch.ElapsedMilliseconds;
            FinishProbe(probeProblem ?? (ms < settings.delay ?
                "仅按住 " + ms + " 毫秒，长按需 " + settings.delay + " 毫秒。可在偏好设置调整。" :
                "已检测到长按 " + ms + " 毫秒。可用「试用轮盘」练习方向。"));
        }

        private int PressedMask()
        {
            // An observed mouse press passes through to the application. Do not
            // count the selected button again as an unrelated input.
            int activeButton = Diagnosing ? probeMouse : capturedButton;
            int mask = (Native.Pressed(0xA4) ? 1 : 0) | (Native.Pressed(0xA2) ? 2 : 0) |
                       (Native.Pressed(0xA0) ? 4 : 0) | activeButton;
            if (mask == 0 && !held && !TriggerBinding.IsMouse(configured)) return 0;
            if (Native.Pressed(1) || Native.Pressed(2) || Native.Pressed(27) ||
                Native.Pressed(0x5B) || Native.Pressed(0x5C) || Native.Pressed(0xA1) ||
                Native.Pressed(0xA3) || Native.Pressed(0xA5) ||
                (activeButton != 8 && Native.Pressed(4)) || (activeButton != 16 && Native.Pressed(5)) ||
                (activeButton != 32 && Native.Pressed(6))) mask |= 64;
            return mask;
        }

        // Reserve only the selected, unmodified button in eligible applications.
        // Keep its release paired with its press even if another input cancels.
        private IntPtr ButtonEvent(int code, IntPtr msg, IntPtr data)
        {
            int message = msg.ToInt32();
            if (code >= 0 && message != 0x200) {
                int button = TriggerBinding.MouseMask(message, Marshal.ReadInt32(data, 8));
                bool down = message == 0x207 || message == 0x20B;
                if (Diagnosing) {
                    if (button != 0 && button == TriggerBinding.Mask(configured)) {
                        probeMouse = down ? button : 0;
                        timer.Dispatcher.BeginInvoke(new Action(() => { if (Diagnosing) ObserveProbe(); }));
                    } else if (probeWatch.IsRunning) interrupted = true;
                    return CallNextHookEx(IntPtr.Zero, code, msg, data);
                }
                if (button != 0 && button == capturedButton) {
                    if (!down) {
                        capturedButton = 0;
                        timer.Dispatcher.BeginInvoke(new Action(() => Tick(null, EventArgs.Empty)));
                    }
                    return new IntPtr(1);
                }
                if (down && button == TriggerBinding.Mask(settings.trigger) && !held &&
                    PressedMask() == 0 && !blocked() && !settings.paused && !sleeping && !sessionLocked) {
                    buttonWindow = Native.GetForegroundWindow();
                    if (buttonWindow != IntPtr.Zero && (settings.rules.Count == 0 ||
                        settings.Resolve(Native.ExecutableFor(buttonWindow)) != null)) {
                        gate.Reset(false);
                        capturedButton = button;
                        timer.Dispatcher.BeginInvoke(new Action(() => Tick(null, EventArgs.Empty)));
                        return new IntPtr(1);
                    }
                }
                if (capturedButton != 0 || held) interrupted = true;
            }
            return CallNextHookEx(IntPtr.Zero, code, msg, data);
        }

        private void SessionChanged(object sender, SessionSwitchEventArgs e)
        {
            if (e.Reason != SessionSwitchReason.SessionLock && e.Reason != SessionSwitchReason.SessionUnlock) return;
            timer.Dispatcher.BeginInvoke(new Action(() => {
                sessionLocked = e.Reason == SessionSwitchReason.SessionLock;
                Refresh();
            }));
        }

        private void PowerChanged(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.StatusChange) return;
            timer.Dispatcher.BeginInvoke(new Action(() => {
                sleeping = e.Mode == PowerModes.Suspend;
                Refresh();
            }));
        }

        public void Refresh()
        {
            if (disposed) return;
            int ms = PollInterval();
            if (ms == 0 || configured != settings.trigger) {
                FinishProbe("监听状态已改变，请重新试按。");
                configured = settings.trigger;
                ReleaseButton();
                timer.Stop();
                ReleaseHooks();
                held = false; heldProfile = null;
                var active = overlay;
                overlay = null;
                active?.Complete(false);
                if (ms == 0) return;
            }
            if (!timer.IsEnabled) {
                // Resuming with the trigger down must not arm a new gesture mid-shortcut.
                gate.Reset(PressedMask() != 0);
                if (TriggerBinding.IsMouse(configured))
                    buttonHook = SetWindowsHookExW(14, buttonCallback, GetModuleHandle(null), 0);
            }
            SetInterval(ms);
            if (!timer.IsEnabled) timer.Start();
        }

        private int PollInterval() => polling.Interval(settings.paused || sessionLocked || sleeping,
            held, settings.quickFlick, settings.delay, unchecked((uint)Environment.TickCount));

        private void SetInterval(int ms)
        {
            var interval = TimeSpan.FromMilliseconds(ms);
            if (interval != timer.Interval) timer.Interval = interval;
        }

        private void BeginFlick()
        {
            origin = Forms.Cursor.Position;
            work = Forms.Screen.FromPoint(origin).WorkingArea;
            scale = Native.Scale(origin.X, origin.Y);
            clearance = Math.Min(Math.Min(origin.X - work.Left, work.Right - origin.X),
                                 Math.Min(origin.Y - work.Top, work.Bottom - origin.Y)) / scale;
            factor = WheelMotion.SpanFactor(heldProfile.actions.Any(a => a.kind == "group"));
        }

        private bool IsFlick(Point p) => fast && WheelMotion.Flick(watch.ElapsedMilliseconds,
            (p.X - origin.X) / scale, (p.Y - origin.Y) / scale, settings.size, factor, clearance, work.Contains(p));

        private void ReleaseFlick(Point p)
        {
            // No transient window, animation or hover sound when release beats the next draw.
            var aim = new Aim();
            aim.Track(heldProfile.actions, (p.X - origin.X) / (scale * settings.size),
                      (p.Y - origin.Y) / (scale * settings.size), double.MaxValue, false, watch.ElapsedMilliseconds, settings.size);
            var choice = aim.Selected(heldProfile.actions);
            audio.Play(choice == null ? SoundSlot.Cancel : SoundSlot.Confirm);
            if (choice != null) finished(choice, foreground);
        }

        private void Tick(object sender, EventArgs args)
        {
            if (disposed || !timer.IsEnabled) return;
            if (Diagnosing) { ObserveProbe(); return; }
            int trigger = settings.trigger;
            bool mouseMode = TriggerBinding.IsMouse(trigger);
            if (mouseMode && !held && capturedButton == 0) return;
            bool down = gate.Down(TriggerBinding.Mask(trigger), PressedMask(), held, out bool conflict);
            if (!held && !down) {
                if (!settings.quickFlick && settings.delay >= 200) SetInterval(PollInterval());
                return;
            }
            if (held && interrupted && down && overlay == null && keyHook == IntPtr.Zero && mouseHook == IntPtr.Zero) return;
            if (down && !held) {
                held = true;
                fast = settings.quickFlick;
                Refresh();
                foreground = Native.GetForegroundWindow();
                interrupted = settings.paused || blocked() || foreground == IntPtr.Zero ||
                    (mouseMode && foreground != buttonWindow);
                if (!interrupted) {
                    string path = settings.rules.Count == 0 ? null : Native.ExecutableFor(foreground);
                    heldProfile = settings.Resolve(path);
                    interrupted = heldProfile == null;
                }
                if (!interrupted) {
                    watch.Restart();
                    if (fast) BeginFlick();
                    IntPtr module = GetModuleHandle(null);
                    keyHook = SetWindowsHookExW(13, keyboard, module, 0);
                    if (!mouseMode) mouseHook = SetWindowsHookExW(14, mouse, module, 0);
                    if (keyHook == IntPtr.Zero || (mouseMode ? buttonHook : mouseHook) == IntPtr.Zero) interrupted = true;
                }
            }
            if (interrupted || settings.paused || blocked() || foreground != Native.GetForegroundWindow() || conflict)
                interrupted = true;

            if (interrupted || !down) {
                ReleaseHooks();
                var active = overlay;
                overlay = null;
                if (!down && !interrupted && active == null && fast) {
                    var p = Forms.Cursor.Position;
                    if (IsFlick(p)) ReleaseFlick(p);
                }
                if (!down) { held = false; heldProfile = null; Refresh(); }
                active?.Complete(!interrupted && !down);
                return;
            }
            if (overlay != null) { overlay.Track(); return; }
            bool flick = fast && IsFlick(Forms.Cursor.Position);
            if (!flick && watch.ElapsedMilliseconds < settings.delay) return;
            overlay = new Overlay(heldProfile.actions, settings, false, audio, item => {
                if (item != null) finished(item, foreground);
            }, flick ? (Point?)origin : null);
            overlay.Show();
        }

        private void ReleaseButton()
        {
            if (buttonHook != IntPtr.Zero) UnhookWindowsHookEx(buttonHook);
            buttonHook = IntPtr.Zero;
            capturedButton = 0;
        }

        private void ReleaseHooks()
        {
            if (keyHook != IntPtr.Zero) UnhookWindowsHookEx(keyHook);
            if (mouseHook != IntPtr.Zero) UnhookWindowsHookEx(mouseHook);
            mouseHook = keyHook = IntPtr.Zero;
        }
        public void Dispose()
        {
            disposed = true;
            SystemEvents.SessionSwitch -= SessionChanged;
            SystemEvents.PowerModeChanged -= PowerChanged;
            probeTimer.Stop(); probe = null;
            timer.Stop(); ReleaseHooks(); ReleaseButton(); overlay?.Complete(false); overlay = null;
        }
    }
}
