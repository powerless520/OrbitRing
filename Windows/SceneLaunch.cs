using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OrbitRing
{
    // Wait for a visible target before the next launch. Shell handoffs and background
    // applications may never create a detectable window, so every wait is bounded.
    internal static class SceneLaunch
    {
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

        internal static Task<bool> Open(Sector item, IntPtr original, string terminal, bool reuseApps,
            bool concurrent, CancellationToken token) => concurrent
                ? Task.Run(() => Native.Run(item, original, terminal, reuseApps, token, passive: true), token)
                : Native.Run(item, original, terminal, reuseApps, token);
    }
}
