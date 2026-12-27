using System;
using System.Diagnostics;
using System.Collections.Generic;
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
        private readonly int timeoutSeconds;
        private readonly string executable;
        internal readonly ScriptOptions Options;
        internal readonly Dictionary<string, string> Values = new Dictionary<string, string>();
        internal string JournalName { get; set; }
        internal string Output { get; private set; }
        internal string Preview => (temporary == null ? file.Name : "内联脚本") + "\n解释器   " + executable +
            string.Concat(Values.Select(pair => "\n" + pair.Key + "   " + pair.Value)) +
            "\n工作目录   " + DirectoryPath + "\n超时   " + timeoutSeconds + " 秒\n\n" + Body;

        internal WorkflowScript(PluginStep step, string project)
        {
            if (!step.IsScript) throw new InvalidDataException("需要本机脚本。");
            step.Validate(true);
            Options = step.options ?? new ScriptOptions();
            executable = Options.python ? Options.PythonPath : Interpreter;
            timeoutSeconds = StepLimits.ScriptSeconds(step.timeoutSeconds);
            DirectoryPath = project ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!Directory.Exists(DirectoryPath)) throw new DirectoryNotFoundException("工作目录不可用。");
            if (!File.Exists(executable)) throw new FileNotFoundException(Options.python ?
                "未找到 Python 3。请在脚本编辑器中选择 python.exe。" : "未找到 Windows PowerShell。");
            try {
                string path = step.value;
                if (step.kind == "script") {
                    temporary = path = Path.Combine(Path.GetTempPath(), "OrbitRing-" + Guid.NewGuid().ToString("N") + (Options.python ? ".py" : ".ps1"));
                    using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    using (var writer = new StreamWriter(output, new UTF8Encoding(true))) writer.Write(step.value);
                }
                file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
                if (file.Length > 16387) throw new InvalidDataException("脚本文件不能超过 16 KB。");
                var bytes = reviewed = new BinaryReader(file).ReadBytes((int)file.Length);
                bool bom = bytes.Take(3).SequenceEqual(new byte[] { 239, 187, 191 });
                if (!Options.python && !bom && bytes.Any(b => b > 127))
                    throw new InvalidDataException("含中文的脚本请保存为 UTF-8 BOM，确保 PowerShell 与预览一致。");
                int start = bom ? 3 : 0;
                Body = new UTF8Encoding(false, true).GetString(bytes, start, bytes.Length - start);
                if (Options.python && Body.Split('\n').Take(2).Any(line =>
                    System.Text.RegularExpressions.Regex.IsMatch(line, @"^\s*#.*?coding[:=]\s*(?!utf-?8\b)\S", System.Text.RegularExpressions.RegexOptions.IgnoreCase)))
                    throw new InvalidDataException("Python 源文件请使用 UTF-8。");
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

        internal async Task<string> Run(CancellationToken token, int timeout = 0)
        {
            var timer = Stopwatch.StartNew();
            string status = "失败";
            Output = null;
            try {
                var result = await Execute(token, timeout);
                status = "成功";
                return result;
            } catch (OperationCanceledException) { status = "取消"; throw; }
            catch (TimeoutException) { status = "超时"; throw; }
            catch (ScriptExitException e) { status = "退出码 " + e.ExitCode; throw; }
            finally { ScriptJournal.Append(JournalName, Options.python, status, timer.ElapsedMilliseconds); }
        }

        private async Task<string> Execute(CancellationToken token, int timeout)
        {
            if (timeout == 0) timeout = timeoutSeconds * 1000;
            token.ThrowIfCancellationRequested();
            using (var process = new Process { StartInfo = new ProcessStartInfo(executable,
                (Options.python ? "-I -X utf8 " : "-NoLogo -NoProfile -NonInteractive -File ") + "\"" + file.Name + "\"") {
                UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = DirectoryPath,
                RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true
            } }) {
                var info = process.StartInfo;
#if !NETFRAMEWORK
                Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
#endif
                // The child has no console. Windows PowerShell writes its OEM code page,
                // even when the host inherited a UTF-8 console from the test runner.
                info.StandardOutputEncoding = info.StandardErrorEncoding = Options.python ? Encoding.UTF8 :
                    Encoding.GetEncoding(System.Globalization.CultureInfo.CurrentCulture.TextInfo.OEMCodePage);
                foreach (string key in info.EnvironmentVariables.Keys.Cast<string>().ToArray())
                    if (key.StartsWith("ORBIT_", StringComparison.OrdinalIgnoreCase)) info.EnvironmentVariables.Remove(key);
                foreach (var field in Options.fields)
                    if (!Values.ContainsKey(field.Variable)) throw new InvalidDataException("缺少参数 " + field.label);
                foreach (var pair in Values) info.EnvironmentVariables[pair.Key] = pair.Value;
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
                        throw new TimeoutException("脚本执行超时，已请求停止本次执行。");
                    }
                    await Task.Delay(60);
                }
                token.ThrowIfCancellationRequested();
                var drained = Task.WhenAll(output, errors);
                if (await Task.WhenAny(drained, Task.Delay(800)) != drained)
                    throw new IOException("脚本已退出，输出管道仍被占用。请勿启动后台任务。");
                var streams = await drained;
                Output = streams[0];
                var text = string.Join("\n", streams.Where(s => s.Length != 0));
                long elapsed = clock.ElapsedMilliseconds;
                string result = "脚本退出码 " + process.ExitCode + " · " + elapsed + " 毫秒\n" + text;
                if (process.ExitCode != 0) throw new ScriptExitException(process.ExitCode, elapsed, streams[0], streams[1], result);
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
