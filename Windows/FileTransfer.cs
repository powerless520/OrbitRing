using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;

namespace OrbitRing
{
    // File operations also run in the headless regression suite, without opening dialogs or Explorer.
    internal static class FileTransfer
    {
        private static IEnumerable<string> Walk(string path)
        {
            var attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReparsePoint) != 0)
                throw new IOException("请跳过链接或重解析点：" + path);
            yield return path;
            if ((attributes & FileAttributes.Directory) != 0)
                foreach (var child in Directory.EnumerateFileSystemEntries(path))
                    foreach (var item in Walk(child)) yield return item;
        }

        private static bool Inside(string path, string parent) =>
            path.StartsWith(parent + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);

        internal static void Run(string[] files, string action, string destination)
        {
            if (files == null || files.Length == 0 || files.Length > 64 ||
                (action != "move" && action != "copy" && action != "zip"))
                throw new InvalidDataException("请选择 1–64 个文件或文件夹。");
            destination = Path.GetFullPath(destination);
            var sources = files.Select(f => Path.GetFullPath(f).TrimEnd(Path.DirectorySeparatorChar)).ToArray();
            var names = new HashSet<string>(LocalApp.Comparer);
            var parent = Path.GetDirectoryName(sources[0]);
            if (action != "zip" && !Directory.Exists(destination)) throw new DirectoryNotFoundException(destination);
            foreach (var file in sources) {
                if (!File.Exists(file) && !Directory.Exists(file)) throw new FileNotFoundException("找不到源文件。", file);
                if (LocalApp.Comparer.Equals(file, destination) || Inside(destination, file))
                    throw new IOException("目标不能是所选文件夹或其子目录。");
                if (sources.Any(other => Inside(file, other)))
                    throw new IOException("请只选择外层文件夹，不要同时选择其中的项目。");
                if (action == "zip" && !LocalApp.Comparer.Equals(parent, Path.GetDirectoryName(file)))
                    throw new IOException("压缩项目须在同一目录。");
                string target = action == "zip" ? destination : Path.Combine(destination, Path.GetFileName(file));
                if (!names.Add(Path.GetFileName(file)) || File.Exists(target) || Directory.Exists(target))
                    throw new IOException("存在重名项目，已停止。");
            }

            if (action == "zip") {
                WriteZip(sources, destination, parent);
                return;
            }
            foreach (var file in sources) {
                string target = Path.Combine(destination, Path.GetFileName(file));
                if (action == "move") {
                    if (Directory.Exists(file)) Directory.Move(file, target); else File.Move(file, target);
                } else {
                    foreach (var path in Walk(file)) {
                        string to = target + path.Substring(file.Length);
                        if (Directory.Exists(path)) Directory.CreateDirectory(to); else File.Copy(path, to, false);
                    }
                }
            }
        }

        private static void WriteZip(string[] sources, string destination, string parent)
        {
            // Publish only after the central directory is complete. File.Move refuses a late collision.
            string temp = Path.Combine(Path.GetDirectoryName(destination), Guid.NewGuid().ToString("N") + ".tmp");
            int prefix = parent.TrimEnd(Path.DirectorySeparatorChar).Length + 1;
            var output = File.Open(temp, FileMode.CreateNew, FileAccess.Write);
            try {
                using (output)
                using (var archive = new ZipArchive(output, ZipArchiveMode.Create)) {
                    foreach (var path in sources.SelectMany(Walk)) {
                        var name = path.Substring(prefix).Replace(Path.DirectorySeparatorChar, '/');
                        if (Directory.Exists(path)) { archive.CreateEntry(name + "/"); continue; }
                        var entry = archive.CreateEntry(name);
                        var modified = File.GetLastWriteTime(path);
                        if (modified.Year >= 1980 && modified.Year <= 2107) entry.LastWriteTime = modified;
                        using (var input = File.OpenRead(path))
                        using (var stream = entry.Open()) input.CopyTo(stream);
                    }
                }
                File.Move(temp, destination);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
