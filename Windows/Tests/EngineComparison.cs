using System;
using System.Diagnostics;
using System.Linq;
using OrbitRing;

internal static class EngineComparison
{
    public static void Run()
    {
        if (!RustCore.Enabled) return;
        int samples = 0;
        var random = new Random(253);
        for (int roots = 3; roots <= 8; roots++) {
            for (int parent = 0; parent < roots; parent++) {
                for (int leaves = 3; leaves <= 8; leaves++) {
                    var items = Enumerable.Range(0, roots).Select(_ => new Sector("terminal")).ToList();
                    items[parent] = new Sector("group") {
                        children = Enumerable.Range(0, leaves).Select(i =>
                            new Sector(i == leaves - 1 ? "unassigned" : "terminal")).ToList()
                    };
                    var native = new Aim(false);
                    var rust = new Aim(true, fixedItems: items);
                    void Compare(double angle, double radius, long ms, bool bounded, bool shifted = false) {
                        double x = Math.Sin(angle) * radius / 330, y = -Math.Cos(angle) * radius / 330;
                        native.Track(items, x, y, radius, bounded, ms, 330, shifted);
                        rust.Track(items, x, y, radius, bounded, ms, 330, shifted);
                        if (native.Index != rust.Index || native.Branch != rust.Branch || native.Child != rust.Child ||
                            native.OpenAt != rust.OpenAt || native.Selected(items) != rust.Selected(items))
                            throw new Exception($"Engine mismatch at sample {samples}: {roots}/{parent}/{leaves}, t={ms}, angle={angle}, radius={radius}");
                        samples++;
                    }
                    double axis = 2 * Math.PI * parent / roots;
                    Compare(axis, 110, 0, true);
                    Compare(axis, 120, 249, true);
                    Compare(axis, 120, 250, true);
                    for (int i = 0; i < leaves; i++)
                        Compare(axis + 2 * Math.PI * i / leaves, 205, 260 + i, true);
                    Compare(axis, 0, 280, true);
                    for (int i = 0; i < 256; i++)
                        Compare(random.NextDouble() * 2 * Math.PI, random.NextDouble() * 360, 300 + i * 16,
                                i % 3 != 0, i % 3 == 1);
                }
            }
        }
        var demo = Profile.Default().actions;
        var fixedAim = new Aim(true, fixedItems: demo);
        fixedAim.Track(demo, 0, -.35, 115, false, 0);
        if (fixedAim.Index != 0) throw new Exception("Frozen layout did not select first sector");
        fixedAim.Track(Profile.Default().actions, 0, -.35, 115, false, 1);
        if (fixedAim.Selected(demo) != null) throw new Exception("Wrong layout kept a stale selection");
        var invalid = new Aim(true);
        foreach (long ms in new long[] { 100, 50, 150 }) {
            invalid.Track(demo, 0, -.35, 115, false, ms);
            if ((invalid.Selected(demo) != null) != (ms == 100))
                throw new Exception("Invalid time must cancel the remainder of this gesture");
        }
        Console.WriteLine($"Native/Rust comparison passed: {samples} samples");
        foreach (bool useRust in new[] { false, true }) {
            var aim = new Aim(useRust);
            var timings = new long[10000];
            for (int i = -2000; i < timings.Length; i++) {
                long start = Stopwatch.GetTimestamp();
                aim.Track(demo, (i & 1) == 0 ? .35 : -.35, 0, 115, false, i + 2000);
                long elapsed = Stopwatch.GetTimestamp() - start;
                if (i >= 0) timings[i] = elapsed;
            }
            Array.Sort(timings);
            Console.WriteLine($"Track rust={useRust} P95 us={timings[9499] * 1e6 / Stopwatch.Frequency:F3}");
        }
    }
}
