using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using Microsoft.Win32;

namespace OrbitRing
{
    internal static class Terminal
    {
        private static readonly string CommandPrompt = Path.Combine(Environment.SystemDirectory, "cmd.exe");

        private static string RegisteredGit(RegistryKey hive)
        {
            try {
                using (var key = hive.OpenSubKey(@"SOFTWARE\GitForWindows"))
                    return key?.GetValue("InstallPath") as string;
            } catch (UnauthorizedAccessException) { return null; }
              catch (System.Security.SecurityException) { return null; }
              catch (IOException) { return null; }
        }

        private static IEnumerable<string> GitRoots()
        {
            foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine }) {
                string root = RegisteredGit(hive);
                if (!string.IsNullOrWhiteSpace(root) && root.IndexOfAny(Path.GetInvalidPathChars()) < 0) yield return root;
            }
            yield return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Git");
            yield return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Git");
            // Portable installations may only put Git's bin or cmd directory on PATH.
            foreach (var entry in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';')) {
                string dir = entry.Trim().Trim('"').TrimEnd('\\', '/');
                if (dir.IndexOfAny(Path.GetInvalidPathChars()) >= 0) continue;
                string leaf = Path.GetFileName(dir);
                if (!LocalApp.Comparer.Equals(leaf, "cmd") && !LocalApp.Comparer.Equals(leaf, "bin")) continue;
                string git = LocalApp.Canonical(Path.Combine(dir, "git.exe"));
                if (git != null && File.Exists(git)) yield return Path.GetDirectoryName(dir);
            }
        }

        public static List<string> Choices()
        {
            var paths = new List<string>();
            void Add(string path) {
                path = LocalApp.Canonical(path);
                if (path != null && File.Exists(path) && !paths.Contains(path, LocalApp.Comparer)) paths.Add(path);
            }
            foreach (string root in GitRoots()) {
                Add(Path.Combine(root, "git-bash.exe"));
                if (paths.Count != 0) break;
            }
            Add(CommandPrompt);
            Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Microsoft\WindowsApps\wt.exe"));
            Add(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"));
            Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"PowerShell\7\pwsh.exe"));
            return paths;
        }

        public static string Name(string path)
        {
            switch (Path.GetFileName(path).ToLowerInvariant()) {
                case "git-bash.exe": return "Git Bash";
                case "cmd.exe": return "命令提示符";
                case "wt.exe": return "Windows Terminal";
                case "powershell.exe": return "Windows PowerShell";
                case "pwsh.exe": return "PowerShell";
                default: return Path.GetFileName(path);
            }
        }

        public static ProcessStartInfo StartInfo(string selected, string directory, IntPtr original)
        {
            string exe = string.IsNullOrEmpty(selected) ? Choices().FirstOrDefault() : LocalApp.Canonical(selected);
            if (exe == null || !File.Exists(exe))
                throw new FileNotFoundException("找不到默认终端，请在偏好设置中重新选择。");
            if (string.IsNullOrWhiteSpace(directory)) directory = ExplorerFolder.Current(original) ?? Native.Expand("~");
            if (!Directory.Exists(directory)) throw new DirectoryNotFoundException("工作目录不存在。");
            // Pass the directory as data, never as a shell command.
            string args = "";
            switch (Path.GetFileName(exe).ToLowerInvariant()) {
                case "git-bash.exe": args = "--cd=\"" + directory.Replace('\\', '/') + "\""; break;
                case "wt.exe": args = "-d ."; break;
                case "cmd.exe": args = "/D"; break;
            }
            var info = Native.DesktopApp(exe, args);
            info.WorkingDirectory = directory;
            return info;
        }
    }
}
