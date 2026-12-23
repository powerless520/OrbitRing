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
        Check(Product.ReleaseVersion(new Uri(url + "99.0.0")) > Version.Parse(Product.Version), "new release");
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
        ContextTests();
        Console.WriteLine("OrbitRing Windows core checks passed: " + count);
        return 0;
    }

    private static void ContextTests()
    {
        var model = new Settings();
        var global = model.Active;
        var work = Profile.Default();
        work.name = "工作";
        model.profiles.Add(work);
        model.current = 1;
        Check(model.DefaultProfile == global && model.Active == work, "editing does not switch global layout");
        model.defaultID = null;
        model.rules = null;
        model = Settings.Load(Json.Write(model));
        Check(model.DefaultProfile.id == work.id && model.rules.Count == 0, "upgrade from version 2.0");
        model.defaultID = global.id;
        const string code = @"C:\Tools\Editor.exe", other = @"C:\Elsewhere\Editor.exe";
        Check(model.Resolve(null).id == global.id, "no rules uses default");
        model.Bind(code, work.id);
        Check(model.Resolve(@"c:/TOOLS/editor.exe").id == work.id, "case insensitive full path");
        Check(model.Resolve(other).id == global.id, "same base name is not a match");
        Check(model.Resolve(null) == null, "unresolved target does not bypass exclusions");
        model.Bind(code.ToUpperInvariant(), null);
        Check(model.Resolve(code) == null && model.rules.Count == 1, "disabled rule replaces binding");
        model.Bind(other, work.id);
        model = Settings.Load(Json.Write(model));
        Check(model.Resolve(other).id == work.id && model.Resolve(code) == null, "rules survive restart");
        model.paused = true;
        Check(model.Resolve(other) == null, "pause overrides app binding");
        model.paused = false;
        model.Active.name = "改名测试";
        Check(model.Resolve(other).name == "改名测试", "rename preserves bindings");
        Check(!Encoding.UTF8.GetString(Archive.Export(model.Active)).Contains("Editor.exe"), "rules stay local");
        Check(model.DeleteActive() && model.Resolve(other).id == global.id, "delete removes only linked rules");
        Check(model.Resolve(code) == null && !model.DeleteActive(), "preserve exclusions and default");
        foreach (string bad in new[] {null, "App.exe", @"\\host\share\App.exe", "C:/../test.exe",
                                       "C:/tools/test.exe -s", "C:/Tools/file.txt", "C:/file.exe:foo.exe"})
            Invalid(() => model.Bind(bad, null));
        Invalid(() => model.Bind(code, "no-such-profile"));

        const string exe = @"C:\Demo Browser\browser.exe";
        var installed = new[] { new Browser(exe, "Demo Browser") };
        Check(Browser.Resolve(installed, null) == null, "default browser follows OS");
        Check(Browser.Resolve(installed, exe.ToUpperInvariant()).Name == "Demo Browser", "explicit browser");
        bool blocked = false;
        try { Browser.Resolve(installed, other); } catch (InvalidOperationException) { blocked = true; }
        Check(blocked, "missing browser cannot fall back silently");
        var browser = new Sector("browser", "浏览器");
        browser.ChooseBrowser(exe, installed[0].Name, null);
        Check(browser.Label == "Demo Browser" && browser.InvalidReason == null, "automatic caption");
        var web = browser.ChangeType("website");
        web.target = "https://example.org/path?q=C++&x=1#fragment";
        web.name = "测试站点";
        web.ChooseBrowser(exe, "Demo Browser", null);
        Check(web.browserID == exe && web.name == "测试站点", "target and label remain independent");
        Check(web.ChangeType("folder").browserID == null, "clear browser override on change of action");
        Check(Browser.WebArgument(web.target) == "\"" + web.target + "\"", "URL is a single argument");
        Invalid(() => Browser.WebArgument("file:///C:/bad.exe"));
        var nested = Profile.Default();
        nested.actions[2] = new Sector("group");
        nested.actions[2].children[1] = web;
        byte[] bytes = Archive.Export(nested);
        Check(!Encoding.UTF8.GetString(bytes).Contains("browser.exe"), "executable never enters shared data");
        var imported = Archive.Import(bytes);
        Sector parent; int index;
        Check(imported.PendingCount == 1 && imported.LocatePending(out parent, out index) == true,
              "pending items counted");
        imported.LocatePending(out parent, out index);
        Check(parent == imported.actions[2] && index == 1, "locate unresolved submenu item");
        var fixedItem = parent.children[index].ChangeType("website");
        Check(fixedItem.name == "测试站点" && fixedItem.browserID == null && fixedItem.target == "", "safe rebinding");
        var unresolved = parent.children[index];
        imported.actions[0] = new Sector("unassigned", "待配置");
        Check(imported.LocatePending(out parent, out index, unresolved) && parent == null && index == 0, "wrap to root");
        Check(imported.actions[0].ChangeType("folder").Label == Sector.Titles["folder"], "remove placeholder label");
        Check(imported.LocatePending(out parent, out index, imported.actions[0]) && index == 1 && parent != null, "cycle to child");
    }
}
