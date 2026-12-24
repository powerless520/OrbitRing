using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OrbitRing
{
    // Wait for a visible target before the next launch. Shell handoffs and background
    // applications may never create a detectable window, so every wait is bounded.
    internal static class SceneLaunch
    {
        private const int WindowTimeout = 2500;
        internal const string MissingDirectory = "无法访问该目录。请更换目录，或恢复原目录。";

        internal static string CheckDestination(PluginOperation step, string terminal)
        {
            switch (step.Kind) {
                case "folder":
                case "terminal":
                    string directory = Native.Expand(step.Target);
                    if (!Directory.Exists(directory)) return MissingDirectory;
                    if (step.Kind == "terminal") {
                        try { Terminal.StartInfo(terminal, directory, IntPtr.Zero); }
                        catch (FileNotFoundException e) { return e.Message; }
                        catch (DirectoryNotFoundException) { return MissingDirectory; }
                    }
                    break;
                case "browser":
                    if (!File.Exists(Native.SystemBrowser())) return "请在 Windows 设置中选择默认浏览器。";
                    break;
            }
            return null;
        }

        internal static async Task<bool> Open(Sector item, IntPtr original, string terminal, bool reuseApps,
            CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            if (item.kind == "application") {
                if (reuseApps) {
                    var window = Native.FindApplicationWindow(item.target);
                    if (window != IntPtr.Zero) {
                        // Don't let a late focus fallback disturb the next step.
                        using (var focus = CancellationTokenSource.CreateLinkedTokenSource(token)) {
                            try {
                                Native.ActivateWindow(window, item.target, focus.Token);
                                var clock = Stopwatch.StartNew();
                                while (Native.GetForegroundWindow() != window && clock.ElapsedMilliseconds < 600)
                                    await Task.Delay(40, token);
                                return Native.GetForegroundWindow() == window;
                            } finally { focus.Cancel(); }
                        }
                    }
                }

                using (var process = Process.Start(new ProcessStartInfo(item.target) { UseShellExecute = false })) {
                    if (process == null) return false;
                    var clock = Stopwatch.StartNew();
                    while (clock.ElapsedMilliseconds < WindowTimeout) {
                        await Task.Delay(50, token);
                        process.Refresh();
                        if (process.HasExited) {
                            if (process.ExitCode != 0) throw new InvalidOperationException("应用启动后异常退出。");
                            return false;
                        }
                        if (process.MainWindowHandle != IntPtr.Zero) return true;
                    }
                    return false;
                }
            }

            Native.Run(item, original, terminal);
            if (item.kind != "folder") return true;
            return await WaitForFolder(Native.Expand(item.target), token);
        }

        // Explorer's active-tab COM query needs an STA. Keep slow shell providers off the UI thread.
        private static async Task<bool> WaitForFolder(string path, CancellationToken token)
        {
            var observed = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var elapsed = Stopwatch.StartNew();
            var thread = new Thread(() => {
                try {
                    while (!token.IsCancellationRequested && elapsed.ElapsedMilliseconds < WindowTimeout) {
                        var foreground = Native.GetForegroundWindow();
                        var current = ExplorerFolder.Current(foreground, includeDesktop: false);
                        if (string.Equals(path, current, StringComparison.OrdinalIgnoreCase)) {
                            observed.TrySetResult(true);
                            return;
                        }
                        Thread.Sleep(100);
                    }
                } catch (Exception e) when (e is InvalidOperationException || e is UnauthorizedAccessException ||
                    e is System.Runtime.InteropServices.ExternalException || e is System.IO.IOException ||
                    e is ArgumentException) { /* The shell view disappeared or became inaccessible. */ }
                finally { observed.TrySetResult(false); }
            }) { IsBackground = true };
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            var finished = await Task.WhenAny(observed.Task, Task.Delay(WindowTimeout, token));
            token.ThrowIfCancellationRequested();
            return finished == observed.Task && await observed.Task;
        }
    }
}
