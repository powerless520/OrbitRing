using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;

namespace OrbitRing
{
    // Adapted from feature/v2.6-rust-core Benchmarks/Win.cs. Advance the
    // clock across passes so a backwards timestamp cannot invalidate a run.
    internal static class TraceReplay
    {
        public static int Run()
        {
            CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
            var trace = File.ReadLines("Shared/Fixtures/benchmark.csv").Skip(1).Select(row => {
                var fields = row.Split(',');
                int ms = int.Parse(fields[0]), x = int.Parse(fields[1]), y = int.Parse(fields[2]);
                return (ms, dx: x / 320.0, dy: y / 320.0, travel: Math.Sqrt(x*x + y*y));
            }).ToArray();
            var items = Profile.Default().actions;
            items[0] = new Sector("group");
            var aim = new Aim(fixedItems: items);
            long offset = 0;
            uint Replay(int passes)
            {
                uint sum = 0;
                for (int i = 0; i < passes; i++) {
                    foreach (var p in trace) {
                        aim.Track(items, p.dx, p.dy, p.travel, false, offset + p.ms, 320);
                        int state = (aim.Index + 1) * 100 + (aim.Branch + 1) * 10 + aim.Child + 1;
                        sum = unchecked(sum * 31 + (uint)state);
                    }
                    offset += 1200;
                }
                return sum;
            }
            uint digest = Replay(1), checksum = 0;
            Replay(200);
            var timings = new double[31];
            for (int i = 0; i < timings.Length; i++) {
                long start = Stopwatch.GetTimestamp();
                checksum = unchecked(checksum + Replay(2000));
                timings[i] = (Stopwatch.GetTimestamp() - start) * 1e9 / Stopwatch.Frequency / (trace.Length * 2000);
            }
            if (digest != 166605165 || checksum != 1152260336) throw new InvalidDataException("Trace mismatch");
            Array.Sort(timings);
            string mode = !RustCore.Enabled ? "native" : RustCore.InPlace ? "ref" : "value";
            Console.WriteLine($"{mode},{timings[15]:F3},{timings[29]:F3},{digest},{checksum}");
            return 0;
        }
    }
}
