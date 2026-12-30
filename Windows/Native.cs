using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Threading;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static partial class Native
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
        public static void PlaceOverlay(IntPtr hwnd, int x, int y, int size, int? height=null) =>
            SetWindowPos(hwnd, new IntPtr(-1), x, y, size, height ?? size, 0x10);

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
            return ExecutableForProcess(pid);
        }

        private static string ExecutableForProcess(uint pid)
        {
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


        internal static ProcessStartInfo ProjectEditor(string path, string project)
        {
            var argument = "\"" + project.TrimEnd('\\') + (project.EndsWith("\\") && project.Length == 3 ? "\\\\" : "") + "\"";
            return DesktopApp(path, argument);
        }

        internal static ProcessStartInfo DesktopApp(string path, string arguments = "")
        {
            var info = new ProcessStartInfo(path, arguments) { UseShellExecute = false };
            // Electron launchers sometimes run OrbitRing with their own Node mode still set.
            info.EnvironmentVariables.Remove("ELECTRON_RUN_AS_NODE");
            return info;
        }

        internal static async Task<bool> Run(Sector sector, IntPtr original, string terminalPath,
            bool reuse = true, CancellationToken token = default, bool passive = false)
        {
            token.ThrowIfCancellationRequested();
            string problem = sector.InvalidReason;
            if (problem != null) throw new InvalidOperationException(problem);
            string value = Expand(sector.target);
            var browser = sector.UsesBrowser && !string.IsNullOrEmpty(sector.browserID)
                ? Browser.Resolve(Browsers(), sector.browserID) : null;
            switch (sector.kind) {
                case "screenshot": case "captureClipboard":
                    new Snip(sector.kind == "captureClipboard").Show(); return true;
                case "folder":
                    return await OpenFolder(value, token, passive);
                case "terminal":
                    return await Launch(Terminal.StartInfo(sector.terminalOverride ?? terminalPath, value,
                        DesktopTools.Options.noFollow ? IntPtr.Zero : original), token, terminal: true, passive: passive);
                case "application":
                    if (!File.Exists(value)) throw new FileNotFoundException("找不到指定程序。");
                    return await Launch(DesktopApp(value), token, reuse: reuse, passive: passive);
                case "browser":
                    string app = browser?.Path ?? DefaultBrowser();
                    if (sector.browserMode == "tab" || sector.browserMode == "new") {
                        var existing = FindApplicationWindow(app);
                        if (existing != IntPtr.Zero) {
                            if (!await Focus(new FocusRequest(token), existing, token)) return false;
                            token.ThrowIfCancellationRequested();
                            DesktopTools.Send(existing, sector.browserMode == "tab" ? "^t" : "^n");
                            return true;
                        }
                    }
                    return await Launch(new ProcessStartInfo(app) { UseShellExecute = true }, token, reuse: true, passive: passive);
                case "website":
                    // Always deliver the URL, even if a browser window is already present.
                    if (browser == null) return await OpenShell(new Uri(value).AbsoluteUri, token, passive);
                    return await Launch(DesktopApp(browser.Path, Browser.WebArgument(value)), token, passive: passive);
                case "trash":
                    return await Launch(DesktopApp(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                        "explorer.exe"), "shell:RecycleBinFolder"), token);
                case "window": Arrange(original, sector.placement, sector.toggleZoom); return true;
                default: throw new InvalidOperationException("请先在编辑器中配置此动作。");
            }
        }

        internal static Task<bool> OpenShell(string value, CancellationToken token, bool passive = false)
        {
            string target = value;
            if (!Sector.ValidWeb(value) && string.Equals(Path.GetExtension(value), ".lnk", StringComparison.OrdinalIgnoreCase)) {
                try {
                    dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
                    target = shell.CreateShortcut(value).TargetPath;
                } catch (COMException) { }
            }
            if (Directory.Exists(target)) return OpenFolder(target, token, passive);
            string handler = Sector.ValidWeb(target) ? AssociatedExecutable(new Uri(target).Scheme, 0x1000)
                : LocalApp.Canonical(target) ?? (string.IsNullOrEmpty(Path.GetExtension(target)) ? null : AssociatedExecutable(Path.GetExtension(target), 0));
            return Launch(new ProcessStartInfo(value) { UseShellExecute = true }, token, handler: handler, passive: passive);
        }

        private static readonly Dictionary<IntPtr, Tuple<uint,Rectangle>> history = new Dictionary<IntPtr, Tuple<uint,Rectangle>>();
        private static readonly Dictionary<IntPtr,Rectangle> maximized = new Dictionary<IntPtr,Rectangle>();
        internal static bool CanRestore(IntPtr window)
        {
            return history.TryGetValue(window,out var record) && GetWindowThreadProcessId(window,out uint pid)!=0 &&
                pid==record.Item1 && maximized.TryGetValue(window,out var applied) &&
                GetWindowRect(window,out var rect) && applied==Rectangle.FromLTRB(rect.Left,rect.Top,rect.Right,rect.Bottom);
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct Placement
        {
            public int Length, Flags, Show;
            public Point Min, Max;
            public Rect Normal;
        }
        [DllImport("user32.dll")] private static extern bool GetWindowPlacement(IntPtr hwnd, ref Placement placement);

        internal static void PlaceGuide(IntPtr handle, IntPtr wheel, Rectangle frame) =>
            SetWindowPos(handle, wheel == IntPtr.Zero ? new IntPtr(-1) : wheel,
                frame.Left, frame.Top, frame.Width, frame.Height, 0x10);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hwnd, StringBuilder buffer, int length);

        internal static bool IsTopmost(IntPtr hwnd) => (GetWindowLong(hwnd, -20) & 0x8) != 0; // WS_EX_TOPMOST

        // The overlay, capture windows, search panel and owned dialogs share our PID.
        // Only the actual top-level editor may pass the local-process guard.
        internal static bool IsStudioWindow(IntPtr hwnd)
        {
            var app = System.Windows.Application.Current;
            if (hwnd == IntPtr.Zero || app == null || !app.Dispatcher.CheckAccess() ||
                !(app.MainWindow is Studio studio) || !studio.IsVisible || !studio.IsEnabled) return false;
            return new System.Windows.Interop.WindowInteropHelper(studio).Handle == hwnd;
        }

        private static uint CheckWindow(IntPtr hwnd)
        {
            var name = new StringBuilder(128);
            if (hwnd == IntPtr.Zero || hwnd != GetForegroundWindow() || hwnd == GetShellWindow() ||
                IsIconic(hwnd) || !IsWindowVisible(hwnd) || GetWindowThreadProcessId(hwnd, out var pid) == 0 ||
                (pid == Process.GetCurrentProcess().Id && !IsStudioWindow(hwnd)) ||
                GetClassName(hwnd, name, name.Capacity) == 0 ||
                name.ToString() is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd")
                throw new InvalidOperationException("请先选中要整理的窗口，再唤出轮盘。");
            return pid;
        }

        // Window state changes never restore a zoomed window or overwrite its layout history.
        private static void ChangeWindowState(IntPtr hwnd, string op)
        {
            CheckWindow(hwnd);
            if (op == "minimize") {
                const int SW_MINIMIZE = 6;
                if (hwnd != GetForegroundWindow() || !ShowWindowAsync(hwnd, SW_MINIMIZE))
                    throw new InvalidOperationException("无法最小化该窗口，或焦点已切换。");
                return;
            }
            bool pinned = IsTopmost(hwnd);
            var order = new IntPtr(pinned ? -2 : -1); // HWND_NOTOPMOST / HWND_TOPMOST
            const uint preserveFrameAndFocus = 0x1 | 0x2 | 0x10 | 0x200; // NOSIZE, NOMOVE, NOACTIVATE, NOOWNERZORDER
            if (hwnd != GetForegroundWindow() || !SetWindowPos(hwnd, order, 0, 0, 0, 0, preserveFrameAndFocus) ||
                IsTopmost(hwnd) == pinned)
                throw new InvalidOperationException("该窗口不支持更改置顶状态，或焦点已切换。");
        }

        // Preview must never restore a maximized window just to measure it.
        private static Rectangle WindowTarget(IntPtr hwnd, ref string op, bool toggle, Point? demo,
                                             out Rectangle before, out uint pid)
        {
            pid = 0;
            Rectangle? previous = null;
            var screen = demo.HasValue ? Forms.Screen.FromPoint(demo.Value) : Forms.Screen.FromHandle(hwnd);
            var area = screen.WorkingArea;
            if (demo.HasValue) {
                before = Rectangle.Inflate(area, -(int)(area.Width * .2), -(int)(area.Height * .18));
                var saved = before;
                saved.Offset(-(int)(area.Width * .11), (int)(area.Height * .09));
                previous = saved;
            } else {
                pid = CheckWindow(hwnd);
                if (!GetWindowRect(hwnd, out var rect))
                    throw new InvalidOperationException("请先选中要整理的窗口，再唤出轮盘。");
                if (history.TryGetValue(hwnd, out var record) && record.Item1 == pid) previous = record.Item2;
                if (toggle && op == "maximize" && CanRestore(hwnd)) op = "restore";
                if (IsZoomed(hwnd)) {
                    var info = new Placement { Length = Marshal.SizeOf<Placement>() };
                    if (GetWindowPlacement(hwnd, ref info)) {
                        rect = info.Normal;
                        // Normal placement uses workspace coordinates except for tool windows.
                        if ((GetWindowLong(hwnd, -20) & 0x80) == 0) {
                            int dx = area.Left - screen.Bounds.Left, dy = area.Top - screen.Bounds.Top;
                            rect.Left += dx; rect.Right += dx; rect.Top += dy; rect.Bottom += dy;
                        }
                    }
                }
                before = Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
            }
            var displays = Forms.Screen.AllScreens.OrderBy(d => d.Bounds.Left).ThenBy(d => d.Bounds.Top).ToList();
            int source = displays.FindIndex(d => d.DeviceName == screen.DeviceName);
            if (source < 0) throw new InvalidOperationException("显示器已更改，请重新划选。");
            var target = WindowLayout.Destination(op, before, previous, displays.Select(d => d.WorkingArea).ToArray(), source);
            if (demo.HasValue || op == "restore" || !IsStudioWindow(hwnd)) return target;
            var destination = Forms.Screen.FromRectangle(target);
            var work = destination.WorkingArea;
            return WindowLayout.FitStudioTarget(target, work, Scale(work.Left, work.Top));
        }

        internal static Rectangle PreviewTarget(IntPtr hwnd, ref string op, bool toggle, Point? demo) =>
            WindowTarget(hwnd, ref op, toggle, demo, out _, out _);

        private static void Arrange(IntPtr hwnd, string op, bool toggle)
        {
            if (op == "minimize" || op == "toggleTopmost") {
                ChangeWindowState(hwnd, op);
                return;
            }
            var target = WindowTarget(hwnd, ref op, toggle, null, out var before, out var pid);
            if (hwnd != GetForegroundWindow()) throw new InvalidOperationException("窗口已切换，已取消此次操作。");
            if (IsZoomed(hwnd)) ShowWindow(hwnd, 9);
            if (hwnd != GetForegroundWindow() || !SetWindowPos(hwnd, IntPtr.Zero, target.Left, target.Top,
                                                               target.Width, target.Height, 0x14))
                throw new InvalidOperationException("该窗口不支持调整，或焦点已切换。");
            if (op=="maximize" && GetWindowRect(hwnd,out var after))
                maximized[hwnd]=Rectangle.FromLTRB(after.Left,after.Top,after.Right,after.Bottom);
            else maximized.Remove(hwnd);
            if (op == "restore") history.Remove(hwnd);
            else if (!history.TryGetValue(hwnd, out var saved) || saved.Item1 != pid) {
                if (history.Count >= 32) {
                    var oldest=history.Keys.First(); history.Remove(oldest); maximized.Remove(oldest);
                }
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
        private Task<string> selectionRead;
        private long selectionStarted;
        private int gesture;

        // Resolve accessibility only after a real hold or flick. Ordinary modifier shortcuts never read text.
        private Task<string> BeginSelection()
        {
            if (heldProject != null || !settings.tools.textSelection) return null;
            if (selectionRead == null) {
                selectionStarted = watch.ElapsedMilliseconds;
                selectionRead = Native.ReadSelection(foreground) ?? Task.FromResult<string>(null);
            }
            return selectionRead;
        }
        private const int SelectionBudget = 200;
        private string SelectedText => settings.tools.textSelection && selectionRead?.Status == TaskStatus.RanToCompletion
            ? selectionRead.Result : null;

        private static void OpenText(string source, Sector item, IntPtr original)
        {
            if (!item.target.StartsWith("text:") || !int.TryParse(item.target.Substring(5), out int index) ||
                index < 0 || index >= TextOperations.Titles.Length) return;
            Dispatcher.CurrentDispatcher.BeginInvoke(new Action(() => {
                if (Native.GetForegroundWindow() == original && DesktopTools.Options.textSelection)
                    DesktopTools.Guard(() => DesktopTools.TextPanel(source, (TextOperation)index));
            }));
        }
        internal ProjectWheelSelection Projects;
        internal Action<ProjectWheelSelection.Press, Sector, IntPtr> ProjectFinished;
        private ProjectWheelSelection.Press heldProject;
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
        private int probeDelay;
        private IntPtr probeWindow;
        private readonly Stopwatch probeWatch = new Stopwatch();
        private string probeProblem;
        internal bool Diagnosing => probe != null;
        // A mouse listener can be armed with no running timer. The configured
        // trigger belongs to the listener until it is suspended or replaced.
        private bool Suspended => settings.paused || sessionLocked || sleeping;
        private bool Listening => !disposed && !Suspended && configured >= 0;
        internal string ListenerStatus => !Listening ? "已暂停" :
            TriggerBinding.IsMouse(configured) && buttonHook == IntPtr.Zero ? "鼠标监听未连接" : "正在监听";

        internal void RecheckListener()
        {
            if (!Listening || Diagnosing) return;
            if (TriggerBinding.IsMouse(configured) && buttonHook == IntPtr.Zero)
                buttonHook = SetWindowsHookExW(14, buttonCallback, GetModuleHandle(null), 0);
        }

        internal void Diagnose(Action<string> result)
        {
            if (Diagnosing) { FinishProbe("已取消试按。"); return; }
            if (!Listening) { result("监听已暂停，请先恢复监听。"); return; }
            if (held || capturedButton != 0 || blocked()) { result("请先松开触发键并结束当前操作。"); return; }
            RecheckListener();
            if (TriggerBinding.IsMouse(configured) && buttonHook == IntPtr.Zero) {
                result("未能连接鼠标监听，请重新启用监听。"); return;
            }
            gesture++; // Ignore results still pending from a previous quick flick.
            probe = result;
            probeDelay = settings.delay;
            probeWatch.Reset();
            probeWindow = IntPtr.Zero;
            probeMouse = 0;
            probeProblem = null;
            interrupted = false;
            gate.Reset(PressedMask() != 0);
            UpdatePolling();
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
            UpdatePolling();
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
                if (keyHook == IntPtr.Zero) probeProblem ??= "键盘监听未连接，请重新启用监听。";
                if (!TriggerBinding.IsMouse(configured) && mouseHook == IntPtr.Zero)
                    probeProblem ??= "鼠标监听未连接，请重新启用监听。";
            }
            if (Native.GetForegroundWindow() != probeWindow) probeProblem ??= "试按期间前台窗口发生变化。";
            if (interrupted || (mask & ~wanted) != 0) probeProblem ??= "其他按键或鼠标操作打断了长按。";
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

        internal Action SessionActivityChanged;
        private void RefreshSession()
        {
            if (disposed || !DesktopTools.UpdateSession(sessionLocked, sleeping)) return;
            Refresh();
            SessionActivityChanged?.Invoke();
        }

        private void SessionChanged(object sender, SessionSwitchEventArgs e)
        {
            if (e.Reason != SessionSwitchReason.SessionLock && e.Reason != SessionSwitchReason.SessionUnlock) return;
            timer.Dispatcher.BeginInvoke(new Action(() => {
                sessionLocked = e.Reason == SessionSwitchReason.SessionLock;
                RefreshSession();
            }));
        }

        private void PowerChanged(object sender, PowerModeChangedEventArgs e)
        {
            if (e.Mode == PowerModes.StatusChange) return;
            timer.Dispatcher.BeginInvoke(new Action(() => {
                sleeping = e.Mode == PowerModes.Suspend;
                RefreshSession();
            }));
        }

        public void Refresh()
        {
            if (disposed) return;
            int target = Suspended ? -1 : settings.trigger;
            if (configured != target) {
                configured = -1;
                timer.Stop();
                DesktopTools.CancelDrag();
                FinishProbe("监听状态已改变，请重新试按。");
                ReleaseButton();
                ReleaseHooks();
                gesture++;
                held = false; heldProfile = null; heldProject = null; selectionRead = null;
                var active = overlay;
                overlay = null;
                active?.Complete(false);
                configured = target;
                if (Listening) {
                    // Resuming with the trigger down must not arm a new gesture mid-shortcut.
                    gate.Reset(PressedMask() != 0);
                    if (TriggerBinding.IsMouse(configured))
                        buttonHook = SetWindowsHookExW(14, buttonCallback, GetModuleHandle(null), 0);
                }
            }
            if (Diagnosing && probeDelay != settings.delay) FinishProbe("长按时间已改变，请重新试按。");
            UpdatePolling();
        }

        private void UpdatePolling()
        {
            Schedule(timer, polling.Interval(!Listening, held, settings.quickFlick, settings.delay,
                unchecked((uint)Environment.TickCount), Diagnosing, configured, settings.tools.drag));
        }

        internal static void Schedule(DispatcherTimer timer, int ms)
        {
            if (ms == 0) { timer.Stop(); return; }
            var interval = TimeSpan.FromMilliseconds(ms);
            if (interval != timer.Interval) timer.Interval = interval;
            if (!timer.IsEnabled) timer.Start();
        }

        private void BeginFlick()
        {
            origin = Forms.Cursor.Position;
            work = Forms.Screen.FromPoint(origin).WorkingArea;
            scale = Native.Scale(origin.X, origin.Y);
            clearance = Math.Min(Math.Min(origin.X - work.Left, work.Right - origin.X),
                                 Math.Min(origin.Y - work.Top, work.Bottom - origin.Y)) / scale;
            factor = WheelMotion.SpanFactor(heldProject == null && heldProfile.actions.Any(a => a.kind == "group" || WheelMenus.BuiltIn(a,settings.tools)));
        }

        private bool IsFlick(Point p) => fast && WheelMotion.Flick(watch.ElapsedMilliseconds,
            (p.X - origin.X) / scale, (p.Y - origin.Y) / scale, settings.size, factor, clearance, work.Contains(p));

        internal readonly GestureTiming Timing = new GestureTiming();
        private Stopwatch releaseTime;

        private async void ReleaseFlick(Point p)
        {
            if (Timing.Enabled) Timing.Add(0, watch.Elapsed.TotalMilliseconds);
            // No transient window, animation or hover sound when release beats the next draw.
            var aim = new Aim();
            var profile = heldProfile;
            var project = heldProject;
            var read = BeginSelection();
            if (read != null && !read.IsCompleted) {
                int current = gesture;
                await Task.WhenAny(read, Task.Delay(SelectionBudget));
                if (current != gesture || !Listening || blocked() || !settings.tools.textSelection ||
                    Native.GetForegroundWindow() != foreground) return;
            }
            var text = read?.Status == TaskStatus.RanToCompletion ? read.Result : null;
            var presented = text != null ? DesktopTools.TextWheel() : project?.Profile.actions ?? WheelMenus.Present(profile.actions, settings.tools, Forms.Screen.AllScreens.Length > 1);
            aim.Track(presented, (p.X - origin.X) / (scale * settings.size),
                      (p.Y - origin.Y) / (scale * settings.size), double.MaxValue, false, watch.ElapsedMilliseconds, settings.size);
            var choice = aim.Selected(presented);
            if (choice == null && aim.Index < 0) choice = presented[Aim.Direction(p.X-origin.X,p.Y-origin.Y,presented.Count)].Primary;
            if (settings.boundaryDegrees > 0 && GesturePractice.Blocks(settings.boundaryDegrees,
                GesturePractice.Margin(p.X - origin.X, p.Y - origin.Y, presented.Count))) choice = null;
            audio.Play(choice == null ? SoundSlot.Cancel : SoundSlot.Confirm);
            if (choice == null) return;
            if (releaseTime != null) Timing.Add(2, releaseTime.Elapsed.TotalMilliseconds);
            if (text != null) OpenText(text, choice, foreground);
            else if (project != null) ProjectFinished(project, choice, foreground);
            else finished(choice, foreground);
        }

        private void Tick(object sender, EventArgs args)
        {
            if (!Listening) return;
            if (Diagnosing) { ObserveProbe(); return; }
            if (settings.tools.drag && DesktopTools.DragTick(settings, held || blocked())) {
                gate.Reset(true); // Do not start a new hold when the mouse is released before Alt.
                return;
            }
            int trigger = settings.trigger;
            bool mouseMode = TriggerBinding.IsMouse(trigger);
            if (mouseMode && !held && capturedButton == 0) return;
            bool down = gate.Down(TriggerBinding.Mask(trigger), PressedMask(), held, out bool conflict);
            if (!held && !down) {
                if (!settings.quickFlick && settings.delay >= 200) UpdatePolling();
                return;
            }
            if (held && interrupted && down && overlay == null && keyHook == IntPtr.Zero && mouseHook == IntPtr.Zero) return;
            if (down && !held) {
                held = true; gesture++;
                fast = settings.quickFlick;
                Refresh();
                foreground = Native.GetForegroundWindow();
                interrupted = settings.paused || blocked() || foreground == IntPtr.Zero ||
                    (mouseMode && foreground != buttonWindow);
                if (!interrupted) {
                    string path = settings.rules.Count == 0 ? null : Native.ExecutableFor(foreground);
                    heldProject = Projects?.Arm(settings, path);
                    heldProfile = heldProject?.Profile ?? settings.Resolve(path);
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
                releaseTime = Timing.Enabled && !interrupted ? Stopwatch.StartNew() : null;
                ReleaseHooks();
                var active = overlay;
                overlay = null;
                if (!down && !interrupted && active == null && fast) {
                    var p = Forms.Cursor.Position;
                    if (IsFlick(p)) ReleaseFlick(p);
                }
                if (!down) { held = false; heldProfile = null; heldProject = null; selectionRead = null; Refresh(); }
                active?.Complete(!interrupted && !down);
                return;
            }
            if (overlay != null) { overlay.Track(); return; }
            bool flick = fast && IsFlick(Forms.Cursor.Position);
            if (!flick && watch.ElapsedMilliseconds < settings.delay) return;
            var read = BeginSelection();
            if (read != null && !read.IsCompleted && watch.ElapsedMilliseconds - selectionStarted < SelectionBudget) return;
            var project = heldProject;
            if (project != null && !project.Project.Current(settings)) {
                interrupted = true;
                DesktopTools.Notify("工作区已更改，请在托盘重新选择项目。");
                return;
            }
            var front = foreground;
            var renderTime = Timing.Enabled ? Stopwatch.StartNew() : null;
            if (renderTime != null) Timing.Add(0, watch.Elapsed.TotalMilliseconds);
            var text = SelectedText;
            selectionRead = null;
            overlay = new Overlay(text != null ? DesktopTools.TextWheel() : heldProfile.actions, settings, false, audio, item => {
                if (item == null) return;
                if (releaseTime != null) Timing.Add(2, releaseTime.Elapsed.TotalMilliseconds);
                if (text != null) OpenText(text, item, front);
                else if (project != null) ProjectFinished(project, item, front);
                else finished(item, front);
            }, flick ? (Point?)origin : null, front, text != null ? "划词工具" : project?.Project.Name);
            if (renderTime != null) overlay.ContentRendered += (senderWindow, argsWindow) => {
                if (ReferenceEquals(senderWindow, overlay) && renderTime.IsRunning) {
                    renderTime.Stop();
                    Timing.Add(1, renderTime.Elapsed.TotalMilliseconds);
                }
            };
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
            disposed = true; selectionRead = null;
            SystemEvents.SessionSwitch -= SessionChanged;
            SystemEvents.PowerModeChanged -= PowerChanged;
            probeTimer.Stop(); probe = null;
            timer.Stop(); ReleaseHooks(); ReleaseButton(); overlay?.Complete(false); overlay = null;
        }
    }
}
