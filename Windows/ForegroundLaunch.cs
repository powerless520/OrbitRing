using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;

namespace OrbitRing
{
    internal static partial class Native
    {
        private static int launchNumber;
        private const int LaunchTimeout = 3500;

        // Keep the latest launch in charge, including when a workflow moves to its next step.
        private sealed class FocusRequest
        {
            private readonly int number;
            internal readonly bool Passive;
            private readonly IntPtr origin = GetForegroundWindow();
            private readonly CancellationToken token;
            internal readonly Stopwatch Clock = Stopwatch.StartNew();
            internal FocusRequest(CancellationToken token, bool passive = false)
            {
                this.token = token;
                Passive = passive;
                if (!passive) number = Interlocked.Increment(ref launchNumber);
            }
            internal bool Current => !token.IsCancellationRequested && (Passive || number == Volatile.Read(ref launchNumber)) &&
                Clock.ElapsedMilliseconds < LaunchTimeout;
            internal bool MayFocus(IntPtr target)
            {
                var foreground = GetForegroundWindow();
                // Mouse motion after a gesture is normal. Stop on an actual focus change.
                return Current && (foreground == origin || foreground == target || foreground == IntPtr.Zero) &&
                    !Pressed(1) && !Pressed(2) && !Pressed(27);
            }
        }

        private static bool VisibleApp(IntPtr window)
        {
            const uint GW_OWNER = 4;
            const int WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, DWMWA_CLOAKED = 14;
            return window != IntPtr.Zero && IsWindowVisible(window) && GetWindow(window, GW_OWNER) == IntPtr.Zero &&
                (GetWindowLong(window, -20) & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) == 0 &&
                (DwmGetWindowAttribute(window, DWMWA_CLOAKED, out int cloaked, sizeof(int)) != 0 || cloaked == 0);
        }

        private static HashSet<IntPtr> WindowSnapshot()
        {
            var handles = new HashSet<IntPtr>();
            EnumWindows((window, _) => { if (IsWindowVisible(window)) handles.Add(window); return true; }, IntPtr.Zero);
            return handles;
        }

        internal static IntPtr FindApplicationWindow(string path) => FindTarget(path, 0, null, null);

