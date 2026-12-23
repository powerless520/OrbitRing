using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using OrbitRing;

internal static class Tests
{
    private static int count;
    private static void Check(bool condition, string reason)
    {
        if (!condition) throw new Exception(reason);
        count++;
    }
    private static void Invalid(Action task)
    {
        try { task(); } catch (InvalidDataException) { count++; return; }
        throw new Exception("Invalid input was accepted");
    }
    public static int Main(string[] args)
    {
        var url = Product.Releases + "tag/v";
        Check(Product.ReleaseVersion(new Uri(url + "2.0.0")).Equals(new Version(2,0,0)), "valid release");
        Check(Product.ReleaseVersion(new Uri(url + "2.0.1")) > Version.Parse(Product.Version), "new release");
        foreach (string input in new[] { url+"1.2",url+"3.0.1-beta",url+"2.1.2?param=x", "https://example.org/tag/v9.0.0" })
            Check(Product.ReleaseVersion(new Uri(input)) == null, "reject unexpected release " + input);
        var defaults = new Settings();
        var decoded = Settings.Load(Json.Write(defaults));
        Check(decoded.Active.actions.Count == 6 && decoded.delay == 220, "default settings");
        for (var n=3; n<=8; n++) for(int i=0;i<n;i++) {
            double angle = Math.PI*2*i/n - Math.PI/2;
            Check(Aim.Direction(Math.Cos(angle), Math.Sin(angle),n) == i, "sector axis");
        }
        var items = defaults.Active.actions;
        var aim = new Aim();
        aim.Track(items, 0, -0.04, 20, false, 0);
        Check(aim.Selected(items) == null, "dead zone");
        aim.Track(items, 0, -0.7, 300, true, 10);
        Check(aim.Selected(items) == null, "screen edge guard");
        aim.Track(items, 0, -0.7, 300, false, 20);
        Check(aim.Selected(items).kind == "screenshot", "unbounded flick");
        items[0] = new Sector("group");
        aim = new Aim();
        aim.Track(items, 0, -0.34, 100, false, 0);
        aim.Track(items, 0, -0.34, 100, false, 249);
        Check(aim.Branch == -1, "no early submenu");
        aim.Track(items, 0, -0.34, 100, false, 250);
        Check(aim.Branch == 0 && aim.Selected(items) == null, "submenu");
        aim.Track(items, 0.61, 0, 160, false, 260);
        Check(aim.Selected(items).target == "~/Desktop", "child direction");
        aim.Track(items, 0, 0, 0, false, 270);
        Check(aim.Selected(items) == null, "cancel");
        var profile = Archive.Import(File.ReadAllBytes(args.Length > 1 ? args[1] : "Shared/Example.orbitring.json"));
        Check(profile.actions[4].children[3].placement=="left" && profile.actions[4].children[2].kind=="unassigned", "fixture");
        Check(profile.actions[1].target == "~/Downloads" && profile.actions[0].kind == "screenshot", "paths");
        var converted = Archive.Export(profile);
        if (args.Length > 0) File.WriteAllBytes(args[0], converted);
        var twice = Archive.Import(converted);
        Check(twice.id != profile.id && twice.All.Select(a => a.kind).SequenceEqual(profile.All.Select(a => a.kind)), "round trip");
        profile.actions[2] = new Sector("application","Local", @"C:\Tools\Sample.exe");
        profile.actions[3] = new Sector("folder","Private","/Users/demo/private");
        var fromMac = new Archive { platform = null, version = 6, profile = profile };
        var migrated = Archive.Import(Json.Write(fromMac));
        Check(migrated.actions[2].kind=="unassigned" && migrated.actions[2].target=="", "no foreign EXE");
        Check(migrated.actions[3].kind=="unassigned" && migrated.actions[3].target=="", "no foreign directory");
        profile.actions[3] = new Sector("keyPress", "Copy");
        Check(Archive.Import(Json.Write(fromMac)).actions[3].kind == "unassigned", "mac shortcuts disabled");
        var test = Profile.Default();
        test.actions[0] = new Sector("application","Local", @"C:\Tools\Sample.exe");
        Check(!Encoding.UTF8.GetString(Archive.Export(test)).Contains("Sample.exe"), "path omitted on export");
        test.actions[2] = new Sector("website", "Bad", "file:///etc/passwd");
        Invalid(() => Archive.Export(test));
        test.actions.RemoveRange(0, 4);
        Invalid(() => Archive.Export(test));
        Invalid(() => Archive.Import(new byte[524289]));
        foreach (var link in new[] {"file:///demo.exe", "javascript:test", "https://x:y@example.org", "http://", "abc"})
            Check(!Sector.ValidWeb(link), "unsafe link");
        Check(Sector.ValidWeb("https://example.org/?a=2&b=3"), "web");
        Console.WriteLine("OrbitRing Windows core checks passed: " + count);
        return 0;
    }
}
