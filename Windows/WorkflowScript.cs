using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OrbitRing
{
    // Keep an external file locked for reading from preview through PowerShell's -File open.
    // Never pass script text, paths or command arguments through a shell command line.
    internal sealed class WorkflowScript : IDisposable
    {
        internal static readonly string Interpreter = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        private readonly FileStream file;
        private readonly string temporary;
        private readonly byte[] reviewed;
        internal readonly string Body, DirectoryPath;
        internal string Preview => (temporary == null ? file.Name : "内联 PowerShell") +
            "\n工作目录   " + DirectoryPath + "\n\n" + Body;

        internal WorkflowScript(PluginStep step, string project)
        {
            if (!step.IsScript) throw new InvalidDataException("需要本机脚本。");
            step.Validate(true);
            DirectoryPath = project ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!Directory.Exists(DirectoryPath)) throw new DirectoryNotFoundException("工作目录不可用。");
            if (!File.Exists(Interpreter)) throw new FileNotFoundException("未找到 Windows PowerShell。");
            try {
                string path = step.value;
                if (step.kind == "script") {
                    temporary = path = Path.Combine(Path.GetTempPath(), "OrbitRing-" + Guid.NewGuid().ToString("N") + ".ps1");
                    using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    using (var writer = new StreamWriter(output, new UTF8Encoding(true))) writer.Write(step.value);
                }
                file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
                if (file.Length > 16387) throw new InvalidDataException("脚本文件不能超过 16 KB。");
                var bytes = reviewed = new BinaryReader(file).ReadBytes((int)file.Length);
                bool bom = bytes.Take(3).SequenceEqual(new byte[] { 239, 187, 191 });
                if (!bom && bytes.Any(b => b > 127))
                    throw new InvalidDataException("含中文的脚本请保存为 UTF-8 BOM，确保 PowerShell 与预览一致。");
                int start = bom ? 3 : 0;
                Body = new UTF8Encoding(false, true).GetString(bytes, start, bytes.Length - start);
                new PluginStep { kind = "script", value = Body }.Validate(true);
            } catch { Dispose(); throw; }
        }

        private static async Task<string> Drain(StreamReader stream)
        {
            var result = new StringBuilder();
            var buffer = new char[1024];
            int n;
            while ((n = await stream.ReadAsync(buffer, 0, buffer.Length).ConfigureAwait(false)) != 0)
                result.Append(buffer, 0, Math.Min(n, 4096 - result.Length));
            return result.ToString().Trim();
        }

        internal async Task<string> Run(CancellationToken token, int timeout = 30000)
        {
            token.ThrowIfCancellationRequested();
            using (var process = new Process { StartInfo = new ProcessStartInfo(Interpreter,
                "-NoLogo -NoProfile -NonInteractive -File \"" + file.Name + "\"") {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = DirectoryPath,
                RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true
            } }) {
                // Recheck the named path too in case a parent junction changed during review.
                using (var current = File.Open(file.Name, FileMode.Open, FileAccess.Read, FileShare.Read)) {
                    if (current.Length != reviewed.Length ||
                        !new BinaryReader(current).ReadBytes(reviewed.Length).SequenceEqual(reviewed))
                        throw new IOException("脚本已变化，请重新审阅。");
                    process.Start();
                }
                process.StandardInput.Close();
                var output = Drain(process.StandardOutput);
                var errors = Drain(process.StandardError);
                var clock = Stopwatch.StartNew();
                while (!process.HasExited) {
                    if (token.IsCancellationRequested || clock.ElapsedMilliseconds >= timeout) {
                        await Task.Run(() => Stop(process));
                        token.ThrowIfCancellationRequested();
                        throw new TimeoutException("脚本执行超时，已停止后续步骤。");
                    }
                    await Task.Delay(60);
                }
                token.ThrowIfCancellationRequested();
                var drained = Task.WhenAll(output, errors);
                if (await Task.WhenAny(drained, Task.Delay(800)) != drained)
                    throw new IOException("脚本已退出，输出管道仍被占用。请勿启动后台任务。");
                var text = string.Join("\n", (await drained).Where(s => s.Length != 0));
                string result = "脚本退出码 " + process.ExitCode + " · " + clock.ElapsedMilliseconds + " 毫秒\n" + text;
                if (process.ExitCode != 0) throw new IOException(result);
                return result;
            }
        }

        private static void Stop(Process process)
        {
            if (process.HasExited) return;
            try {
                using (var kill = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "taskkill.exe"),
                    "/PID " + process.Id + " /T /F") { UseShellExecute = false, CreateNoWindow = true }))
                    kill?.WaitForExit(1500);
            } catch (System.ComponentModel.Win32Exception) { }
            if (!process.HasExited) process.Kill();
            if (!process.WaitForExit(1000)) throw new IOException("未能确认脚本已退出，请检查任务管理器。");
        }

        public void Dispose()
        {
            file?.Dispose();
            if (temporary != null) {
                try { File.Delete(temporary); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }
}
