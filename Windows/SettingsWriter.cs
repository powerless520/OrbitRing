using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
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
        private static byte[] ReadBytes(string path, out bool invalid)
        {
            invalid = false;
            try {
                using (var file = File.OpenRead(path))
                using (var reader = new BinaryReader(file)) {
                    if (file.Length > Settings.MaxBytes) { invalid = true; return null; }
                    return reader.ReadBytes((int)file.Length);
                }
            } catch (IOException error) when (error is FileNotFoundException || error is DirectoryNotFoundException) {
                return null;
            }
        }

        private static Settings ReadFile(string path, out bool invalid)
        {
            var bytes = ReadBytes(path, out invalid);
            return bytes == null ? null : Decode(bytes, out invalid);
        }

        private static Settings Decode(byte[] bytes, out bool invalid)
        {
            invalid = false;
            try { return Settings.Load(bytes); }
            catch (Exception error) when (error is InvalidDataException || error is SerializationException ||
                error is XmlException || error is FormatException || error is ArgumentException || error is OverflowException) {
                invalid = true;
                return null;
            }
        }

        internal const string CurrentFile = "settings-v2.json";

        // Leave ordinary legacy files byte-for-byte intact. Early preview builds used the old
        // file name for conditional steps. Archive them before making an old-reader-safe copy.
        private static void ProtectPreview(string path, Settings legacy)
        {
            if (legacy == null) return;
            bool UnsafeSteps(List<PluginStep> steps) => steps.Count > 8 || steps.Any(step =>
                step.disabled || step.Linked || step.CustomFailure || step.options != null || step.timeoutSeconds != 0 ||
                step.kind == LocalScript.Reference || (step.kind == "wait" && step.Validate(true) > 3000)) ||
                steps.Where(s => s.kind == "wait").Sum(s => s.Validate(true)) > 5000;
            bool UnsafePlugin(InstalledPlugin entry) => entry.manifest.commands.Any(c => UnsafeSteps(c.steps));
            var removed = new HashSet<string>(legacy.scenes.Where(s => UnsafeSteps(s.recipe.steps)).Select(s => s.id));
            var plugins = legacy.plugins.Where(UnsafePlugin).Select(p => p.manifest.id).ToArray();
            bool draft = legacy.workflowDraft != null && UnsafePlugin(legacy.workflowDraft);
            if (removed.Count == 0 && plugins.Length == 0 && !draft && legacy.scripts.Count == 0 &&
                !legacy.profiles.SelectMany(p => p.All).Any(item => item.kind == LocalScript.Reference)) return;
            var safe = Settings.Load(Encode(legacy));
            safe.scenes.RemoveAll(s => removed.Contains(s.id));
            foreach (var item in safe.profiles.SelectMany(p => p.All)) {
                if (item.kind == LocalScript.Reference || (item.kind == "scene" && removed.Contains(item.target))) {
                    item.kind = "unassigned";
                    item.target = "";
                }
            }
            foreach (var id in plugins) safe.RemovePlugin(id);
            if (draft) safe.workflowDraft = null;
            safe.scripts.Clear();
            Commit(path, Encode(safe), path + ".pre-automation-" + Guid.NewGuid().ToString("N"));
        }

        internal static Settings Open(string directory, Func<string, bool> confirm)
        {
            string path = Path.Combine(directory, CurrentFile);
            if (File.Exists(path) || File.Exists(path + ".bak")) return LoadFile(path, confirm);
            string legacy = Path.Combine(directory, "settings.json");
            var original = ReadFile(legacy, out bool invalid);
            var previous = ReadFile(legacy + ".bak", out bool invalidBackup);
            bool primary = original != null;
            if (original == null) {
                original = previous;
                if (!invalid && original == null && !invalidBackup) return Settings.Fresh();
                string action = original != null ? "从旧版备份恢复" : "使用默认设置";
                if (!confirm("旧版设置缺失或无效。是否" + action + "？旧版文件将保留。\n" + directory)) return null;
                if (original == null) original = Settings.Fresh();
            }
            // Create only after validation. Never rotate or overwrite an existing newer snapshot.
            Commit(path, Encode(original), null);
            if (primary) ProtectPreview(legacy, original);
            ProtectPreview(legacy + ".bak", previous);
            return original;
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
            var bytes = Encode(snapshot);
            // The primary may have changed since startup. Never turn an unreadable
            // primary into the recovery copy, or silently skip a pending restore.
            var previous = ReadBytes(path, out bool invalid);
            if (previous != null) {
                // Encode already validated these exact bytes. A reverted edit
                // must not replace the last distinct backup with the primary.
                if (previous.SequenceEqual(bytes)) return;
                Decode(previous, out invalid);
            }
            string backup = path + ".bak";
            if (invalid || (previous == null && File.Exists(backup)))
                throw new InvalidDataException("当前设置文件已损坏或缺失。已保留原文件和备份，请重新打开 Vekori 进行恢复。");
            Commit(path, bytes, previous == null ? null : backup);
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