        // Match the launched PID first. Single-instance apps and terminal launchers may
        // delegate to another process, so also look for newly visible matching windows.
        private static IntPtr FindTarget(string path, int pid, HashSet<IntPtr> before, Func<string, bool> host)
        {
            var candidates = new HashSet<uint>();
            if (!string.IsNullOrEmpty(path)) {
                foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(path)))
                    using (p) candidates.Add((uint)p.Id);
            }
            IntPtr best = IntPtr.Zero;
            int score = 0;
            EnumWindows((window, _) => {
                if (GetWindowThreadProcessId(window, out uint owner) == 0) return true;
                bool fresh = before != null && !before.Contains(window);
                bool possibleHost = host != null && (fresh || window == GetForegroundWindow());
                if (owner != pid && !candidates.Contains(owner) && !possibleHost) return true;
                if (!VisibleApp(window)) return true;
                var exe = ExecutableFor(window);
                if (exe == null) return true;
                bool exact = LocalApp.Comparer.Equals(exe, path);
                if (owner != pid && !exact && !(possibleHost && host(exe))) return true;
                int rank = (owner == pid ? 8 : fresh ? 4 : 0) + (IsIconic(window) ? 1 : 2);
                if (rank > score) { score = rank; best = window; }
                return rank < 10;
            }, IntPtr.Zero);
            return best;
        }

        internal static Task<bool> FocusPanel(IntPtr window) =>
            Focus(new FocusRequest(CancellationToken.None), window, CancellationToken.None);

        private static async Task<bool> Focus(FocusRequest request, IntPtr target, CancellationToken token)
        {
            if (target == IntPtr.Zero || GetWindowThreadProcessId(target, out uint pid) == 0) return false;
            // Concurrent launches confirm window availability without competing for foreground.
            if (request.Passive) {
                if (!request.Current) return false;
                if (IsIconic(target)) ShowWindowAsync(target, 4); // SW_SHOWNOACTIVATE
                return true;
            }
            bool SameWindow() => GetWindowThreadProcessId(target, out uint owner) != 0 && owner == pid;
            bool Active() => GetForegroundWindow() == target && !IsIconic(target) && SameWindow();
            if (Active()) return true;
            if (!request.MayFocus(target)) return false;
            if (IsIconic(target)) ShowWindowAsync(target, 9); // SW_RESTORE
            var start = request.Clock.ElapsedMilliseconds;
            Task fallback = null;
            for (int attempt = 0; request.Current && request.Clock.ElapsedMilliseconds - start < 950; attempt++) {
                token.ThrowIfCancellationRequested();
                if (Active()) return true;
                if (!request.MayFocus(target) || !SameWindow()) return false;
                if (attempt == 0 || attempt == 3 || attempt == 8) {
                    SetForegroundWindow(target);
                    if (Active()) return true;
                }
                if (attempt == 1 && !IsIconic(target)) {
                    // HWND_TOP changes normal Z order without making an app always-on-top.
                    SetWindowPos(target, IntPtr.Zero, 0, 0, 0, 0, 0x4000 | 0x0001 | 0x0002);
                }
                if (attempt >= 2 && fallback == null) {
                    // A passive wheel is not the foreground owner. UI Automation can request
                    // focus on the exact window. Never block the desktop dispatcher on a provider.
                    fallback = Task.Run(() => {
                        try {
                            var element = AutomationElement.FromHandle(target);
                            if (element != null && request.Clock.ElapsedMilliseconds - start < 900 &&
                                !Active() && SameWindow() && request.MayFocus(target)) element.SetFocus();
                        } catch (ElementNotAvailableException) { }
                          catch (InvalidOperationException) { }
                          catch (COMException) { }
                          catch (ArgumentException) { }
                    });
                }
                await Task.Delay(50, token);
            }
            token.ThrowIfCancellationRequested();
            return Active();
        }

        private static Func<string, bool> TerminalHost(string path)
        {
            string name = Path.GetFileName(path).ToLowerInvariant();
            if (name == "git-bash.exe") {
                string mintty = Path.Combine(Path.GetDirectoryName(path), @"usr\bin\mintty.exe");
                return exe => LocalApp.Comparer.Equals(exe, mintty);
            }
            if (name == "wt.exe" || name == "cmd.exe" || name == "powershell.exe" || name == "pwsh.exe")
                return exe => LocalApp.Comparer.Equals(Path.GetFileName(exe), "WindowsTerminal.exe") ||
                              LocalApp.Comparer.Equals(exe, Path.Combine(Environment.SystemDirectory, "conhost.exe"));
            return null;
        }

        private static async Task<bool> WaitForTarget(FocusRequest request, Process process, string path,
            HashSet<IntPtr> before, bool terminal, CancellationToken token)
        {
            var host = terminal ? TerminalHost(path) : null;
            int pid = process?.Id ?? 0;
            while (request.Current) {
                await Task.Delay(65, token);
                var window = await Task.Run(() => FindTarget(path, pid, before, host), token);
                if (window != IntPtr.Zero && (!before.Contains(window) ||
                    (host == null && request.Clock.ElapsedMilliseconds >= 350) || window == GetForegroundWindow()))
                    return await Focus(request, window, token);
                if (process != null && process.HasExited && process.ExitCode != 0)
                    throw new InvalidOperationException("应用启动后异常退出。");
            }
            token.ThrowIfCancellationRequested();
            return false;
        }

        internal static async Task<bool> Launch(ProcessStartInfo info, CancellationToken token, bool terminal = false,
            bool reuse = false, string handler = null, bool passive = false)
        {
            token.ThrowIfCancellationRequested();
            var request = new FocusRequest(token, passive);
            string path = handler ?? LocalApp.Canonical(info.FileName);
            if (reuse && path != null) {
                var existing = FindApplicationWindow(path);
                if (existing != IntPtr.Zero) return await Focus(request, existing, token);
            }
            var before = WindowSnapshot();
            token.ThrowIfCancellationRequested();
            using (var process = Process.Start(info)) {
                if (path == null && process == null) return false;
                return await WaitForTarget(request, process, path, before, terminal, token);
            }
        }

        internal static async Task<Process> LaunchForPrefill(string path, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            var request = new FocusRequest(token);
            var process = Process.Start(DesktopApp(path));
            try {
                while (process != null && !process.HasExited && request.Current) {
                    process.Refresh();
                    if (process.MainWindowHandle != IntPtr.Zero) {
                        await Focus(request, process.MainWindowHandle, token);
                        break;
                    }
                    await Task.Delay(60, token);
                }
                return process;
            } catch { process?.Dispose(); throw; }
        }

        internal static async Task<bool> OpenFolder(string path, CancellationToken token, bool passive = false)
        {
            token.ThrowIfCancellationRequested();
            if (!Directory.Exists(path)) throw new DirectoryNotFoundException("文件夹不存在。");
            var request = new FocusRequest(token, passive);
            // Query Explorer views on a separate STA; only an active tab with the requested
            // folder can be reused. Never raise a random Explorer window.
            var ready = new TaskCompletionSource<IntPtr>(TaskCreationOptions.RunContinuationsAsynchronously);
            var thread = new Thread(() => {
                try {
                    bool sent = false;
                    while (request.Current) {
                        var window = ExplorerFolder.Find(path);
                        if (window != IntPtr.Zero) { ready.TrySetResult(window); return; }
                        if (!sent && request.Current) {
                            Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
                            sent = true;
                        }
                        Thread.Sleep(90);
                    }
                    ready.TrySetResult(IntPtr.Zero);
                } catch (Exception e) { ready.TrySetException(e); }
            }) { IsBackground = true };
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            var completed = await Task.WhenAny(ready.Task, Task.Delay(LaunchTimeout, token));
            token.ThrowIfCancellationRequested();
            return completed == ready.Task && await Focus(request, await ready.Task, token);
        }
    }
}
