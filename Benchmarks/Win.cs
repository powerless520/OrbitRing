using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using System.Windows;
using OrbitRing;

internal static class Bench
{
    private struct Sample
    {
        public double X, Y, Travel;
        public int Ms;
        public Sample(string line)
        {
            var fields = line.Split(',');
            Ms = int.Parse(fields[0]);
            int dx = int.Parse(fields[1]), dy = int.Parse(fields[2]);
            Travel = Math.Sqrt(dx * dx + dy * dy);
            X = dx / 320.0;
            Y = dy / 320.0;
        }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static uint Replay(Sample[] trace, Aim aim, List<Sector> items, int passes)
    {
        uint sum = 0;
        for (int i = 0; i < passes; i++) {
            foreach (var sample in trace) {
                aim.Track(items, sample.X, sample.Y, sample.Travel, false, sample.Ms, 320);
                int state = (aim.Index + 1) * 100 + (aim.Branch + 1) * 10 + aim.Child + 1;
                sum = unchecked(sum * 31 + (uint)state);
            }
        }
        return sum;
    }

    [STAThread]
    public static int Main()
    {
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        int code = 1;
        app.Startup += async (sender, args) => {
            try {
                var trace = File.ReadLines("Benchmarks/trace.csv").Skip(1).Select(line => new Sample(line)).ToArray();
                var items = Profile.Default().actions;
                items[0] = new Sector("group");
                var aim = new Aim();
                var settings = new Settings();
                using (var silent = new CuePlayer(settings, null))
                using (var process = Process.GetCurrentProcess()) {
                    var window = new Studio(settings, silent, () => {}, () => {}) {
                        WindowStartupLocation = WindowStartupLocation.Manual, Left = -12000, Top = 0, ShowActivated = false
                    };
                    window.Show();
                    await Task.Delay(800);
                    process.Refresh();
                    var shown = process.PrivateMemorySize64 / 1048576.0;
                    window.Close();
                    uint digest = Replay(trace, aim, items, 1);
                    Replay(trace, aim, items, 200);
                    await Task.Delay(700);
                    process.Refresh();
                    var start = process.TotalProcessorTime;
                    var clock = Stopwatch.StartNew();
                    await Task.Delay(4000);
                    process.Refresh();
                    double idle = (process.TotalProcessorTime - start).TotalMilliseconds / clock.Elapsed.TotalSeconds;
                    double memory = process.PrivateMemorySize64 / 1048576.0;
                    var times = new double[31];
                    uint checksum = 0;
                    start = process.TotalProcessorTime;
                    for (int i = 0; i < times.Length; ++i) {
                        clock.Restart();
                        checksum = unchecked(checksum + Replay(trace, aim, items, 2000));
                        clock.Stop();
                        times[i] = clock.ElapsedTicks * 1e9 / Stopwatch.Frequency / (trace.Length * 2000);
                    }
                    process.Refresh();
                    double work = (process.TotalProcessorTime - start).TotalMilliseconds * 1e6 / (trace.Length * 2000 * times.Length);
                    Array.Sort(times);
                    Console.WriteLine($"trace={trace.Length} digest={digest} checksum={checksum} p50_ns={times[15]} p95_ns={times[29]} cpu_ms_per_M={work} open_MiB={shown} idle_MiB={memory} idle_cpu_ms_s={idle}");
                    if (digest != 166605165 || checksum != 1152260336) throw new Exception("Trace changed");
                    window.Exiting = true;
                    code = 0;
                }
            } catch (Exception error) { Console.Error.WriteLine(error); }
            finally { app.Shutdown(code); }
        };
        return app.Run();
    }
}
