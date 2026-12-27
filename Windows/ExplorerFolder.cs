using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
using Microsoft.CSharp.RuntimeBinder;

namespace OrbitRing
{
    internal static class ExplorerFolder
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr window, StringBuilder name, int length);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);

        // Windows 11 exposes several shell views with the same top-level HWND.
        // IShellBrowser inherits IOleWindow; only its first method is needed.
        [ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IServiceProvider
        {
            [PreserveSig] int QueryService(ref Guid service, ref Guid iid, out IShellBrowser browser);
        }

        [ComImport, Guid("000214E2-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IShellBrowser
        {
            [PreserveSig] int GetWindow(out IntPtr window);
        }

        private static bool MatchesTab(object view, IntPtr tab)
        {
            if (tab == IntPtr.Zero) return true; // Explorer without tabs
            var service = new Guid("4C96BE40-915C-11CF-99D3-00AA004AE837"); // SID_STopLevelBrowser
            var iid = typeof(IShellBrowser).GUID;
            return view is IServiceProvider provider &&
                   provider.QueryService(ref service, ref iid, out var browser) == 0 &&
                   browser.GetWindow(out var handle) == 0 && handle == tab;
        }

        public static string Current(IntPtr original, bool includeDesktop = true) => Read(original,includeDesktop,null);
        internal static IntPtr Find(string directory)
        {
            string target = Path.GetFullPath(directory).TrimEnd('\\');
            try {
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application", true));
                foreach (dynamic view in shell.Windows()) {
                    try {
                        if (view == null) continue;
                        var hwnd = new IntPtr((int)view.HWND);
                        var tab = FindWindowEx(hwnd, IntPtr.Zero, "ShellTabWindowClass", null);
                        if (!MatchesTab((object)view, tab)) continue;
                        dynamic folder = view.Document.Folder.Self;
                        if (!folder.IsFileSystem) continue;
                        string path = folder.Path;
                        if (path != null && LocalApp.Comparer.Equals(target, path.TrimEnd('\\'))) return hwnd;
                    } catch (COMException) { }
                      catch (RuntimeBinderException) { }
                }
            } catch (COMException) { }
              catch (RuntimeBinderException) { }
            return IntPtr.Zero;
        }
        internal static string[] Selected(IntPtr original)
        {
            var files = new List<string>();
            return Read(original,false,files) == null ? Array.Empty<string>() : files.ToArray();
        }

        private static string Read(IntPtr original, bool includeDesktop, List<string> selection)
        {
            if (original == IntPtr.Zero) return null;
            var name = new StringBuilder(64);
            if (GetClassName(original, name, name.Capacity) == 0) return null;
            string kind = name.ToString();
            if (kind == "Progman" || (kind == "WorkerW" &&
                FindWindowEx(original, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero))
                return includeDesktop ? Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory) : null;
            if (kind != "CabinetWClass" && kind != "ExploreWClass") return null;

            try {
                var tab = FindWindowEx(original, IntPtr.Zero, "ShellTabWindowClass", null);
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application", true));
                foreach (dynamic view in shell.Windows()) {
                    if (view == null || (int)view.HWND != original.ToInt32() || !MatchesTab((object)view, tab)) continue;
                    dynamic folder = view.Document.Folder.Self;
                    if (!folder.IsFileSystem) return null;
                    if (selection != null) {
                        dynamic entries = view.Document.SelectedItems();
                        if (entries.Count < 1 || entries.Count > 64) return null;
                        foreach (dynamic file in entries) {
                            if (!file.IsFileSystem) return null;
                            selection.Add((string)file.Path);
                        }
                    }
                    string path = folder.Path;
                    // cmd.exe cannot use a UNC share as its working directory.
                    return path != null && path.Length >= 3 && path[1] == ':' && path[2] == '\\' &&
                           Directory.Exists(path) ? path : null;
                }
            } catch (COMException) { } // Explorer closed or changed views during the gesture.
              catch (RuntimeBinderException) { }
            return null;
        }
    }
}
