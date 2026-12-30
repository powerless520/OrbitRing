using System;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;

namespace OrbitRing
{
    // Dedicated executable: never load local settings or dispatch actions.
    internal sealed class Baseline : Application
    {
        private bool measureStandby;

        [STAThread]
        public static int Main(string[] args)
        {
            if (args.Length == 1 && args[0] == "--trace") return TraceReplay.Run();
            if (args.Length == 1 && args[0] == "--ocr") return OcrProbe.Run();
            var app = new Baseline {
                ShutdownMode = ShutdownMode.OnExplicitShutdown,
                measureStandby = args.Length == 1 && args[0] == "--standby"
            };
            return app.Run();
        }

        private static async Task FirstFrame(Window window)
        {
            var rendered = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            window.ContentRendered += (s, e) => rendered.TrySetResult(true);
            window.Show();
            if (await Task.WhenAny(rendered.Task, Task.Delay(10000)) != rendered.Task)
                throw new TimeoutException(window.GetType().Name);
        }

        private static void Report(string metric, double[] samples)
        {
            Array.Sort(samples);
            Console.WriteLine(FormattableString.Invariant(
                $"{metric} n={samples.Length} p50={samples[(samples.Length - 1) / 2]:F3} p95={samples[(int)Math.Ceiling(samples.Length * .95) - 1]:F3}"));
        }

        // Use the same DispatcherTimer as Monitor without injecting input. Place a
        // synthetic press at each phase of the interval and measure the next tick.
        private static async Task Polling(string name, uint age)
        {
            int interval = new TriggerPolling(() => 0u).Interval(false, false, false, 220, age);
            var samples = new double[interval];
            var done = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(interval) };
            var clock = Stopwatch.StartNew();
            int phase = 0;
            timer.Tick += (sender, args) => {
                double gap = clock.Elapsed.TotalMilliseconds;
                clock.Restart();
                if (gap < phase) return;
                samples[phase] = gap - phase;
                if (++phase == samples.Length) {
                    timer.Stop();
                    done.SetResult(true);
                }
            };
            timer.Start();
            await done.Task;
            Report(name, samples);
        }

        // Replay a held modifier at evenly spaced phases of an idle or active
        // polling interval. The timer and WPF window are real, the press is not.
        private static async Task Holds(Settings settings, CuePlayer audio, uint age)
        {
            var policy = new TriggerPolling(() => 0u);
            int interval = policy.Interval(false, false, false, settings.delay, age);
            var samples = new double[24];
            for (int i = 0; i < samples.Length; i++) {
                double phase = (double)i * interval / samples.Length;
                var detected = new Stopwatch();
                var timer = new DispatcherTimer();
                var ready = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
                var elapsed = new Stopwatch();
                timer.Tick += (_, __) => {
                    if (!detected.IsRunning) {
                        if (elapsed.Elapsed.TotalMilliseconds < phase) return;
                        detected.Start();
                        Monitor.Schedule(timer, policy.Interval(false, true, false, settings.delay, age));
                    } else if (detected.ElapsedMilliseconds >= settings.delay) {
                        timer.Stop();
                        ready.TrySetResult(true);
                    }
                };
                elapsed.Start();
                Monitor.Schedule(timer, interval);
                try {
                    if (await Task.WhenAny(ready.Task, Task.Delay(3000)) != ready.Task)
                        throw new TimeoutException("Synthetic hold");
                } finally { timer.Stop(); }
                var popup = new Overlay(settings.Active.actions, settings, false, audio, _ => {});
                await FirstFrame(popup);
                samples[i] = elapsed.Elapsed.TotalMilliseconds - phase;
                popup.Complete(false);
                await System.Windows.Threading.Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            }
            Report($"synthetic_hold_{settings.delay}ms_poll_{interval}ms_to_content_ms", samples);
        }

        protected override async void OnStartup(StartupEventArgs e)
        {
            base.OnStartup(e);
            try {
                string engine = RustCore.Enabled ? "rust" : "native";
                Console.WriteLine("engine=" + engine);
                var expected = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_ENGINE");
                if (!string.IsNullOrEmpty(expected) && expected != engine)
                    throw new InvalidOperationException("Unexpected gesture engine");
                using (var process = Process.GetCurrentProcess())
                using (var audio = new CuePlayer(new Settings(), null)) {
                    var settings = new Settings();
                    var editor = new Studio(settings, audio, () => {}, () => {});
                    await FirstFrame(editor);
                    double startup = (DateTime.UtcNow - process.StartTime.ToUniversalTime()).TotalMilliseconds;
                    Console.WriteLine(FormattableString.Invariant($"process_to_editor_ms={startup:F1}"));
                    editor.Close();
                    if (editor.IsVisible || editor.HasWorkspace) throw new InvalidOperationException("Editor still active");

                    // Block every trigger before the monitor can install hooks or open a wheel.
                    using (var monitor = new Monitor(settings, audio, () => true, (_, __) => {})) {
                        await Task.Delay(measureStandby ? 5000 : 2000);
                        process.Refresh();
                        long initial = process.WorkingSet64;
                        var cpu = process.TotalProcessorTime;
                        var wall = Stopwatch.StartNew();
                        await Task.Delay(measureStandby ? 60000 : 15000);
                        wall.Stop();
                        double used = (process.TotalProcessorTime - cpu).TotalSeconds / wall.Elapsed.TotalSeconds;
                        process.Refresh();
                        Console.WriteLine(FormattableString.Invariant(
                            $"idle_seconds={wall.Elapsed.TotalSeconds:F2} cpu_one_core_pct={100 * used:F3} working_set_mib={process.WorkingSet64 / 1048576.0:F2}"));
                        if (measureStandby) Console.WriteLine(FormattableString.Invariant(
                            $"start_working_set_mib={initial / 1048576.0:F2} end_private_mib={process.PrivateMemorySize64 / 1048576.0:F2}"));
                    }

                    var samples = new double[20];
                    for (var i = -1; i < samples.Length; i++) {
                        var clock = Stopwatch.StartNew();
                        var popup = new Overlay(settings.Active.actions, settings, false, audio, _ => {});
                        await FirstFrame(popup);
                        double elapsed = clock.Elapsed.TotalMilliseconds;
                        popup.Complete(false);
                        if (i < 0) Console.WriteLine(FormattableString.Invariant($"first_overlay_ms={elapsed:F3}"));
                        else samples[i] = elapsed;
                        await System.Windows.Threading.Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                    }
                    Report("warm_overlay_ms", samples);
                    await Polling("synthetic_active_wait_ms", 0);
                    await Polling("synthetic_idle_wait_ms", 30000);
                    if (measureStandby) {
                        await Holds(settings, audio, 0);
                        await Holds(settings, audio, 30000);
                    }
                    editor.Exiting = true;
                    editor.Close();
                }
                Shutdown(0);
            } catch (Exception ex) {
                Console.Error.WriteLine(ex);
                Shutdown(1);
            }
        }
    }
}
