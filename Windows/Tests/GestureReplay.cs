using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using OrbitRing;

internal static class GestureReplay
{
    private const double Size = 330;
    private record Direction(int Count, double Dx, double Dy, int Expected, int Previous = -1);
    private record Flick(long Ms, double Dx, double Dy, bool Expected, double StartX = 600, bool HasGroup = false);
    private record Step(long Ms, double Dx, double Dy, int Root, int Branch = -1, int Leaf = -1);
    private record Trace(string Name, Step[] Steps, int Group = -1, int Pending = -1, bool Preview = false, bool Continuous = false, int DwellMs = 250);

    private static T[] Read<T>(string name)
    {
        var json = File.ReadAllBytes(Path.Combine("Shared", "Fixtures", name + ".json"));
        var cases = JsonSerializer.Deserialize<T[]>(json, new JsonSerializerOptions {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase
        });
        if (cases == null || cases.Length == 0) throw new InvalidDataException(name);
        return cases;
    }

    public static void Run()
    {
        int count = 0;
        foreach (var d in Read<Direction>("geometry")) {
            if (Aim.Direction(d.Dx / Size, d.Dy / Size, d.Count, d.Previous, Size) != d.Expected)
                throw new Exception($"geometry: {d}");
            count++;
        }
        foreach (var f in Read<Flick>("flicks")) {
            var x = f.StartX + f.Dx;
            bool inside = x >= 0 && x < 1200 && f.Dy >= -500 && f.Dy < 500;
            double clearance = Math.Min(500, Math.Min(f.StartX, 1200 - f.StartX));
            if (WheelMotion.Flick(f.Ms, f.Dx, f.Dy, Size, WheelMotion.SpanFactor(f.HasGroup), clearance, inside) != f.Expected)
                throw new Exception($"flick: {f}");
            count++;
        }
        foreach (var t in Read<Trace>("gestures").Concat(Read<Trace>("navigation")).Concat(Read<Trace>("turns"))) {
            if (t.Continuous && !RustCore.Enabled) continue;
            var items = Enumerable.Range(0, 4).Select(i =>
                new Sector(i == t.Group ? "group" : i == t.Pending ? "unassigned" : "terminal")).ToList();
            var aim = new Aim(settings: new Settings { continuous = t.Continuous, dwellMs = t.DwellMs });
            if (t.Steps.Length == 0) throw new InvalidDataException(t.Name);
            foreach (var s in t.Steps) {
                aim.Track(items, s.Dx / Size, s.Dy / Size, Math.Sqrt(s.Dx * s.Dx + s.Dy * s.Dy), t.Preview, s.Ms, Size);
                var expected = s.Leaf >= 0 ? items[s.Branch].children[s.Leaf] :
                    s.Root >= 0 && s.Root != t.Pending && s.Root != t.Group ? items[s.Root] : null;
                if (aim.Index != s.Root || aim.Branch != s.Branch || aim.Child != s.Leaf || aim.Selected(items) != expected)
                    throw new Exception($"{t.Name}: {s}, got ({aim.Index}, {aim.Branch}, {aim.Child})");
                count++;
            }
        }
        Console.WriteLine($"Shared gesture replay passed: {count} samples");
    }
}
