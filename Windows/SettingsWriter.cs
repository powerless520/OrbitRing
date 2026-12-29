using System;
using System.IO;
using System.Runtime.Serialization;
using System.Threading.Tasks;
using System.Xml;

namespace OrbitRing
{
    // Mark and Submit run on the editor thread. The worker sees only independent snapshots.
    internal sealed class SettingsWriter
    {
        private readonly Action<Settings> write;
        private readonly Action<Exception> report;
        private readonly object gate = new object();
        private Task worker;
        private Settings latest;
        private long? firstChange;
        private Exception failure;

        public SettingsWriter(Action<Settings> write, Action<Exception> report)
        {
            this.write = write;
            this.report = report;
        }

        public int Mark(long now)
        {
            if (!firstChange.HasValue) firstChange = now;
            return (int)Math.Max(0, Math.Min(250, 1000 - (now - firstChange.Value)));
        }

        public void Submit(Settings settings)
        {
            if (!firstChange.HasValue) return;
            var snapshot = settings.Snapshot();
            firstChange = null;
            lock (gate) {
                latest = snapshot;
                if (worker == null) worker = Task.Run(Drain);
            }
        }

        private void Drain()
        {
            while (true) {
                Settings next;
                lock (gate) {
                    next = latest;
                    if (next == null) { worker = null; return; }
                    latest = null;
                }
                try { write(next); failure = null; }
                catch (Exception ex) { failure = ex; report(ex); }
            }
        }

        public Exception Finish(Settings settings)
        {
            Submit(settings);
            Task current;
            lock (gate) current = worker;
            current?.GetAwaiter().GetResult();
            return failure;
        }

        // A missing file is normal on first launch. I/O and permission errors must never trigger a reset.
        private static Settings ReadFile(string path, out bool invalid)
        {
            invalid = false;
            byte[] bytes;
            try {
                using (var file = File.OpenRead(path))
                using (var reader = new BinaryReader(file)) {
                    if (file.Length > Settings.MaxBytes) { invalid = true; return null; }
                    bytes = reader.ReadBytes((int)file.Length);
                }
            } catch (IOException error) when (error is FileNotFoundException || error is DirectoryNotFoundException) {
                return null;
            }

            try { return Settings.Load(bytes); }
            catch (Exception error) when (error is InvalidDataException || error is SerializationException ||
                error is XmlException || error is FormatException || error is ArgumentException || error is OverflowException) {
                invalid = true;
                return null;
            }
        }

        public static Settings LoadFile(string path, Func<string, bool> confirm)
        {
            var current = ReadFile(path, out bool invalid);
            if (current != null) return current;
            string backup = path + ".bak";
            var previous = ReadFile(backup, out bool invalidBackup);
            if (!invalid && previous == null && !invalidBackup) return Settings.Fresh();

            string problem = invalid ? "设置文件无效或超过 8 MB。" : "设置文件缺失。";
            string action = previous != null ? "是否从备份恢复上一次的设置？" : "没有可用的备份。是否使用默认设置重新开始？";
            string notice = invalid || invalidBackup ? "\n\n原有无效文件会加上 .corrupt- 标记，保留在原目录。" : "";
            if (!confirm(problem + action + notice + "\n\n设置目录为 " + Path.GetDirectoryName(path) +
                         "\n选择「否」将退出，不改动任何文件。")) return null;

            var restored = previous ?? Settings.Fresh();
            string suffix = ".corrupt-" + Guid.NewGuid().ToString("N");
            // Never rotate the unreadable primary into the known-good backup.
            if (invalidBackup) File.Copy(backup, backup + suffix);
            Commit(path, Encode(restored), invalid ? path + suffix : null);
            return restored;
        }

        private static byte[] Encode(Settings snapshot)
        {
            byte[] bytes = Json.Write(snapshot);
            if (bytes.Length > Settings.MaxBytes) throw new InvalidOperationException("本机方案超过 8 MB。");
            // Run the startup checks on the worker before replacing either on-disk copy.
            Settings.Load(bytes);
            return bytes;
        }

        public static void SaveFile(string path, Settings snapshot)
        {
            Commit(path, Encode(snapshot), File.Exists(path) ? path + ".bak" : null);
        }

        private static void Commit(string path, byte[] bytes, string previousPath)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(temp, bytes);
                if (previousPath != null) File.Replace(temp, path, previousPath);
                else File.Move(temp, path);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
