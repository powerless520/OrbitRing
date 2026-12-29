using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace OrbitRing
{
    internal enum FailureMode { Stop, Continue, Ask, Retry }
    internal enum FailureChoice { Stop, Skip, Retry }

    internal sealed class ScriptExitException : IOException
    {
        internal readonly int ExitCode;
        internal readonly long Milliseconds;
        internal readonly string Reason;

        internal ScriptExitException(int code, long ms, string stdout, string stderr, string details) : base(details)
        {
            ExitCode = code;
            Milliseconds = ms;
            // Prefer the actual diagnostic to progress messages written on stdout.
            var text = string.IsNullOrWhiteSpace(stderr) ? stdout : stderr;
            var diagnostic = Regex.Split(text, @"(?m)^\s*(?:\+|所在位置\s|At\s+[A-Za-z]:\\|CategoryInfo\s*:|FullyQualifiedErrorId\s*:)")[0].Trim();
            // Windows PowerShell can wrap the temporary script path across lines.
            diagnostic = Regex.Replace(diagnostic, @"(?is)^(?:[a-z]:\\|\\\\).*?\.ps1\s*:\s*", "");
            var first = diagnostic.Split('\r', '\n').FirstOrDefault(s => !string.IsNullOrWhiteSpace(s));
            Reason = string.IsNullOrWhiteSpace(first) || Regex.IsMatch(first, @"^[a-zA-Z]:\\")
                ? "脚本未正常结束，请展开详细错误查看输出。" : first.Trim();
        }
    }

    internal sealed class StepFailure
    {
        internal readonly int Number, Attempt;
        internal readonly string Name, Reason, Details;
        internal readonly bool Script, CanChoose;
        internal readonly int? ExitCode;
        internal readonly long Milliseconds;

        internal StepFailure(int index, PluginStep step, string name, Exception error, long ms, int attempt)
        {
            Number = index + 1;
            Name = name;
            Attempt = attempt;
            Script = step.IsScript || step.kind == LocalScript.Reference;
            CanChoose = step.failure == FailureMode.Ask || step.failure == FailureMode.Retry;
            var exit = error as ScriptExitException;
            ExitCode = exit?.ExitCode;
            Milliseconds = exit?.Milliseconds ?? ms;
            Details = error.Message;
            var message = exit?.Reason ?? error.Message.Split('\n')[0].Trim();
            if (string.IsNullOrWhiteSpace(message)) message = "执行失败，请查看详细错误。";
            Reason = message.Length <= 160 ? message : message.Substring(0, 157) + "…";
        }
    }

    // One instance per run. Resolve a failure inside its own dispatch so the Rust
    // cursor only advances once, and parallel siblings are never replayed.
    internal sealed class StepRecovery
    {
        private readonly Func<StepFailure, FailureChoice> prompt;
        private readonly SemaphoreSlim dialogs = new SemaphoreSlim(1, 1);
        private volatile bool stopped;
        internal readonly SortedSet<int> Skipped = new SortedSet<int>();
        internal StepFailure StoppedAt { get; private set; }
        internal StepRecovery(Func<StepFailure, FailureChoice> prompt) { this.prompt = prompt; }

        internal async Task<bool> Run(PluginStep step, int index, string name, Func<Task> run,
            CancellationToken token, Action<int> onRetry = null)
        {
            step.ValidateFailure();
            int remaining = step.retries;
            for (int attempt = 1; ; attempt++) {
                token.ThrowIfCancellationRequested();
                if (stopped) throw new OperationCanceledException();
                if (attempt > 1) onRetry?.Invoke(attempt);
                var clock = Stopwatch.StartNew();
                try {
                    await run();
                    token.ThrowIfCancellationRequested();
                    return true;
                } catch (OperationCanceledException) { throw; }
                catch (Exception ex) {
                    token.ThrowIfCancellationRequested();
                    var failure = new StepFailure(index, step, name, ex, clock.ElapsedMilliseconds, attempt);
                    var policy = RustCore.SupportsAutomation
                        ? (FailureMode)RustCore.Decision(RustCore.ConfigOp.FailurePolicy, (int)step.failure, remaining)
                        : step.failure == FailureMode.Retry && remaining == 0 ? FailureMode.Ask : step.failure;
                    if (policy == FailureMode.Retry) {
                        remaining--;
                        await Task.Delay(500, token);
                        continue;
                    }
                    await dialogs.WaitAsync(token);
                    try {
                        token.ThrowIfCancellationRequested();
                        if (stopped) throw new OperationCanceledException();
                        var choice = policy == FailureMode.Continue ? FailureChoice.Skip : prompt(failure);
                        token.ThrowIfCancellationRequested();
                        if (policy == FailureMode.Stop) choice = FailureChoice.Stop;
                        if (choice == FailureChoice.Retry) continue;
                        if (choice == FailureChoice.Skip) {
                            Skipped.Add(index + 1);
                            return false;
                        }
                        StoppedAt = failure;
                        stopped = true;
                        throw new OperationCanceledException();
                    } finally { dialogs.Release(); }
                }
            }
        }
    }
}
