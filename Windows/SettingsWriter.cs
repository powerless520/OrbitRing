using System;
using System.IO;
using System.Threading.Tasks;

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

        public static void SaveFile(string path, Settings snapshot)
        {
            byte[] bytes = Json.Write(snapshot);
            if (bytes.Length > 8 * 1024 * 1024) throw new InvalidOperationException("本机方案超过 8 MB。");
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(temp, bytes);
                if (File.Exists(path)) File.Replace(temp, path, null);
                else File.Move(temp, path);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
