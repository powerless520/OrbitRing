using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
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
    private static void CheckDesktopSession()
    {
        foreach (bool lockFirst in new[] { true, false }) {
            var session = new DesktopSession();
            var original = session.Token;
            int cancelled = 0;
            using (original.Register(() => cancelled++)) {
                Check(session.Update(lockFirst, !lockFirst) && session.Suspended &&
                      original.IsCancellationRequested, "first interruption cancels the capture");
                Check(!session.Update(true, true) && !session.Update(true, true) && cancelled == 1,
                      "overlapping or duplicate interruptions do not cancel twice");
                Check(!session.Update(!lockFirst, lockFirst) && session.Token.IsCancellationRequested,
                      "first resume cannot reactivate a locked or sleeping desktop");
                Check(session.Update(false, false) && !session.Suspended && !session.Token.IsCancellationRequested,
                      "last resume opens a fresh session");
                var fresh = session.Token;
                Check(!session.Update(false, false) && session.Token == fresh && fresh != original &&
                      original.IsCancellationRequested, "late completion stays cancelled across wake");
                session.Update(true, false);
                Check(fresh.IsCancellationRequested && cancelled == 1, "subsequent lock cancels only the new session");
            }
        }
    }

    private static void CheckScreenshotClipboard()
    {
        int writes = 0;
        void Write() => writes++;
        Check(ScreenshotClipboard.TryCopy(8, 8, Write) == ScreenshotClipboard.Result.Copied && writes == 1,
            "unchanged clipboard accepts one screenshot");
        Check(ScreenshotClipboard.TryCopy(8, 9, Write) == ScreenshotClipboard.Result.Changed && writes == 1,
            "a newer copy wins over an earlier capture");
        Check(ScreenshotClipboard.TryCopy(uint.MaxValue, 1, Write) == ScreenshotClipboard.Result.Changed && writes == 1,
            "sequence number wrap must not overwrite newer content");
        foreach (var pair in new[] { (0u, 0u), (0u, 2u), (42u, 0u) })
            Check(ScreenshotClipboard.TryCopy(pair.Item1, pair.Item2, Write) == ScreenshotClipboard.Result.Unavailable &&
                writes == 1, "unknown clipboard state requires an explicit copy");
        Check(ScreenshotClipboard.TryCopy(7, 7, () => {
            writes++;
            throw new System.Runtime.InteropServices.COMException("busy");
        }) == ScreenshotClipboard.Result.Unavailable && writes == 2, "a busy clipboard is not retried automatically");
    }

    private static void CheckDirectionReview()
    {
        var five = new Profile("旧", Enumerable.Range(0, 5).Select(i => new Sector("folder", "目录" + i, @"C:\" + i)).ToList());
        var eight = new Profile("新", Enumerable.Range(0, 8).Select(i => new Sector("folder", "新" + i, @"C:\" + i)).ToList());
        eight.actions[0].name = "同一目录";
        eight.actions[2].name = "目录1";
        eight.actions[3] = new Sector("unassigned");
        eight.actions[5] = new Sector("browser");
        var review = DirectionReview.Compare(five, eight).ToList();
        var comparison = review.Select(row => row.Text).ToList();
        Check(review.Count(r => r.Target != null) == 3 && review[1].Matches(eight.actions[2].Snapshot()) &&
            !review[1].Matches(eight.actions[1]), "only changed, selectable destinations are practiced");
        Check(comparison.Count == 5 && comparison[0].Contains("仅外观") && comparison[1].Contains("目标改变") &&
            comparison[1].Contains(@"C:\2") && comparison[2].Contains("待配置") &&
            comparison[3].Contains("动作改变") && comparison[4].Contains("新6"), "compare real bearings, not indices");
        var child = new Sector("browser", "浏览器");
        five.actions[0] = new Sector("group") { children = new List<Sector> { child } };
        eight.actions[0] = five.actions[0].Duplicate();
        eight.actions[0].children[0].name = "网页";
        Check(DirectionReview.Compare(five, eight).First().Text.Contains("仅外观"), "child rename is appearance only");
        eight.actions[0].children[0].kind = "terminal";
        var group = DirectionReview.Compare(five, eight).First();
        Check(group.Text.Contains("二级有变化") && group.Matches(eight.actions[0].children[0]), "nested change and practice");
        Check(!DirectionReview.Compare(five, five).Any() && !DirectionReview.Compare(null, five).Any(),
            "no direction modal for same or disabled layout");
    }

    private static void CheckProjectWheel()
    {
        var rows = Json.Read<string[][]>(File.ReadAllBytes("Shared/Fixtures/ProjectWheel.json"), 8192);
        string dir = Path.Combine(Path.GetTempPath(), "OrbitRing-wheel-" + Guid.NewGuid().ToString("N"));
        try {
            var settings = new Settings { terminalPath = @"C:\Tools\Terminal.exe" };
            foreach (string folder in new[] { "demo-a", "demo-b" }) {
                var draft = WorkflowDraft.Workspace(Path.Combine(dir, folder), @"C:\Apps\Code.exe");
                var entry = new InstalledPlugin { manifest = draft.File, project = draft.Project, bindings = draft.Bindings, enabled = true };
                settings.plugins.Add(entry);
            }
            var options = ProjectWheel.Choices(settings.plugins).ToList();
            Check(options.Count == 2, "one option per workspace, no isolated actions");
            var selection = new ProjectWheelSelection(dir);
            Check(selection.Arm(settings, null) == null, "normal wheel by default");
            selection.Select(options[0]);
            selection.Save(options[0], "https://example.org/a");
            var a = selection.Arm(settings, null);
            Check(a.Profile.actions[1].target == "https://example.org/a", "project-specific address");
            selection.Select(options[1]);
            Check(!selection.Valid(a, settings, null), "mid-gesture switch cancels previous target");
            var b = selection.Arm(settings, null);
            Check(b.Profile.actions[1].kind == "unassigned" && b.Profile.actions[1].target == "", "missing docs stay empty");
            selection.Save(options[1], "https://example.org/b");
            Check(!selection.Valid(b, settings, null), "stale doc cannot execute");
            var shot = selection.Arm(settings, null);
            var items = shot.Profile.actions;
            Check(selection.Valid(shot, settings, null) && items.Count == rows.Length, "valid project selection");
            for (int i = 0; i < rows.Length; ++i) {
                var angle = Math.PI * 2 * i / rows.Length - Math.PI / 2;
                var aim = new Aim();
                aim.Track(items, .33 * Math.Cos(angle), .33 * Math.Sin(angle), 110, false, 0);
                Check(aim.Selected(items) == items[i] && items[i].kind == rows[i][0] && items[i].Label == rows[i][1],
                    "consistent direction " + i);
            }
            Check(items[0].target == settings.plugins[1].project && items[0].terminalOverride == settings.terminalPath &&
                items[3].target == items[0].target && items[2].target == options[1].Link.reference &&
                items[4].target == options[1].Link.editor, "targets follow B");
            Check(!Encoding.UTF8.GetString(Json.Write(settings)).Contains("example.org"), "documents remain separate");
            const string app = @"C:\Apps\Other.exe";
            settings.Bind(app, settings.DefaultProfile.id);
            Check(selection.Arm(settings, app) == null, "keep per-app wheel");
            settings.Bind(app, null);
            Check(selection.Arm(settings, app) == null && !selection.Valid(shot, settings, app), "respect disabled app");
            selection.Save(options[1], "");
            var restored = new ProjectWheelSelection(dir);
            Check(restored.Selected == null && restored.Address(options[1]) == "" &&
                restored.Address(options[0]) == "https://example.org/a", "restart restores links but not selection");
            foreach (var value in new[] { "file:///tmp", "https://me:pw@example.org", "https://example.org/a b" })
                Invalid(() => selection.Save(options[1], value));
            settings.plugins[0].enabled = false;
            settings.plugins[1].project = "elsewhere";
            Check(ProjectWheel.Choices(settings.plugins).Count() == 1 && !options[1].Current(settings), "changed projects expire");
        } finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static void CheckLocalTools()
    {
        foreach (var row in Json.Read<string[][]>(File.ReadAllBytes("Shared/Fixtures/LocalDrafts.json"), 8192)) {
            if (row[1] == "") Invalid(() => SceneTools.Draft(row[0]));
            else {
                var recipe = SceneTools.Draft(row[0]);
                Check(string.Join(",", recipe.steps.Select(s => s.kind + "=" + s.value)) == row[1] && recipe.text == "", "Draft");
            }
        }
        var examples = SceneTools.Examples().ToList();
        Check(examples.Count == 10, "Template count");
        foreach (var example in SceneRecipe.Templates().Concat(examples))
            Check(SceneTools.Guidance(example).Contains("不会执行") && SceneRecipe.Parse(example.Export()).name == example.name, "Template");
        for (int n = 3; n <= 8; n++) for (int i = 0; i < n; i++) {
            double angle = i * 2 * Math.PI / n, edge = angle + Math.PI / n;
            Check(Math.Abs(GesturePractice.Margin(Math.Sin(angle), -Math.Cos(angle), n) - 180d/n) < .00001, "Center");
            Check(GesturePractice.Margin(Math.Sin(edge), -Math.Cos(edge), n) < .00001, "Boundary");
        }
        Check(!GesturePractice.Blocks(0, 0) && !GesturePractice.Blocks(99, 0), "Disabled boundary");
        var timing = new GestureTiming();
        timing.Add(0, 10);
        Check(timing.Summary == "", "Timing off by default");
        timing.Enabled = true;
        for (int i = 1; i <= 300; i++) timing.Add(0, i);
        Check(timing.Summary.Contains("256 次 · P50 172.00 / P95 288.00"), "Timing percentiles");
        timing.Clear();
        Check(timing.Summary == "", "Clear timing");
        double now = 0;
        int reads = 0;
        timing = new GestureTiming(() => { reads++; return now; });
        timing.Arm();
        timing.Trigger(false);
        timing.Rendered();
        Check(reads == 0, "disabled diagnostics never read the clock");
        timing.Enabled = true;
        foreach (int hold in new[] { 260, 240 }) {
            double start = now;
            timing.Arm();
            now = start + hold;
            timing.Trigger(false);
            now = start + 270;
            timing.Rendered();
            now += 120;
            timing.Rendered();
        }
        timing.Arm();
        now += 60;
        timing.Trigger(true);
        timing.Rendered();
        Check(timing.Summary.Contains("按下至触发 · 3 次") &&
            timing.Summary.Contains("触发至内容呈现 · 2 次 · P50 10.00 / P95 30.00") &&
            timing.Summary.Contains("唤起总耗时（含长按） · 2 次 · P50 270.00 / P95 270.00"),
            "pair each visible press with first render, excluding direct flicks and repeated notifications");
        timing.Arm();
        timing.Trigger(false);
        timing.Clear();
        timing.Rendered();
        Check(timing.Summary == "", "a late render cannot undo clear");
        timing.Arm();
        timing.Enabled = false;
        timing.Enabled = true;
        timing.Trigger(false);
        timing.Rendered();
        Check(timing.Summary == "", "toggling timing drops pending attempts");
        var practice = new GesturePractice();
        practice.Record(true, 3); practice.Record(false, 1); practice.Record(false, 5);
        Check(practice.Saved.SequenceEqual(new[] {0,1,1,2}) && practice.Lost.SequenceEqual(new[] {0,0,1,1}), "Guard comparison");
        var target = new Settings { boundaryDegrees = 4 };
        var before = Json.Write(target);
        Check(Settings.Load(before).boundaryDegrees == 4, "Boundary setting");
        var file = WorkflowDraft.Workspace("演示", @"C:\secret-app.exe").File;
        var plugin = new InstalledPlugin { manifest = file, enabled = true, project = @"C:\secret-path\演示",
            bindings = { ["editor"] = @"C:\secret-app.exe" } };
        var profile = new Profile("项目", file.commands.Select(c => new Sector("plugin", c.name, file.id + "/" + c.id)).ToList());
        var data = ScenePack.Export(profile, new Settings { plugins = { plugin } });
        Check(!Encoding.UTF8.GetString(data).Contains("secret-") && !Encoding.UTF8.GetString(data).Contains(file.id), "Private project");
        ScenePack.Draft Verify(byte[] bytes)
        {
            var draft = ScenePack.Preview(bytes, target);
            var entry = draft.Workflows.Single();
            Check(!entry.enabled && entry.project == null && entry.bindings.Count == 0, "Disabled and detached");
            Check(entry.manifest.commands.SelectMany(c => c.steps).Select(s => s.kind).SequenceEqual(
                new[] { "projectApp", "projectTerminal", "projectApp", "projectTerminal" }), "Project steps");
            Check(draft.Wheel.actions.Select(i => i.target).SequenceEqual(entry.manifest.commands.Select(c => entry.manifest.id + "/" + c.id)), "Routes");
            var history = new ImportHistory(target, _ => {});
            history.CommitPack(draft, false);
            Check(target.plugins.Single() == entry && history.CanUndo, "Project commit");
            history.Undo();
            Check(before.SequenceEqual(Json.Write(target)), "Project undo");
            return draft;
        }
        Verify(data);
        var pack = Json.Read<ScenePack>(data, ScenePack.Limit);
        pack.projects[0].steps.Add(new PluginStep { kind = "script", value = "unsafe" });
        Invalid(() => ScenePack.Preview(Json.Write(pack), target));
        string dir = Environment.GetEnvironmentVariable("ORBITRING_PACK_TEST_DIR");
        if (!string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, "project-mac.json"))) {
            var mac = Verify(File.ReadAllBytes(Path.Combine(dir, "project-mac.json")));
            mac.Workflows.Single().enabled = true;
            File.WriteAllBytes(Path.Combine(dir, "project-win.json"), ScenePack.Export(mac.Wheel, new Settings { plugins = mac.Workflows }));
            Console.WriteLine("Validated project-mac.json and re-exported project-win.json");
        }
    }

    private static void CheckScenePack()
    {
        var scene = new Scene {
            recipe = new SceneRecipe { name = "开发 🛠️", text = "secret-template", steps = new List<PluginStep> {
                new PluginStep { kind = "application", value = "editor" },
                new PluginStep { kind = "website", value = "https://example.org/" }
            } },
            bindings = { ["editor"] = @"C:\secret-app.exe" }
        };
        var model = new Settings { scenes = { scene } };
        model.look.tint = "blue";
        var child = new Sector("scene", "启动", scene.id);
        model.Active.actions = new List<Sector> {
            new Sector("scene", "工程 👩‍💻", scene.id),
            new Sector("group", "工具") { primaryId = child.id, children = new List<Sector> {
                new Sector("terminal", "终端"), child, new Sector("browser", "浏览器")
            } },
            new Sector("website", "隐私", "https://example.org/?secret-token"),
            new Sector("folder", "目录", @"C:\secret-path"),
            new Sector("browser", "网页")
        };
        var bytes = ScenePack.Export(model.Active, model);
        string json = Encoding.UTF8.GetString(bytes);
        Check(!json.Contains("secret-") && !json.Contains(scene.id), "Private pack data");
        void Verify(ScenePack.Draft draft)
        {
            var saved = draft.Scenes.Single();
            Check(saved.bindings.Count == 0 && saved.recipe.text == "" && saved.recipe.Slots.SequenceEqual(new[] { "editor" }) &&
                saved.recipe.steps.Select(s => s.value).SequenceEqual(new[] { "editor", "https://example.org/" }), "Recipe order");
            var items = draft.Wheel.actions;
            Check(items.Select(s => s.kind).SequenceEqual(new[] { "scene", "group", "unassigned", "unassigned", "browser" }),
                "Pack directions");
            Check(items[0].name == "工程 👩‍💻" && items[0].target == saved.id && items[1].Primary?.target == saved.id &&
                items[1].children.Select(c => c.name).SequenceEqual(new[] { "终端", "启动", "浏览器" }), "Nested primary");
            Check(draft.Theme.tint == "blue", "Portable theme");
        }
        var plugin = new InstalledPlugin { manifest = new Plugin { id = "org.work", commands = new List<PluginCommand> {
            new PluginCommand { id = "open", name = "查资料", steps = new List<PluginStep> { new PluginStep { kind = "browser", value = "" } } },
            new PluginCommand { id = "local", name = "脚本", steps = new List<PluginStep> { new PluginStep { kind = "script", value = "secret-body" } } },
            new PluginCommand { id = "private", name = "内网", steps = new List<PluginStep> { new PluginStep { kind = "website", value = "https://example.org/#secret" } } }
        } } };
        string id = Guid.NewGuid().ToString();
        var workflow = new Profile("办公", new List<Sector> {
            new Sector("plugin", "资料", "org.work/open"), new Sector("plugin", "本机", "org.work/local"),
            new Sector("plugin", "内网", "org.work/private"), new Sector(LocalScript.Reference, "脚本", id)
        });
        foreach (bool enabled in new[] { false, true }) {
            plugin.enabled = enabled;
            var exported = ScenePack.Export(workflow, new Settings { plugins = { plugin } });
            var text = Encoding.UTF8.GetString(exported);
            Check(!text.Contains("secret") && !text.Contains("org.work") && !text.Contains(id), "Local command leaked");
            var preview = ScenePack.Preview(exported, new Settings());
            Check(preview.Wheel.PendingCount == (enabled ? 3 : 4) &&
                preview.Scenes.SingleOrDefault()?.recipe.name == (enabled ? "查资料" : null), "Portable command conversion");
        }
        var copy = ScenePack.Preview(bytes, model);
        Verify(copy);
        Check(copy.Wheel.name != model.Active.name && copy.Wheel.id != model.Active.id &&
              copy.Scenes.Single().recipe.name != scene.recipe.name, "Scene pack copy");
        void Reject(Action<ScenePack> change)
        {
            var pack = Json.Read<ScenePack>(bytes, ScenePack.Limit);
            change(pack);
            Invalid(() => ScenePack.Preview(Json.Write(pack), model));
        }
        Reject(p => p.minReader = 2);
        Reject(p => p.roles[0][0] = "other");
        Reject(p => p.routes[1][2] = 4);
        Reject(p => p.primary[1] = 3);
        Reject(p => p.routes[4][0] = 0);
        Invalid(() => ScenePack.Preview(new byte[ScenePack.Limit + 1], model));
        var target = new Settings();
        var before = Json.Write(target);
        var draft = ScenePack.Preview(bytes, target);
        var history = new ImportHistory(target, _ => {});
        Invalid(() => new ImportHistory(target, _ => throw new InvalidDataException()).CommitPack(draft, true));
        Check(before.SequenceEqual(Json.Write(target)), "Persistence failure mutated settings");
        foreach (bool apply in new[] { false, true }) {
            history.CommitPack(draft, apply);
            Check(target.Active == draft.Wheel && target.DefaultProfile != draft.Wheel && target.scenes.Count == 1 &&
                (target.look.tint == "blue") == apply && history.CanUndo, "Pack import");
            Invalid(() => history.CommitPack(draft, apply));
            history.Undo();
            Check(before.SequenceEqual(Json.Write(target)), "Undo pack");
        }
        string dir = Environment.GetEnvironmentVariable("ORBITRING_PACK_TEST_DIR");
        if (!string.IsNullOrEmpty(dir)) {
            File.WriteAllBytes(Path.Combine(dir, "win-origin.json"), bytes);
            var file = Path.Combine(dir, "mac.json");
            if (File.Exists(file)) {
                var mac = ScenePack.Preview(File.ReadAllBytes(file), target);
                Verify(mac);
                var restored = new Settings { scenes = mac.Scenes, look = mac.Theme };
                File.WriteAllBytes(Path.Combine(dir, "windows.json"), ScenePack.Export(mac.Wheel, restored));
                Console.WriteLine("Validated mac.json and re-exported windows.json");
            }
        }
    }

    private static void CheckProjectWindows()
    {
        CheckProjectWheel();
        var rows = Json.Read<string[][]>(File.ReadAllBytes("Shared/Fixtures/ProjectWindows.json"), 8192);
        string id = Guid.NewGuid().ToString();
        var items = new List<Sector>();
        foreach (var command in ProjectCommand.All) {
            foreach (var row in rows) {
                var state = Enum.Parse<ProjectCommand.State>(row[0]);
                Check(command.Decide(state).ToString() == row[command.Fill ? 2 : 1], command.Key + row[0]);
            }
            string target = command.Target(id);
            Check(ProjectCommand.Parse(target, out var decoded) == command && decoded == id, "project action id");
            var item = new Sector("layoutRef", command.Title, target);
            Check(item.InvalidReason == null, "valid session action");
            items.Add(item);
        }
        Check(ProjectCommand.Observed(true, true, false) == ProjectCommand.State.ready, "bound identity");
        Check(ProjectCommand.Observed(true, false, true) == ProjectCommand.State.uncertain, "title or identity changed");
        Check(ProjectCommand.Observed(false, false, false) == ProjectCommand.State.uncertain, "unknown replacement");
        Check(ProjectCommand.Observed(false, false, true) == ProjectCommand.State.closed, "confirmed missing");
        foreach (var bad in new[] { "backEditor", "fillTerminal:invalid", "launch:" + id, items[0].target + ":x" })
            Check(new Sector("layoutRef", "", bad).InvalidReason != null, "bad project action rejected");
        var profile = new Profile("项目窗口", items);
        var local = Json.Read<Profile>(Json.Write(profile), Settings.MaxBytes);
        Check(local.actions.Select(a => a.target).SequenceEqual(items.Select(a => a.target)), "local references survive");
        var data = Archive.Export(profile);
        Check(!Encoding.UTF8.GetString(data).Contains(id) && Archive.Import(data).actions.All(a => a.kind == "unassigned"),
            "session references removed from export");
    }

    private static void CheckWindowsParity()
    {
        Check(CaptureGeometry.Region(25, 10, 125, 70, 1280, 720, 1920, 1080).SequenceEqual(new[] { 37, 15, 151, 90 }),
            "frozen selection at 150% DPI");
        Check(CaptureGeometry.Region(-8, 10, 120, 150, 100, 100, 200, 200).SequenceEqual(new[] { 0, 20, 200, 180 }),
            "capture clips to starting display");
        Check(CaptureGeometry.Region(0, 0, 1, 2, 100, 100, 200, 200) == null, "tiny selection is cancelled");
        var legacy = Json.Read<ToolOptions>(Encoding.UTF8.GetBytes("{}"), Settings.MaxBytes);
        legacy.Normalize();
        Check(!legacy.captureSingle && !legacy.captureCursor && legacy.captureDelay == 0 && legacy.captureKey == null,
            "legacy capture defaults");
        legacy.captureDelay = 5; legacy.captureKey = "^+s"; legacy.captureSingle = true; legacy.captureCursor = true;
        var capturePrefs = Json.Read<ToolOptions>(Json.Write(legacy.Snapshot()), Settings.MaxBytes);
        capturePrefs.Normalize();
        Check(capturePrefs.captureSingle && capturePrefs.captureCursor && capturePrefs.captureDelay == 5 && capturePrefs.captureKey == "^+s", "local capture preferences");
        capturePrefs.captureDelay = -1; capturePrefs.captureKey = "s"; capturePrefs.Normalize();
        Check(capturePrefs.captureDelay == 0 && capturePrefs.captureKey == null, "invalid screenshot settings");
        var options = new ToolOptions { previewSeconds = 0 };
        options.Normalize();
        Check(options.previewSeconds == 8 && !options.textSelection, "legacy tool defaults");
        foreach (int seconds in new[] { 4, 8, 15, 30 }) {
            options.previewSeconds = seconds; options.Normalize();
            Check(options.Snapshot().previewSeconds == seconds, "preview duration");
        }
        foreach (var query in new[] { "Git Bash", "Windows Terminal", "PowerShell", "Ghostty" })
            Check(PreferenceIndex.Find(query).Single() == "文件与资源管理器", "terminal preference search");
        Check(PreferenceIndex.Find("JSON").Single() == "划词工具", "text preferences");

        var clips = new[] { new SearchEntry("clips", "pin-A", "", null), new SearchEntry("clips", "A", "", null) };
        Check(SearchEntry.Results(clips, "clips", "A").First() == clips[0], "preserve pin order when filtering clips");

        var slot = new LayoutSlot { path = @"C:\Test\Editor.exe" };
        var area = new System.Drawing.Rectangle(0, 0, 2880, 1704);
        var frame = new System.Drawing.Rectangle(220, 440, 1116, 836);
        slot.Record(frame, area, "A");
        var saved = Json.Read<LayoutSlot>(Json.Write(slot), 4096);
        Check(saved.Target(area) == frame, "exact desktop pixels");
        Check(saved.Target(new System.Drawing.Rectangle(-1440, 20, 1440, 852)) ==
              new System.Drawing.Rectangle(-1330, 240, 558, 418), "recorded edges across screens");
        saved.recordedEdges = null;
        Check(saved.Target(area) == new System.Drawing.Rectangle(230, 443, 1095, 835), "legacy percentages");

        var shortcut = new Sector("shortcut", "", "^f");
        Check(shortcut.Label == "Ctrl + F" && shortcut.InvalidReason == null, "recorded shortcut");
        foreach (var value in new[] { "f", "^", "^f{ENTER}", "^f\n", "^%+ff", null })
            Check(!Chord.Valid(value), "reject unsafe chord");
        var id = Guid.NewGuid().ToString("N");
        var root = new Sector("browser") { customIconId = id, iconMode = "custom" };
        var profile = new Profile("测试", new List<Sector> { shortcut, root, WheelMenus.Tool("textTools") });
        Check(WheelMenus.Present(profile.actions, options, false)[1].customIconId == id, "fan icon");
        var portable = Archive.Export(profile);
        var json = Encoding.UTF8.GetString(portable);
        var imported = Archive.Import(portable);
        Check(!json.Contains(id) && !json.Contains("^f") && !json.Contains("iconMode") &&
            imported.actions[0].kind == "unassigned" && imported.actions[1].customIconId == null &&
            imported.actions[2].kind == "unassigned" && root.customIconId == id, "local actions and icons stay private");

        string raw = "{\"x\":12345678901234567890,\"x\":\"a b\\u0020\",\"v\":[-0.10e+2,true,false,null,{}]}";
        var pretty = TextOperations.Convert(raw, TextOperation.Json);
        Check(pretty.Contains("\n  \"x\": ") && TextOperations.Convert(pretty, TextOperation.Json, 1) == raw, "preserve JSON tokens");
        foreach (var bad in new[] { "[,]", "01", "[1,]", "{\"a\":}", "{a:1}", "\"\\z\"", "true false", new string('[', 65) + new string(']', 65) })
            Invalid(() => TextOperations.Convert(bad, TextOperation.Json));
        Check(TextOperations.Convert("Ab 中", TextOperation.Upper) == "AB 中" && TextOperations.Convert("Ab 中", TextOperation.Lower) == "ab 中", "case conversion");
        Check(TextOperations.Milliseconds("-0.125", EpochUnit.Auto) == -125 &&
            TextOperations.Milliseconds("1700000000", EpochUnit.Auto) == 1700000000000 &&
            TextOperations.Milliseconds("1700000000000", EpochUnit.Auto) == 1700000000000 &&
            TextOperations.Milliseconds("1", EpochUnit.Milliseconds) == 1 &&
            TextOperations.Milliseconds("1970-01-01T08:00:00.025+08:00", EpochUnit.Auto) == 25 &&
            TextOperations.Milliseconds("1970-01-01T00:00:00Z", EpochUnit.Auto) == 0, "epoch conversion");
        foreach (var bad in new[] { "2025-02-29 00:00:00", "0.0001", "999999999999999999", "2025-02-30T00:00:00Z" })
            Invalid(() => TextOperations.Milliseconds(bad, EpochUnit.Auto));
        Invalid(() => TextOperations.Milliseconds("0.1", EpochUnit.Milliseconds));
        Check(TextOperations.Link("a+b &c", TextOperation.Search, 1) == "https://www.bing.com/search?q=a%2Bb%20%26c" &&
            TextOperations.Link("abc", TextOperation.Translate, 2).EndsWith("&tl=ja&text=abc"), "preview encoded destinations");
        Invalid(() => TextOperations.Link(new string('中', 1000), TextOperation.Search, 0));
        Invalid(() => TextOperations.Convert(new string('中', 22000), TextOperation.Lower));
    }

    private static void CheckLayoutGroups()
    {
        CheckProjectWindows();
        CheckScenePack();
        CheckLocalTools();
        Console.WriteLine($"Shared preflight enabled: {RustCore.SupportsPlan}, search: {RustCore.SupportsSearch}, automation: {RustCore.SupportsAutomation}");
        void CheckProbe(string key, bool enabled)
        {
            var expected = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_" + key) ??
                Environment.GetEnvironmentVariable("ORBITRING_EXPECT_ENGINE");
            if (!string.IsNullOrEmpty(expected)) Check(enabled == (expected == "rust"), "engine for " + key);
        }
        CheckProbe("PLAN", RustCore.SupportsPlan);
        CheckProbe("SEARCH", RustCore.SupportsSearch);
        CheckProbe("AUTOMATION", RustCore.SupportsAutomation);
        Check(SceneCheck.Order(new[] {0,-2,500,0}).SequenceEqual(new[] {1,3,4}), "Preflight order");
        Check(SceneCheck.Order(new[] {-1,0,-2,-1}).SequenceEqual(new[] {-1,-4}), "Preflight issues");
        Invalid(() => SceneCheck.Order(new[] {-2}));
        Invalid(() => SceneCheck.Order(new[] {30001}));
        var titles = Json.Read<string[][]>(File.ReadAllBytes("Shared/Fixtures/LayoutTitles.json"), 8192);
        foreach (var row in titles) Check(LayoutTitle.Matches(row[0], row[1]) == (row[2] == "1"), "layout title " + row[0]);
        Check(LayoutTitle.Matches("任意窗口", null), "unfiltered window");
        var draft = WorkflowDraft.Workspace("/tmp/demo-b", @"C:\Apps\Code.exe");
        var link = LayoutWorkspace.From(draft);
        var linked = new LayoutGroup { name = "开发", workspace = link, slots = new List<LayoutSlot> {
            new LayoutSlot { path = link.editor, titleRule = link.ProjectName }
        } };
        linked.Validate();
        Check(link.Same(linked.Copy().workspace) && linked.Copy().slots[0].titleRule == "demo-b", "workspace persistence");
        linked.slots[0].titleRule = null;
        Invalid(() => linked.Validate());
        linked.slots[0].titleRule = " ";
        Invalid(() => linked.Validate());
        draft.Select(1);
        Check(!link.Same(LayoutWorkspace.From(draft)), "single action must not trigger layout");
        draft.Select(0);
        draft.Project = "/tmp/demo-a";
        Check(!link.Same(LayoutWorkspace.From(draft)), "workspace directory changed");
        draft.Project = link.directory;
        draft.Bindings["editor"] = @"C:\Apps\Cursor.exe";
        Check(!link.Same(LayoutWorkspace.From(draft)), "workspace editor changed");
        var rows = Json.Read<int[][]>(File.ReadAllBytes("Shared/Fixtures/LayoutRegions.json"), 8192);
        var slot = new LayoutSlot { path = @"C:\Apps\Editor.exe", screen = "A" };
        foreach (var row in rows) {
            var area = new System.Drawing.Rectangle(row[0], row[1], row[2], row[3]);
            var frame = new System.Drawing.Rectangle(row[8], row[9], row[10], row[11]);
            slot.Record(frame, area, "A");
            Check(slot.Valid && slot.x == row[4] && slot.y == row[5] && slot.width == row[6] && slot.height == row[7],
                "layout capture percentages");
            Check(slot.Target(area) == frame, "layout custom screen coordinates");
            foreach (var left in new[] { "leftThird", "leftTwoThirds" }) {
                var first = WindowLayout.Tile(left, area, area.Size);
                var second = WindowLayout.Tile(left == "leftThird" ? "rightTwoThirds" : "rightThird", area, area.Size);
                Check(first.Right == second.Left && first.Width + second.Width == area.Width, "gapless thirds");
            }
        }
        var group = new LayoutGroup { name = "开发", automatic = true, launch = true, slots = new List<LayoutSlot> { slot } };
        group.Validate();
        var copy = group.Copy();
        Check(copy.automatic && copy.launch && copy.slots[0].screen == "A", "local group persisted");
        copy.slots.Add(slot);
        Invalid(() => copy.Validate());
        slot.x = int.MaxValue;
        Invalid(() => group.Validate());
        slot.x = 0;
        slot.width = 0;
        Invalid(() => group.Validate());
        var ratios = new[] { "leftThird", "rightThird", "leftTwoThirds", "rightTwoThirds" };
        var items = ratios.Select(s => new Sector("window") { placement = s }).ToList();
        items.Add(new Sector("layoutRef", group.name, group.id));
        items.Add(new Sector("layoutRef", "还原", "undo"));
        var data = Archive.Export(new Profile("桌面", items));
        var imported = Archive.Import(data);
        Check(!Encoding.UTF8.GetString(data).Contains(group.id) &&
            imported.actions.Skip(4).All(s => s.kind == "unassigned") &&
            imported.actions.Take(4).Select(s => s.placement).SequenceEqual(ratios), "share ratios without local layouts");
    }

    private static void CheckWindowLayout()
    {
        CheckWindowsParity();
        CheckLayoutGroups();
        foreach (var viewport in new[] { (980, 650), (720, 900), (1440, 860), (420, 300), (1200, 400) }) {
            var canvas = WindowLayout.StudioCanvas(viewport.Item1, viewport.Item2);
            Check(canvas.Width >= 980 && canvas.Height >= 650, "studio control bounds");
            Check(Math.Abs(canvas.Width / canvas.Height - (double)viewport.Item1 / viewport.Item2) < .0001,
                "studio fits the split viewport without letterboxing");
        }
        var work = new System.Drawing.Rectangle(-1200, 30, 1200, 800);
        var corner = WindowLayout.Tile("bottomRight", work, work.Size);
        Check(WindowLayout.FitStudioTarget(corner, work, 1.5) == new System.Drawing.Rectangle(-630, 380, 630, 450),
            "studio minimum stays on the selected screen at 150 percent DPI");
        Check(WindowLayout.FitStudioTarget(corner, work, 1) == corner, "no unnecessary layout changes");
        var profile = WindowLayout.Preset();
        var second = WindowLayout.Preset();
        Check(profile.actions.Select(a => a.placement ?? a.kind).SequenceEqual(new[] {
            "maximize", "topRight", "right", "bottomRight", "group", "bottomLeft", "left", "topLeft"
        }), "window preset directions");
        Check(profile.actions[4].children.Select(a => a.placement).SequenceEqual(new[] {
            "minimize", "previousDisplay", "center", "restore", "nextDisplay", "toggleTopmost"
        }) && profile.actions[4].Primary?.placement == "minimize" && profile.actions[0].toggleZoom, "window state actions");
        var shown = WheelMenus.Present(profile.actions, new ToolOptions(), false);
        Check(shown[4].children.Count == 4 && shown[4].children.Last().placement == "toggleTopmost",
            "pin remains available on a single screen");
        var aim = new Aim();
        aim.Track(shown, 0, .32, 105, false, 0);
        Check(aim.Selected(shown)?.placement == "minimize", "downward release minimizes");
        var actions = SearchEntry.Actions(new Settings(), profile).Where(a => a.kind == "window").ToList();
        var rows = actions.Select(a => SearchEntry.ActionRow(a, false, null)).ToList();
        Check(SearchEntry.Results(rows, "actions", "zxh").First().Title == "最小化" &&
            SearchEntry.Results(rows, "actions", "zd").First().Title == "置顶", "search window state by initials");
        var pin = actions.Single(a => a.placement == "toggleTopmost");
        var pinned = actions.Select(a => SearchEntry.ActionRow(a, true, null)).ToList();
        Check(SearchEntry.Results(pinned, "actions", "zd").First().Title == "取消置顶" &&
            SearchEntry.Results(pinned, "actions", "qxzd").First().Title == "取消置顶", "find unpin by both initials");
        Check(SearchEntry.ActionRow(pin, true, null).Title == "取消置顶" && pin.Label == "置顶",
            "topmost title follows window without changing config");
        Check(!profile.All.Select(a => a.id).Intersect(second.All.Select(a => a.id)).Any(), "independent preset IDs");
        var copy = Archive.Import(Archive.Export(profile));
        Check(copy.PendingCount == 0 && copy.All.Select(a => a.placement).SequenceEqual(profile.All.Select(a => a.placement)),
            "window profile round trip");
        var config = new Settings();
        Check(!config.tools.noWindowPreview, "preview enabled by default");
        config.tools.noWindowPreview = true;
        Check(Settings.Load(Json.Write(config.Snapshot())).tools.noWindowPreview, "preview preference persists");
        var area = new System.Drawing.Rectangle(-1601, 40, 1601, 901);
        var next = new System.Drawing.Rectangle(0, -100, 800, 600);
        var before = new System.Drawing.Rectangle(-1601, 40, 801, 451);
        var areas = new[] { area, next };
        var original = new System.Drawing.Rectangle(-1000, 170, 400, 360);
        System.Drawing.Rectangle Target(string op) => WindowLayout.Destination(op, before, original, areas, 0);
        Check(Target("maximize") == area && Target("restore") == original, "maximize and restore");
        Check(Target("center") == new System.Drawing.Rectangle(-1201, 265, 801, 451), "center");
        Check(Target("left").Right == Target("right").Left && Target("top").Bottom == Target("bottom").Top,
            "odd area splits meet");
        foreach (var key in new[] { "topLeft", "bottomLeft", "topRight", "bottomRight" })
            Check(Target(key) == System.Drawing.Rectangle.Intersect(Target(key.StartsWith("top") ? "top" : "bottom"),
                Target(key.EndsWith("Left") ? "left" : "right")), "quadrant " + key);
        Check(Target("nextDisplay") == new System.Drawing.Rectangle(0, -100, 400, 300) &&
            Target("previousDisplay") == Target("nextDisplay"), "scaled monitor transition");
        Check(WindowLayout.Destination("restore", before, original, new[] { next }, 0) ==
            new System.Drawing.Rectangle(200, 20, 400, 360), "disconnected monitor");
        foreach (var op in new[] { "restore", "previousDisplay", "nextDisplay" }) {
            try { WindowLayout.Destination(op, before, null, new[] { area }, 0); }
            catch (InvalidOperationException) { count++; continue; }
            throw new Exception("Missing display/history accepted: " + op);
        }
    }

    private static void CheckPresets(Profile current)
    {
        var titles = Json.Read<string[]>(File.ReadAllBytes("Shared/Fixtures/Presets.json"), 4096);
        Check(titles.SequenceEqual(WheelMenus.Presets), "shared preset menu");
        foreach (var title in titles) {
            var fresh = WheelMenus.Preset(title, current);
            fresh.Validate(false);
            Check(!fresh.All.Select(s => s.id).Intersect(current.All.Select(s => s.id)).Any(), "independent " + title);
            Check(fresh.All.All(s => s.kind == "unassigned" || s.InvalidReason == null), "valid " + title);
        }
        foreach (var title in new[] { "复制当前轮盘", "六项基础工具" }) {
            var fresh = WheelMenus.Preset(title, current);
            Check(fresh.actions.Select(s => s.kind).SequenceEqual(current.actions.Select(s => s.kind)) &&
                fresh.actions[5].Primary?.placement == "maximize", "preserve release and daily actions");
        }
        var eight = Settings.Fresh();
        WheelMenus.UpgradeDaily(eight);
        var roots = eight.Active.actions;
        var order = new[] { "terminal", "captureClipboard", "browser", "color", "search", "group", "clipboard", "group" };
        Check(roots.Select(x => x.kind).SequenceEqual(order), "eight directions");
        var menu = WheelMenus.Present(roots, eight.tools, false);
        Check(menu[0].kind == "terminal" && menu[3].Primary.kind == "color" &&
            menu[3].children.Select(x => x.kind).SequenceEqual(ColorTools.Kinds), "standalone color fan");
        Check(menu[6].Primary.target == "clips" && menu[6].children.Count == 3, "clipboard fan");
        Check(WheelMenus.WithMenu(roots[3]).Duplicate().Primary.kind == "color", "editable color menu");
        var screenshot = WheelMenus.WithMenu(roots[1], true);
        Check(screenshot.children.Count == 8 && screenshot.Primary.kind == "captureClipboard" &&
            screenshot.children.Last().kind == "color" && menu[1].children.Count == 7, "optional screenshot color");
        Check(ColorTools.Format(255, 0, 128, "HSL") == "hsl(330, 100%, 50%)" &&
            ColorTools.Format(255,255,255,"HSL") == "hsl(0, 0%, 100%)", "HSL colors");
        Check(new ToolOptions { rgb = true }.DefaultColor == "RGB" && new ToolOptions().DefaultColor == "HEX" && new ToolOptions { colorFormat = "HSL" }.DefaultColor == "HSL", "old preference");
        Check(Archive.Import(Archive.Export(eight.Active)).actions.Select(a => a.kind).SequenceEqual(order), "portable tools");
        var dir = Environment.GetEnvironmentVariable("ORBITRING_PACK_TEST_DIR");
        if (!string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, "tools-mac.json"))) {
            var mac = Archive.Import(File.ReadAllBytes(Path.Combine(dir, "tools-mac.json")));
            Check(mac.actions.Select(a => a.kind).SequenceEqual(new[] { "terminal", "group", "browser", "color", "search", "group", "clipboard", "group" }) && mac.actions[1].children.Last().kind == "color", "Mac color menu");
            File.WriteAllBytes(Path.Combine(dir, "tools-win.json"), Archive.Export(mac));
        }
        var editing = WheelMenus.Preset("文本编辑", current);
        Check(editing.actions.Select(s => s.target).SequenceEqual(
            new[] { "key:^c", "key:^v", "key:^f", "key:^a", "key:^z", "key:^y" }), "editing shortcuts");
        Check(Archive.Import(Archive.Export(editing)).All.All(s => s.kind == "unassigned"), "local shortcuts stay local");
        Check(WheelMenus.Preset("开发与文件", current).actions[1].children.Count == 4, "developer folders");
        Check(WheelMenus.Preset("日常效率", current).actions.Select(s => s.target).SequenceEqual(
            new[] { "", "recent", "favorites", "", "clips" }), "productivity tools");
        foreach (var mode in new[] { "tab", "switch", "new" }) {
            var browser = new Sector("browser") { browserMode = mode };
            Check(WheelMenus.WithMenu(browser).Primary.browserMode == mode, "browser release choice");
        }
    }

    private static void CheckSearch()
    {
        var config = new Settings();
        WheelMenus.Upgrade(config.Active);
        var before = Json.Write(config.Active);
        WheelMenus.UpgradeDaily(config);
        CheckPresets(config.Active);
        var shown = WheelMenus.Present(config.Active.actions, config.tools, true);
        Check(shown.Select(x => x.Primary?.kind ?? x.kind).SequenceEqual(new[] {
            "terminal", "captureClipboard", "browser", "search", "folder", "window"
        }), "six release actions");
        Check(shown[2].Primary.browserMode == "tab" && shown[3].children.Select(c => c.searchScope)
            .SequenceEqual(new[] { "apps", "actions", "files", "favorites", "clips" }), "search fan and browser default");
        var aim = new Aim();
        aim.Track(shown, 0, .33, 110, false, 0);
        Check(aim.Selected(shown)?.kind == "search" && shown[3].Duplicate().Primary.kind == "search", "downward search");
        Check(WheelMenus.WithMenu(config.Active.actions[3]).Primary.kind == "search", "editable fan release");
        Check(!SearchEntry.Actions(config, config.Active).Any(x => x.kind == "search"), "no recursive search");
        foreach (bool pinned in new[] { false, true }) {
            var daily = SearchEntry.Actions(config, config.Active).Select(a => SearchEntry.ActionRow(a, pinned, null)).ToList();
            var matches = SearchEntry.Results(daily, "actions", "zd");
            Check(matches.First().Title == (pinned ? "取消置顶" : "置顶") && matches.Any(row => row.Title == "终端"),
                "explicit window shortcut wins over terminal initials in the daily wheel");
            Check(SearchEntry.Results(daily, "actions", "zhongduan").First().Title == "终端", "terminal by spelling");
        }
        config.Active.actions.RemoveAt(3);
        var restored = Settings.Load(Json.Write(config));
        WheelMenus.UpgradeDaily(restored);
        Check(Json.Write(restored.Active).SequenceEqual(before), "removal persists");
        var custom = new Settings();
        custom.Active.actions[2].browserMode = "switch";
        WheelMenus.UpgradeDaily(custom);
        Check(custom.Active.actions.Count == 5 && WheelMenus.WithMenu(custom.Active.actions[2]).Primary.browserMode == "switch",
            "explicit browser choice preserved");
        var fixture = File.ReadAllBytes("Shared/Fixtures/Search.orbitring.json");
        Invalid(() => Archive.Import(Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(fixture).Replace("\"apps\"", "\"invalid\""))));
        var shared = Archive.Import(fixture);
        var copy = Archive.Import(Archive.Export(shared));
        Check(copy.All.Where(c => c.kind == "search").Select(c => c.searchScope).SequenceEqual(
            new string[] { null, "apps", "actions", "files", "favorites", "clips" }), "shared search scopes");
        var rows = new[] {
            new SearchEntry("actions", "左半屏", "窗口", null), new SearchEntry("apps", "Ghostty", "应用", null),
            new SearchEntry("files", "secret", "", null), new SearchEntry("clips", "secret", "", null)
        };
        Check(SearchEntry.Results(rows, "all", "ZBP 窗口").Single() == rows[0] &&
            SearchEntry.Results(rows, "actions", "zuoban").Single() == rows[0], "search initials and spelling");
        Check(SearchEntry.Results(rows, "all", "").Count == 2 && SearchEntry.Results(rows, "all", "secret").Count == 0 &&
            SearchEntry.Results(rows, "clips", "secret").Single() == rows[3], "private scopes excluded");
        var catalog = rows.Take(2).Concat(new[] {
            new SearchEntry("apps", "a\"b", @"C:\Tools\编辑器", null),
            new SearchEntry("favorites", "Orbit", "website", null)
        }).ToList();
        var index = new SearchIndex(catalog);
        foreach (var scope in new[] { "all", "favorites", "actions", "apps", "all" })
            foreach (var query in new[] { "ghostty", "左半屏", "zbp 窗口", "a\"b", @"C:\Tools", new string('a', 256),
                         "g", "g", "", "o", "orbit", "   ", "ghostty" })
                Check(index.Results(scope, query).SequenceEqual(SearchEntry.Results(catalog, scope, query)),
                      "cached versus fresh rank " + scope);
        Check(index.Results("apps", "a\"b").Single() == catalog[2], "escaped query after changing scope");
        Check(new SearchIndex(catalog.Take(1)).Results("apps", "ghost").Count == 0, "new app list invalidates search");
        Check(PreferenceIndex.Find("文件 终端").Single() == "文件与资源管理器" &&
            PreferenceIndex.Find("ocr").Single() == "截图与贴图", "settings keywords");
    }

    private static void CheckWheelMenus()
    {
        var config = new Settings();
        WheelMenus.Upgrade(config.Active);
        var items = WheelMenus.Present(config.Active.actions,config.tools,false);
        Check(items.Select(s=>s.Primary?.kind ?? s.kind).SequenceEqual(new[]{"terminal","captureClipboard","browser","folder","window"}), "five release actions");
        Check(items[4].children.Count==6 && items[3].children.First().target=="~/Downloads", "single display and files");
        var stock = config.Active.actions[4];
        Check(stock.children.Select(c => c.placement).SequenceEqual(new[] {
            "maximize", "right", "nextDisplay", "minimize", "toggleTopmost", "center", "left"
        }) && stock.Primary == stock.children[0] && stock.Primary.toggleZoom, "daily window order and release");
        var extras = Enumerable.Range(0, 3).Select(i => new Sector("utility", "key", "key:^" + i));
        foreach (bool multi in new[] { false, true }) {
            var shown = WheelMenus.Present(config.Active.actions, config.tools, multi);
            WheelMenus.AddWindowShortcuts(shown, multi, extras);
            var group = shown[4];
            Check(group.name == "窗口与应用" && group.children.Count == 8 && group.primaryId == stock.primaryId &&
                group.children.Count(c => c.kind == "utility") == (multi ? 1 : 2) &&
                group.children[6].placement == "center" && group.children[7].placement == "left" &&
                stock.children.Count == 7, "shortcuts fill remaining slots only");
        }
        var old = config.Snapshot();
        old.Active.actions[4].children.RemoveRange(3, 2);
        var customized = old.Snapshot();
        customized.Active.actions[4].children[1].name = "我的右侧";
        WheelMenus.UpgradeDaily(customized);
        Check(customized.Active.actions[4].children.Count == 5, "preserve customized window menu");
        var legacy = WheelMenus.Present(old.Active.actions, old.tools, true);
        WheelMenus.AddWindowShortcuts(legacy, true, extras);
        Check(legacy[4].children.Count == 8, "legacy shortcuts");
        WheelMenus.UpgradeDaily(old);
        Check(old.Active.actions.Count == 6 && old.Active.actions[5].children.Count == 7 &&
            old.Active.actions[5].primaryId == stock.primaryId, "upgrade window menu before search");
        old.Active.actions[5].children.RemoveRange(3, 2);
        var restarted = Settings.Load(Json.Write(old));
        WheelMenus.UpgradeDaily(restarted);
        Check(restarted.Active.actions[5].children.Count == 5, "window removal persists");
        restarted.windowMenuMigrated = false;
        WheelMenus.UpgradeDaily(restarted);
        Check(restarted.Active.actions[5].children.Count == 7, "upgrade after search migration");
        Check(items[1].children.Count==7 && items[1].children[0].target=="pin", "camera menu");
        var copy=items[4].Duplicate();
        copy.children.Reverse();
        Check(copy.Primary.toggleZoom && copy.primaryId!=items[4].primaryId,"duplicate and reorder preserve release");
        copy.noDwell=true;
        Check(WheelMenus.Present(new List<Sector>{copy},config.tools,true)[0].kind=="window","hide submenu keeps primary");
        copy.children.Remove(copy.Primary);
        Check(copy.Primary==null,"deleting primary clears release");
        for(int parent=0;parent<5;parent++)for(int n=3;n<=8;n++)for(int i=0;i<n;i++){
            double a=Aim.Bearing(parent,5,-1,0)+WheelMenus.Slot(i,n)*2*Math.PI/WheelMenus.Slots;
            Check(WheelMenus.Hit(Math.Cos(a),Math.Sin(a),parent,5,n,-1)==i,"fan rendering matches hit");
            Check(WheelMenus.Hit(0,1,0,5,n,-1)==-1,"empty space cancels");
        }
        var custom=Profile.Default();custom.actions[3].name="私人目录";
        WheelMenus.Upgrade(custom);
        Check(custom.actions[4].kind=="folder","leave custom wheel alone");
        config.Active.actions[0].terminalOverride=@"C:\Private\terminal.exe";
        var local=Settings.Load(Json.Write(config.Snapshot()));
        Check(local.Active.actions[4].Primary.toggleZoom && local.Active.actions[0].terminalOverride!=null,"local menus persist");
        var export=Archive.Export(config.Active);
        Check(!Encoding.UTF8.GetString(export).Contains("Private") && Archive.Import(export).actions[3].children[3].kind=="unassigned","local menu actions stay local");
    }

    private static void CheckTriggers()
    {
        var old = new Settings { dwellMs = 0, turnAngle = 0, turnDistance = 0, trigger = 99 };
        var migrated = Settings.Load(Json.Write(old));
        Check(migrated.trigger == 0 && !migrated.continuous && migrated.dwellMs == 250 &&
            migrated.turnAngle == 60 && migrated.turnDistance == 44, "legacy and invalid gesture values");
        Check(TriggerBinding.Mask(0) == 1 && TriggerBinding.Mask(1) == 2 && TriggerBinding.Mask(2) == 4,
              "legacy trigger indices");
        for (int i = 0; i < TriggerBinding.Labels.Length; i++) {
            int mask = TriggerBinding.Mask(i);
            var gate = new TriggerGate();
            var stored = Settings.Load(Json.Write(new Settings {
                trigger = i, continuous = true, dwellMs = 370, turnAngle = 80, turnDistance = 56
            }));
            Check(stored.trigger == i && stored.continuous && stored.dwellMs == 370 &&
                  stored.turnAngle == 80 && stored.turnDistance == 56, "trigger and tuning persistence");
            gate.Reset(true);
            Check(!gate.Down(mask, mask, false, out _), "resume disarmed");
            gate.Down(mask, 0, false, out _);
            int partial = mask & (mask - 1);
            Check(!gate.Down(mask, partial, false, out _), "partial hold");
            Check(gate.Down(mask, mask, false, out _), "exact hold");
            foreach (var key in new[] { (vk: 0xA4, bit: 1), (vk: 0xA2, bit: 2), (vk: 0xA0, bit: 4) }) {
                bool extra = (mask & key.bit) == 0;
                Check(gate.InterruptsHold(0x104, key.vk) == extra &&
                      gate.InterruptsHold(0x100, key.vk) == extra, "only held trigger modifiers may repeat");
            }
            Check(gate.InterruptsHold(0x100, 0x1B) && gate.InterruptsHold(0x104, 0x09) &&
                  gate.InterruptsHold(0x100, 0xA5), "Esc, Alt+Tab and right Alt still cancel");
            Check(!gate.Down(mask, partial, true, out bool conflict) && !conflict, "single release");
            if (partial != 0) Check(!gate.Down(mask, mask, false, out _), "partial release blocks rearming");
            gate.Down(mask, 0, false, out _);
            Check(!gate.Down(mask, mask | 64, true, out conflict) && conflict, "cancel on extra input");
            Check(!gate.Down(mask, mask, false, out _), "no rearm after conflict");
            gate.Down(mask, 0, false, out _);
            Check(gate.Down(mask, mask, false, out _), "new gesture after neutral");
        }
        foreach (int up in new[] { 0x101, 0x105 }) {
            var gate = new TriggerGate();
            Check(gate.Down(1, 1, false, out _), "left Alt starts hold");
            for (int tick = 0; tick < 200; tick++)
                Check(!gate.InterruptsHold(0x104, 0xA4) && gate.Down(1, 1, true, out _), "long Alt hold");
            Check(!gate.InterruptsHold(up, 0xA4) && gate.InterruptsHold(0x104, 0xA4),
                  "release and re-press between polls is not a repeat");
            gate.Down(1, 0, true, out _);
            Check(gate.Down(1, 1, false, out _) && !gate.InterruptsHold(0x104, 0xA4), "fresh hold after release");
        }
        foreach (int message in new[] {0x207, 0x208})
            Check(TriggerBinding.MouseMask(message, 0) == TriggerBinding.Mask(7), "middle button pair");
        foreach (int message in new[] {0x20B, 0x20C}) {
            Check(TriggerBinding.MouseMask(message, 1 << 16) == TriggerBinding.Mask(8), "X1 button pair");
            Check(TriggerBinding.MouseMask(message, 2 << 16) == TriggerBinding.Mask(9), "X2 button pair");
            Check(TriggerBinding.MouseMask(message, 3 << 16) == 0, "unrecognized button");
        }
        Check(TriggerBinding.MouseMask(0x20A, 1 << 16) == 0, "wheel not side button");
    }

    private static void CheckImports()
    {
        var settings = new Settings();
        var sample = File.ReadAllText("Windows/Examples/Scenes/08-learn.json");
        string link = ImportLink.Create(sample);
        var pasted = ImportDraft.Parse("```json\n" + sample + "\n```", settings);
        var linked = ImportDraft.Preview(link, settings);
        Check(ImportDraft.Preview("```text\n" + link + "\n```", settings).Scene.recipe.Export() == pasted.Scene.recipe.Export(),
            "fenced link matches JSON");
        Check(pasted.Scene.recipe.Export() == linked.Scene.recipe.Export() && pasted.Summary == linked.Summary &&
            settings.scenes.Count == 0 && linked.Scene.shortcut == 0, "same detached preview");
        foreach (string bad in new[] { link + "&data=A", link + "#x", link + "=", link.Replace("import", "run"),
            "orbitring://import?data=_w", "orbitring://import?data=AB", "orbitring://import?data=file:///demo",
            "orbitring://import?data=" + new string('a', ImportLink.Limit) })
            Invalid(() => ImportLink.Decode(bad));
        Invalid(() => ImportDraft.Parse(sample.Replace("website", "command"), settings));
        Invalid(() => ImportDraft.Parse(new string('字', Archive.Limit / 2), settings));
        var large = SceneRecipe.Templates()[0];
        large.text = new string('字', 4000);
        Invalid(() => ImportLink.Create(large.Export()));
        var recipe = SceneRecipe.Templates()[0];
        recipe.steps.Add(new PluginStep { kind = "application", value = "editor" });
        Check(ImportDraft.Parse(recipe.Export(), settings).Unbound.Single() == "editor", "unbound local slot");
        var wheel = Profile.Default();
        wheel.actions[0] = new Sector("application", "本机", @"C:\Tools\Editor.exe");
        Invalid(() => ImportLink.Create(Encoding.UTF8.GetString(Json.Write(new Archive { profile = wheel }))));
        var imported = ImportDraft.Parse(ImportLink.Decode(ImportLink.Create(Encoding.UTF8.GetString(Archive.Export(wheel)))), settings);
        Check(imported.Wheel.id != wheel.id && imported.Unbound.Single() == "本机", "portable wheel");
        int saves = 0;
        var history = new ImportHistory(settings, next => saves++);
        Check(saves == 0 && settings.scenes.Count == 0, "preview has no side effects");
        history.Commit(pasted);
        Check(saves == 1 && settings.scenes.Count == 1 && ImportDraft.Parse(sample, settings).Scene.recipe.name ==
            pasted.Scene.recipe.name + " (2)", "save a copy and avoid duplicate naming");
        history.Undo();
        Check(settings.scenes.Count == 0 && !history.CanUndo, "undo added scene");
        var original = settings.DefaultProfile.id;
        history.Commit(imported);
        Check(settings.DefaultProfile.id == original && settings.profiles.Count == 2, "wheel does not replace default");
        settings.paused = true;
        history.SettingsChanged();
        settings.paused = false;
        Invalid(history.Undo);
        var failing = new ImportHistory(settings, next => throw new InvalidDataException());
        Invalid(() => failing.Commit(linked));
        Check(settings.scenes.Count == 0, "failed write leaves model untouched");
    }

    private static void CheckSceneExamples()
    {
        var files = Directory.GetFiles("Windows/Examples/Scenes", "*.json");
        Check(files.Length >= 10, "shipped example scenes");
        foreach (string file in files) {
            var model = new Settings();
            string source = File.ReadAllText(file);
            var linked = ImportDraft.Preview(ImportLink.Create(source), model);
            var scene = linked.Scene;
            Check(scene.recipe.Export() == ImportDraft.Preview(source, model).Scene.recipe.Export(), "same scene via link " + file);
            var history = new ImportHistory(model, _ => {});
            history.Commit(linked);
            Check(model.scenes.Count == 1 && model.scenes[0].id == scene.id, "imported scene " + file);
            var duplicate = ImportDraft.Preview(source, model);
            Check(duplicate.Scene.recipe.name.EndsWith(" (2)") && duplicate.Scene.id != scene.id, "repeat " + file);
            var local = scene.Snapshot();
            if (local.recipe.Slots.Any()) Invalid(() => local.Plan(_ => true));
            foreach (var slot in local.recipe.Slots) local.bindings[slot] = @"C:\Applications\Example.exe";
            var steps = local.Plan(_ => true);
            var actual = new List<string>();
            PluginFlow.Execute(steps, s => actual.Add(s.kind + "|" + s.target),
                System.Threading.CancellationToken.None).GetAwaiter().GetResult();
            Check(actual.SequenceEqual(local.recipe.steps.Where(s => s.kind != "wait").Select(s =>
                s.kind + "|" + (s.kind == "application" ? local.bindings[s.value] : s.value))), "dispatch sequence " + file);
            history.Undo();
            Check(!model.scenes.Any(), "undo " + file);
        }
    }

    private static async Task CheckLocalScripts()
    {
        var script = new LocalScript { name = "项目检查", category = "开发", code = "Write-Output 'sample'" };
        var settings = new Settings();
        settings.scripts.Add(script);
        var scene = new Scene { recipe = SceneRecipe.Templates()[0], executionMode = SceneMode.Parallel };
        scene.recipe.steps.Insert(2, new PluginStep { kind = LocalScript.Reference, value = script.id });
        settings.scenes.Add(scene);
        settings.Active.actions[0] = new Sector(LocalScript.Reference, script.name, script.id);
        var restored = Settings.Load(Json.Write(settings.Snapshot()));
        var entry = LocalScript.Resolve(restored.scripts, script.id);
        Check(entry.Uses(restored).Count() == 2 && entry.Trial().Current.steps.Single().value == script.code,
            "script source and both references survive restart");
        entry.enabled = false;
        Invalid(() => LocalScript.Resolve(restored.scripts, script.id));
        Invalid(() => LocalScript.Resolve(settings.scripts, "missing"));
        Invalid(() => LocalScript.ValidateAll(new[] { script, script.Copy() }));
        Invalid(() => new LocalScript { name = "bad", path = @"C:\bad.cmd" }.Validate());
        Check(script.enabled, "script snapshot isolated");
        var portable = Archive.Export(settings.Active);
        Check(Archive.Import(portable).actions[0].kind == "unassigned" &&
            !Encoding.UTF8.GetString(portable).Contains(script.id), "no script binding in portable wheel");
        Invalid(() => scene.recipe.Export());
        Invalid(() => ImportLink.ForScene(scene.recipe));
        Invalid(() => SceneRecipe.Parse(Encoding.UTF8.GetString(Json.Write(scene.recipe))));
        var groups = new List<string>();
        await SceneFlow.ExecuteAsync(scene, scene.Plan(_ => true), (index, sector, concurrent) => {
            if (index == 2) Check(!concurrent && sector.target == script.id, "script always isolated");
            return Task.CompletedTask;
        }, default, (start, end) => groups.Add($"{start}-{end}"));
        Check(string.Join(",", groups) == "0-1,2-2,3-3", "script separates simultaneous launch groups");
        scene.executionMode = SceneMode.Mixed;
        var last = -1;
        try {
            await SceneFlow.ExecuteAsync(scene, scene.Plan(_ => true), (index, sector, concurrent) => {
                last = index;
                if (index == 2) throw new IOException("fixture");
                return Task.CompletedTask;
            }, default, (_, _) => { });
            throw new Exception("did not stop on script failure");
        } catch (InvalidOperationException) { Check(last == 2, "script failure stops later steps"); }
    }

    private static async Task CheckAutomation()
    {
        var field = new ScriptField { key = "NAME", label = "名称" };
        var sample = new ScriptDraft { name = "Python 示例", language = "python", fields = new List<ScriptField> { field },
            code = "import os\nprint(os.environ['ORBIT_NAME'])" };
        var parsed = ScriptDraft.Parse(Encoding.UTF8.GetString(Json.Write(sample)));
        Check(parsed.options.python && parsed.options.fields.Single().Variable == "ORBIT_NAME", "AI parameter form");
        var cloned = parsed.Copy();
        cloned.options.fields[0].label = "changed";
        Check(parsed.options.fields[0].label == "名称", "detached parameter editor");
        Invalid(() => new ScriptField { key = "INPUT", label = "bad" }.Validate());
        Invalid(() => new ScriptField { key = "X", label = "bad", type = "multi" }.Validate());
        Invalid(() => new ScriptOptions { fields = new List<ScriptField>{field,field} }.Validate());
        foreach (var item in ScriptDraft.Samples()) item.Validate();
        var source = parsed.Source;
        source.node = Guid.NewGuid().ToString();
        var other = new PluginStep { kind = "script", value = "Write-Output $env:ORBIT_INPUT", condition = StepCondition.Contains,
            match = "ok", after = source.node, passOutput = true };
        StepGraph.Validate(new[] { source, other });
        Invalid(() => StepGraph.Validate(new[] { other, source }));
        var graph = new StepGraph();
        Check(!graph.Allows(other, 1, out _), "missing upstream skipped");
        graph.Record(source, true, "ok!");
        Check(graph.Allows(other, 1, out var input) && input == "ok!", "conditional data edge");
        other.condition = StepCondition.Failed;
        Check(!graph.Allows(other, 1, out _), "failure branch skipped");
        graph.Record(source, false, "");
        Check(graph.Allows(other, 1, out _), "failure branch taken");
        var config = new Settings();
        config.scripts.Add(parsed);
        Check(Settings.Load(Json.Write(config)).scripts[0].options.fields.Count == 1, "parameter persistence");
        if (Environment.GetEnvironmentVariable("ORBIT_TEST_PYTHON") != "1") return;
        using (var first = new WorkflowScript(source, null))
        using (var second = new WorkflowScript(other, null)) {
            const string literal = "中文 & | $HOME ' test";
            first.Values["ORBIT_NAME"] = literal;
            await first.Run(default);
            Check(first.Output == literal, "python unicode environment");
            second.Values["ORBIT_INPUT"] = first.Output;
            await second.Run(default);
            Check(second.Output == literal, "powershell unicode environment");
        }
    }

    private static async Task CheckStepRecovery()
    {
        var scene = new Scene { recipe = SceneRecipe.Templates()[0] };
        var step = scene.recipe.steps[1];
        var scriptError = new ScriptExitException(1, 2288, "正在检查工作环境……",
            "C:\\示例\\07-模拟失败（预期\n退出码1）.ps1 : 模拟错误：工作环境检查未通过\r\n    + CategoryInfo : NotSpecified",
            "PowerShell details");
        Check(scriptError.Reason == "模拟错误：工作环境检查未通过", "show stderr without wrapped paths or metadata");
        var prompt = new Queue<FailureChoice>();
        var recovery = new StepRecovery(f => {
            Check(f.Number == 2 && f.ExitCode == 1 && f.Milliseconds == 2288 &&
                f.Details == "PowerShell details", "structured failure context");
            return prompt.Dequeue();
        });
        var calls = new int[3];
        async Task Run()
        {
            var plan = scene.Plan(_ => true);
            await SceneFlow.ExecuteAsync(scene, plan, async (index, item, parallel) => {
                await recovery.Run(scene.recipe.steps[index], index, "test", () => {
                    calls[index]++;
                    return index == 1 ? Task.FromException(scriptError) : Task.CompletedTask;
                }, default);
            }, default, (_, _) => { });
        }
        step.failure = FailureMode.Ask;
        prompt.Enqueue(FailureChoice.Retry);
        prompt.Enqueue(FailureChoice.Skip);
        await Run();
        Check(calls.SequenceEqual(new[] { 1, 2, 1 }) && recovery.Skipped.SetEquals(new[] { 2 }),
            "retry only failed step then skip and resume");
        step.failure = FailureMode.Continue;
        await Run();
        Check(calls.SequenceEqual(new[] { 2, 3, 2 }), "continue without prompting");
        step.failure = FailureMode.Retry;
        step.retries = 1;
        Check(scene.Snapshot().recipe.steps[1].retries == 1, "local retries saved");
        Invalid(() => scene.recipe.Export());
        prompt.Enqueue(FailureChoice.Stop);
        try { await Run(); throw new Exception("expected stop after retry"); }
        catch (OperationCanceledException) {
            Check(calls.SequenceEqual(new[] { 3, 5, 2 }) && recovery.StoppedAt?.Attempt == 2, "bounded retry and stop");
        }
        step.retries = 6;
        Invalid(scene.Validate);
        step.retries = 0;
        step.failure = FailureMode.Stop;
        recovery = new StepRecovery(f => { Check(!f.CanChoose, "default stop"); return FailureChoice.Skip; });
        try { await Run(); throw new Exception("expected default stop"); }
        catch (OperationCanceledException) { Check(calls[2] == 2, "no further launches"); }
        step.failure = FailureMode.Retry;
        step.retries = 2;
        recovery = new StepRecovery(f => throw new Exception("unexpected prompt"));
        int attempts = 0;
        Check(await recovery.Run(step, 0, "retry", () => ++attempts == 1 ?
            Task.FromException(scriptError) : Task.CompletedTask, default) && attempts == 2, "successful automatic retry");
        using var stop = new CancellationTokenSource();
        var run = recovery.Run(step, 1, "cancel", () => { attempts++; return Task.FromException(scriptError); }, stop.Token);
        stop.Cancel();
        try { await run; throw new Exception("cancel did not stop recovery"); }
        catch (OperationCanceledException) { Check(attempts == 3, "cancel during retry delay"); }
        var draft = new WorkflowDraft();
        draft.Current.steps[0].failure = FailureMode.Ask;
        Check(draft.SaveCopy().manifest.commands[0].steps[0].failure == FailureMode.Ask, "workflow policy persists");
        Invalid(() => draft.File.Export());
    }

    private static async Task CheckLongPlans()
    {
        var scene = new Scene { recipe = new SceneRecipe { name = "长场景" }, executionMode = SceneMode.Mixed };
        for (int i = 0; i < 32; i++) scene.recipe.steps.Add(WorkflowDraft.NewStep("browser"));
        Check(SceneRecipe.Parse(scene.recipe.Export()).steps.Count == 32, "32 portable steps");
        scene.recipe.steps.Add(WorkflowDraft.NewStep("browser"));
        Invalid(scene.Validate);
        scene.recipe.steps.RemoveAt(32);
        int active = 0, peak = 0, calls = 0;
        await SceneFlow.ExecuteAsync(scene, scene.Plan(_ => true), async (index, step, concurrent) => {
            if (index == 31) Check(!concurrent && active == 0, "last step after all batches");
            int now = Interlocked.Increment(ref active);
            peak = Math.Max(peak, now);
            Interlocked.Increment(ref calls);
            await Task.Delay(8);
            Interlocked.Decrement(ref active);
        }, default, (_, _) => { });
        Check(peak == 4 && calls == 32, "bounded mixed launches");
        var steps = scene.recipe.steps;
        steps.RemoveRange(9, 23);
        steps[1] = new PluginStep { kind = "application", value = "missing", disabled = true };
        steps[8] = new PluginStep { kind = LocalScript.Reference, value = Guid.NewGuid().ToString() };
        var plan = scene.Snapshot().Plan(_ => false);
        Check(plan.Count == 8 && plan.Last().EditorIndex == 8, "disabled app excluded before preflight");
        try {
            await SceneFlow.ExecuteAsync(scene, plan, (_, item, _) => {
                if (item.kind == LocalScript.Reference) throw new IOException("fixture");
                return Task.CompletedTask;
            }, default, (_, _) => { });
            throw new Exception("ninth step did not fail");
        } catch (InvalidOperationException ex) { Check(ex.Message.Contains("第 9 步"), "original error index"); }
        steps[8].disabled = true;
        Check(scene.Plan(_ => true).All(op => op.Kind != LocalScript.Reference), "no disabled script dispatch");
        steps[7] = WorkflowDraft.NewStep("wait");
        Invalid(scene.Validate);
        steps.ForEach(s => s.disabled = true);
        Invalid(scene.Validate);
        var draft = new WorkflowDraft();
        draft.Current.steps.Clear();
        for (int i = 0; i < 32; i++) draft.AddStep("browser");
        draft.Current.steps[2] = new PluginStep { kind = "application", value = "missing", disabled = true };
        var stored = draft.SaveCopy();
        stored.enabled = true;
        Check(stored.Plan(draft.Current.id, _ => false).Count == 31, "disabled workflow step stays skipped");
        Invalid(() => stored.manifest.Export());
        Check(StepLimits.ScriptSeconds(0) == 30 && StepLimits.ScriptSeconds(600) == 600, "timeout range");
        Invalid(() => StepLimits.ScriptSeconds(601));
    }

    private static async Task CheckSceneModes()
    {
        var scene = new Scene { recipe = SceneRecipe.Templates()[0] };
        var plan = scene.Plan(_ => true);
        Check(scene.Snapshot().executionMode == SceneMode.Serial, "legacy scenes are serial");
        foreach (var mode in new[] { SceneMode.Serial, SceneMode.Parallel, SceneMode.Mixed }) {
            scene.executionMode = mode;
            Check(scene.Snapshot().executionMode == mode && !scene.recipe.Export().Contains("executionMode"),
                "local execution mode round trip");
            var gate = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            var calls = new List<int>();
            var run = SceneFlow.ExecuteAsync(scene, plan, (index, item, concurrent) => {
                calls.Add(index);
                Check(concurrent == (mode == SceneMode.Parallel || (mode == SceneMode.Mixed && index < 2)),
                    "only concurrent launches suppress focus");
                return index == 0 ? gate.Task : Task.CompletedTask;
            }, default, (_, _) => { });
            Check(calls.Count == (mode == SceneMode.Serial ? 1 : mode == SceneMode.Mixed ? 2 : 3),
                "dispatch up to the first barrier");
            gate.SetResult(true);
            await run;
            Check(calls.SequenceEqual(new[] { 0, 1, 2 }), "all steps exactly once");
        }
        scene.executionMode = SceneMode.Parallel;
        scene.recipe.steps.Add(new PluginStep { kind = "application", value = "editor" });
        scene.bindings["editor"] = @"C:\Tools\editor.exe";
        scene.prefill = true;
        scene.recipe.steps.Insert(2, new PluginStep { kind = "wait", value = "1" });
        plan = scene.Plan(_ => true);
        var groups = new List<string>();
        await SceneFlow.ExecuteAsync(scene, plan, (_, _, _) => Task.CompletedTask, default,
            (a, b) => groups.Add($"{a}-{b}"));
        Check(string.Join(",", groups) == "0-1,2-2,3-3,4-4", "wait separates groups and prefill runs alone");
        using var stop = new CancellationTokenSource();
        try {
            await SceneFlow.ExecuteAsync(scene, plan, (index, item, concurrent) => {
                Check(index < 2, "no later batches on cancellation");
                stop.Cancel();
                return Task.CompletedTask;
            }, stop.Token, (_, _) => { });
            throw new Exception("Scene ignored cancellation");
        } catch (OperationCanceledException) { }
        try {
            await SceneFlow.ExecuteAsync(scene, plan, (index, item, concurrent) => {
                if (index == 1) throw new IOException("test failure");
                Check(index == 0, "no later batches on failure");
                return Task.CompletedTask;
            }, default, (_, _) => { });
            throw new Exception("Scene ignored failure");
        } catch (InvalidOperationException error) {
            Check(error.Message.Contains("第 2 步"), "concurrent failure preserves editor step");
        }
    }

    private static void CheckScenes()
    {
        CheckSceneExamples();
        var templates = SceneRecipe.Templates();
        Check(templates.Length == 5, "starter scenes");
        foreach (var template in templates) {
            var recipe = SceneRecipe.Parse("```json\n" + template.Export() + "\n```");
            Check(recipe.Export() == template.Export(), "recipe round trip");
            var plan = new Scene { recipe = recipe }.Plan(_ => true);
            var calls = new List<string>();
            PluginFlow.Execute(plan, s => calls.Add(s.kind), System.Threading.CancellationToken.None).GetAwaiter().GetResult();
            Check(calls.SequenceEqual(recipe.steps.Select(s => s.kind)), "ordered scene");
        }
        var scene = new Scene { recipe = templates[1], shortcut = 2, copyText = true };
        scene.recipe.steps.Add(new PluginStep { kind = "application", value = "editor" });
        Invalid(() => scene.Plan(_ => true));
        scene.bindings["editor"] = @"C:\Local Tools\editor.exe";
        Invalid(() => scene.Plan(_ => false));
        Check(scene.Plan(_ => true).Last().Target == scene.bindings["editor"], "local app preflight");
        var broken = new SceneCheck(scene, _ => false, op => op.Kind == "folder" ? "missing folder" : null);
        Check(broken.Issues.Keys.SequenceEqual(new[] { 2, 3 }) && broken.Issues[2] == "missing folder",
            "scene check collects all invalid steps in display order");
        Invalid(() => broken.Plan());
        Check(new SceneCheck(scene, _ => true, _ => null).Plan().Count == 3, "repair restores the entire plan");
        var settings = new Settings();
        settings.scenes.Add(scene);
        settings.Active.actions[0] = new Sector("scene", scene.recipe.name, scene.id);
        var restored = Settings.Load(Json.Write(settings.Snapshot())).scenes.Single();
        Check(restored.reuseApps, "new scenes prefer existing windows");
        var legacy = System.Text.Json.Nodes.JsonNode.Parse(Json.Write(scene)).AsObject();
        Check(legacy.Remove("reuseApps"), "local launch policy serialized");
        var oldScene = Json.Read<Scene>(Encoding.UTF8.GetBytes(legacy.ToJsonString()), Settings.MaxBytes);
        Check(!oldScene.reuseApps && !oldScene.Snapshot().reuseApps, "legacy scene launch policy preserved");
        Check(restored.shortcut == 2 && restored.copyText && restored.bindings["editor"] == scene.bindings["editor"],
            "local scene persistence");
        var detached = restored.Snapshot();
        detached.recipe.name = "test";
        Check(restored.recipe.name != detached.recipe.name, "scene editing isolated");
        detached.id = Guid.NewGuid().ToString();
        Invalid(() => Scene.ValidateAll(new[] { scene, detached }));
        var portable = Archive.Import(Archive.Export(settings.Active));
        Check(portable.actions[0].kind == "unassigned" && portable.actions[0].target == "", "scene binding stays local");
        string json = scene.recipe.Export();
        Check(ImportLink.Decode(ImportLink.ForScene(scene.recipe)) == json, "direct scene link shares only the recipe");
        var shared = ImportDraft.Parse(ImportLink.Decode(ImportLink.ForWheel(settings.Active)), settings);
        Check(shared.Wheel.actions[0].kind == "unassigned" && shared.Wheel.actions[0].target == "",
            "direct wheel link strips device scene reference");
        Check(!json.Contains("Local Tools") && !json.Contains("shortcut") && !json.Contains("copyText") && !json.Contains("reuseApps") &&
              !json.Contains("prefill"), "private fields stripped");
        Invalid(() => SceneRecipe.Parse("{\"reuseApps\":true," + json.Substring(1)));
        Invalid(() => SceneRecipe.Parse("{\"prefill\":true," + json.Substring(1)));
        var fill = scene.Snapshot();
        fill.prefill = true;
        Invalid(fill.Validate);
        fill.copyText = false;
        fill.recipe.text = "填写草稿，不提交";
        fill.Validate();
        fill.recipe.text += "\n";
        Invalid(fill.Validate);
        fill.recipe.text = "example";
        fill.recipe.steps.Add(WorkflowDraft.NewStep("browser"));
        Invalid(fill.Validate);
        Invalid(() => SceneRecipe.Parse("{\"copyText\":true," + json.Substring(1)));
        Invalid(() => SceneRecipe.Parse("{\"shortcut\":1," + json.Substring(1)));
        Invalid(() => SceneRecipe.Parse(json.Replace("\"application\"", "\"shell\"")));
        Invalid(() => SceneRecipe.Parse(json.Replace("\"editor\"", "\"cmd.exe\"")));
        Invalid(() => SceneRecipe.Parse(json.Replace("\"editor\"", "\"editor\",\"args\":\"unsafe\"")));
        Invalid(() => SceneRecipe.Parse(json.Replace("https:", "http:")));
        Invalid(() => SceneRecipe.Parse("null"));
        Invalid(() => SceneRecipe.Parse(new string('a', Plugin.Limit + 1)));
        scene.recipe.steps.Add(WorkflowDraft.NewStep("wait"));
        Invalid(scene.recipe.Validate);
        scene.recipe.steps = Enumerable.Repeat(WorkflowDraft.NewStep("browser"), 33).ToList();
        Invalid(scene.recipe.Validate);
    }

    private static void CheckAutomationSafety()
    {
        var source = new PluginStep { kind = "script", node = Guid.NewGuid().ToString() };
        using var fixture = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes("Shared/Fixtures/automation.json"));
        foreach (var row in fixture.RootElement.EnumerateArray()) {
            var step = new PluginStep { kind = "script", after = source.node,
                condition = (StepCondition)row.GetProperty("condition").GetInt32(),
                match = row.GetProperty("pattern").GetString() };
            var graph = new StepGraph();
            graph.Record(source, row.GetProperty("ok").GetBoolean(), row.GetProperty("output").GetString());
            Check(graph.Allows(step, 1, out _) == row.GetProperty("run").GetBoolean(), "shared condition " + row);
        }
        foreach (var orphan in new[] { new PluginStep { condition = StepCondition.Failed },
            new PluginStep { match = "missing" }, new PluginStep { passOutput = true } }) {
            Invalid(() => StepGraph.Validate(new[] { orphan }));
            Invalid(() => new StepGraph().Allows(orphan, 0, out _));
        }
        var result = new StepGraph();
        Check(!result.CanDeliver, "empty run blocks delivery");
        result.Record(source, true, "ok");
        Check(result.CanDeliver, "successful actions permit delivery");
        result.Record(source, false, "stale");
        var onFailure = new PluginStep { after = source.node, condition = StepCondition.Failed, passOutput = true };
        Check(result.Allows(onFailure, 1, out var input) && input == "", "no stale upstream data");
        result.Record(onFailure, true, "");
        Check(!result.CanDeliver, "recovery branch cannot overwrite clipboard");
    }

    private static void CheckFileTransfers()
    {
        var root = Path.Combine(Path.GetTempPath(), "orbit-files-" + Guid.NewGuid().ToString("N"));
        var folder = Directory.CreateDirectory(Path.Combine(root, "folder")).FullName;
        var destination = Directory.CreateDirectory(Path.Combine(root, "out")).FullName;
        var file = Path.Combine(folder, "示例.txt");
        var missing = Path.Combine(root, "missing");
        var target = Path.Combine(destination, Path.GetFileName(file));
        var zip = Path.Combine(destination, "test.zip");
        void Refuse(string[] paths, string action, string to)
        {
            try { FileTransfer.Run(paths, action, to); }
            catch (IOException) { count++; return; }
            throw new Exception("Unsafe file transfer was accepted");
        }
        try {
            File.WriteAllText(file, "sample");
            Directory.CreateDirectory(Path.Combine(folder, "empty"));
            Refuse(new[] { folder, file }, "move", destination);
            Refuse(new[] { file, folder }, "move", destination);
            Refuse(new[] { file, missing }, "move", destination);
            Refuse(new[] { folder }, "copy", folder);
            Refuse(new[] { folder }, "zip", Path.Combine(folder, "inside.zip"));
            Check(File.Exists(file) && !Directory.EnumerateFileSystemEntries(destination).Any(), "complete batch preflight");
            FileTransfer.Run(new[] { file }, "copy", destination);
            Refuse(new[] { file }, "move", destination);
            Check(File.ReadAllText(file) == "sample" && File.ReadAllText(target) == "sample", "no overwrite");
            FileTransfer.Run(new[] { folder }, "zip", zip);
            Refuse(new[] { folder }, "zip", zip);
            using (var stream = File.OpenRead(zip))
            using (var archive = new System.IO.Compression.ZipArchive(stream)) {
                Check(archive.GetEntry("folder/empty/") != null, "empty ZIP directories");
                using var text = new StreamReader(archive.GetEntry("folder/示例.txt").Open());
                Check(text.ReadToEnd() == "sample", "Unicode ZIP roundtrip");
            }
            FileTransfer.Run(new[] { folder }, "move", destination);
            Check(!Directory.Exists(folder) && File.Exists(Path.Combine(destination, "folder", "示例.txt")), "directory move");
            Check(!Directory.EnumerateFiles(destination, "*.tmp").Any(), "no temporary ZIP left");
        } finally { Directory.Delete(root, true); }
    }

    private static void CheckSettingsMigration()
    {
        foreach (bool preview in new[] { false, true }) {
            var directory = Path.Combine(Path.GetTempPath(), "orbit-test-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(directory);
            try {
                string legacy = Path.Combine(directory, "settings.json");
                string current = Path.Combine(directory, SettingsWriter.CurrentFile);
                var fresh = SettingsWriter.Open(directory, _ => throw new Exception("unexpected recovery"));
                Check(fresh.Active.actions.Select(s => s.kind).SequenceEqual(new[] {
                    "terminal", "captureClipboard", "browser", "color", "search", "group", "clipboard", "group"
                }), "first launch through settings migration keeps the eight-action wheel");
                Check(!File.Exists(current) && !File.Exists(legacy), "fresh startup does not rewrite settings");
                var settings = new Settings { size = 375, searchHotkey = true, searchMigrated = true };
                settings.tools.colorFormat = "HSL";
                settings.profiles.Add(WheelMenus.Preset("八项通用工具", settings.Active));
                var scene = new Scene { recipe = SceneRecipe.Templates()[0] };
                if (preview) scene.recipe.steps[1].disabled = true;
                settings.scenes.Add(scene);
                settings.Active.actions[0] = new Sector("scene", scene.recipe.name, scene.id);
                if (preview) settings.Active.actions[1] = new Sector(LocalScript.Reference, "script", Guid.NewGuid().ToString());
                var bytes = Json.Write(settings);
                File.WriteAllBytes(legacy, bytes);
                File.WriteAllBytes(legacy + ".bak", bytes);
                var migrated = SettingsWriter.Open(directory, _ => throw new Exception("unexpected recovery"));
                Check(migrated.scenes.Single().recipe.steps[1].disabled == preview, "preserve preview state");
                Check(migrated.Active.actions.Count == settings.Active.actions.Count &&
                    migrated.Active.actions[0].target == scene.id, "retain custom wheel and linked scene");
                Check(migrated.tools.DefaultColor == "HSL" && migrated.searchHotkey && migrated.searchMigrated &&
                    migrated.profiles[1].actions.Select(x => x.kind).SequenceEqual(fresh.Active.actions.Select(x => x.kind)),
                    "migration keeps colors, search and eight-sector preset");
                migrated.scenes[0].recipe.steps[1].disabled = true;
                migrated.size = 401;
                SettingsWriter.SaveFile(current, migrated);
                foreach (string path in new[] { legacy, legacy + ".bak" }) {
                    if (!preview) Check(File.ReadAllBytes(path).SequenceEqual(bytes), "keep legacy settings unchanged");
                    else {
                        var safe = Settings.Load(File.ReadAllBytes(path));
                        Check(safe.scenes.Count == 0 && safe.Active.actions.Take(2).All(s => s.kind == "unassigned"), "rollback safe");
                        var saved = Directory.GetFiles(directory, Path.GetFileName(path) + ".pre-automation-*").Single();
                        Check(File.ReadAllBytes(saved).SequenceEqual(bytes), "archive original preview before replacing");
                    }
                }
                File.WriteAllText(legacy, "{");
                var reload = SettingsWriter.Open(directory, _ => false);
                Check(reload.size == 401 && reload.scenes[0].recipe.steps[1].disabled, "never reimport old settings");
                File.WriteAllText(current, "{");
                Check(SettingsWriter.Open(directory, _ => false) == null, "decline v2 recovery");
                Check(SettingsWriter.Open(directory, _ => true).size == 375, "v2 backup takes priority");
            } finally { Directory.Delete(directory, true); }
        }
    }

    public static int Main(string[] args)
    {
        string engine = RustCore.Enabled ? "rust" : "native";
        Console.WriteLine($"Gesture engine: {engine}");
        string expected = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_ENGINE");
        if (!string.IsNullOrEmpty(expected) && expected != engine)
            throw new Exception($"Expected {expected} engine, got {engine}");
        if (args.Length == 3 && args[0] == "--exchange-scene") {
            SharedSceneTests.Exchange(args[1], args[2]);
            return 0;
        }
        if (args.Length == 3 && args[0] == "--exchange-plugin") {
            var source = Plugin.Read(args[1]);
            var expectedPlugin = Plugin.Read("Shared/Plugins/Developer.plugin.json");
            Check(Json.Write(source).SequenceEqual(Json.Write(expectedPlugin)), "cross-platform plugin round trip");
            File.WriteAllBytes(args[2], source.Export());
            return 0;
        }
        if (args.Length == 3 && args[0] == "--exchange-daily") {
            var daily = Archive.Import(File.ReadAllBytes(args[1]));
            var stock = WheelMenus.Preset("六项基础工具", null);
            Check(daily.actions.Select(s => s.kind).SequenceEqual(stock.actions.Select(s => s.kind)) &&
                daily.actions[5].children.Select(s => s.placement).SequenceEqual(stock.actions[5].children.Select(s => s.placement)),
                "Mac daily wheel and window actions");
            File.WriteAllBytes(args[2], Archive.Export(daily));
            return 0;
        }
        if (args.Length == 3 && args[0] == "--exchange") {
            var source = Archive.Import(File.ReadAllBytes(args[1]));
            var original = Archive.Import(File.ReadAllBytes("Shared/Example.orbitring.json"));
            Check(source.name == original.name && source.All.SelectMany(ItemFields).SequenceEqual(original.All.SelectMany(ItemFields)),
                  "cross-platform round trip");
            File.WriteAllBytes(args[2], Archive.Export(source));
            return 0;
        }
        var url = Product.Releases + "tag/v";
        Check(Product.ReleaseVersion(new Uri(url + "2.0.0")).Equals(new Version(2,0,0)), "valid release");
        Check(Product.ReleaseVersion(new Uri(url + "99.0.0")) > Version.Parse(Product.Version), "new release");
        foreach (string input in new[] { url+"1.2",url+"3.0.1-beta",url+"2.1.2?param=x", "https://example.org/tag/v9.0.0" })
            Check(Product.ReleaseVersion(new Uri(input)) == null, "reject unexpected release " + input);
        CheckTriggers();
        CheckWindowLayout();
        CheckSearch();
        CheckWheelMenus();
        CheckScreenshotClipboard();
        CheckDesktopSession();
        CheckDirectionReview();
        CheckScenes();
        CheckSceneModes().GetAwaiter().GetResult();
        CheckLongPlans().GetAwaiter().GetResult();
        CheckStepRecovery().GetAwaiter().GetResult();
        CheckAutomation().GetAwaiter().GetResult();
        CheckAutomationSafety();
        CheckSettingsMigration();
        CheckFileTransfers();
        CheckLocalScripts().GetAwaiter().GetResult();
        SharedSceneTests.Run();
        CheckImports();
        var defaults = new Settings();
        var decoded = Settings.Load(Json.Write(defaults));
        Check(decoded.terminalPath == null, "old settings use automatic terminal selection");
        const string terminalPath = @"C:\My Tools\分区终端.exe";
        var customTerminal = new Settings { terminalPath = terminalPath };
        Check(Settings.Load(Json.Write(customTerminal.Snapshot())).terminalPath == terminalPath,
              "local terminal survives save and reload");
        Check(!Encoding.UTF8.GetString(Archive.Export(customTerminal.Active)).Contains("My Tools"),
              "terminal path stays out of shared wheels");
        customTerminal.terminalPath = "cmd.exe /c echo";
        Check(Settings.Load(Json.Write(customTerminal)).terminalPath == null, "terminal must be a local executable path");
        Check(decoded.Active.actions.Count == 5 && decoded.delay == 220, "default settings");
        for (var n=3; n<=8; n++) for(int i=0;i<n;i++) {
            double angle = Math.PI*2*i/n - Math.PI/2;
            Check(Aim.Direction(Math.Cos(angle), Math.Sin(angle),n) == i, "sector axis");
        }
        var items = defaults.Active.actions;
        Check(items.Select(i => i.kind).SequenceEqual(new[] { "terminal", "captureClipboard", "browser", "folder", "folder" }),
            "default wheel order");
        Check(items[1].Label == "选区截图" && items[1].symbol == "camera.viewfinder" &&
            items[3].target == "~" && items[4].target == "~/Downloads", "clipboard camera and locations");
        var five = Archive.Import(File.ReadAllBytes("Shared/Five.orbitring.json"));
        Check(five.PendingCount == 0 && five.actions.Select(a => a.kind).SequenceEqual(items.Select(a => a.kind))
            && five.actions.Select(a => a.target).SequenceEqual(items.Select(a => a.target)), "portable five-sector profile");
        var old = new Settings();
        old.Active.actions.Insert(0, new Sector("screenshot", "存档"));
        var restored = Settings.Load(Json.Write(old));
        Check(restored.Active.actions.Count == 6 && restored.Active.actions[0].kind == "screenshot"
            && restored.Active.actions[2].kind == "captureClipboard", "existing screenshot settings are preserved");
        Check(Sector.Titles["captureClipboard"] != Sector.Titles["screenshot"], "distinct screenshot destinations");
        var aim = new Aim();
        aim.Track(items, 0, -0.04, 20, false, 0);
        Check(aim.Selected(items) == null, "dead zone");
        aim.Track(items, 0, -0.7, 300, true, 10);
        Check(aim.Selected(items) == null, "screen edge guard");
        aim.Track(items, 0, -0.7, 300, false, 20);
        Check(aim.Selected(items).kind == "terminal", "unbounded flick");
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
        ProfileMigrationTests();
        UnicodeTests();
        GestureReplay.Run();
        EngineComparison.Run();
        PollingTests();
        ContextTests();
        ThemeTests();
        PluginTests();
        WorkflowTests();
        WheelHistoryTests();
        WheelMotionTests();
        PrecisionTests();
        SettingsWriterTests();
        SettingsFileTests();
        Console.WriteLine("Vekori Windows core checks passed: " + count);
        return 0;
    }

    private static string[] ItemFields(Sector s) =>
        new[] { s.kind, s.name, s.symbol, s.target, s.placement, s.children?.Count.ToString() };

    private static void ProfileMigrationTests()
    {
        for (int version = 1; version <= 6; version++) {
            var input = File.ReadAllBytes($"Shared/Fixtures/Profiles/mac-v{version}.json");
            var profile = Archive.Import(input);
            Check(profile.name == "旧方案 " + version, "historical name");
            Check(profile.actions[0].kind == (version == 6 ? "window" : "unassigned"), "historical action");
            Check(profile.actions[1].target == "~/Downloads" && profile.actions[1].name == "下载 👩‍💻", "portable location");
            Check(profile.actions[2].kind == "unassigned" && profile.actions[2].target == "" &&
                  profile.actions[2].name == "Cafe\u0301", "private directory and spelling");
            var bytes = Archive.Export(profile);
            var envelope = Json.Read<Archive>(bytes, Archive.Limit);
            Check(envelope.version == 7 && envelope.portable == true && envelope.platform == "windows",
                  "export current version");
            var text = Encoding.UTF8.GetString(bytes);
            foreach (var forbidden in new[] { "Work Space", "Safari", "browserID", "chord", "clipboardHistory" })
                Check(!text.Contains(forbidden), "omit native payload");
            var copy = Archive.Import(bytes);
            Check(!copy.All.Select(s => s.id).Intersect(profile.All.Select(s => s.id)).Any() &&
                  copy.All.SelectMany(ItemFields).SequenceEqual(profile.All.SelectMany(ItemFields)), "fresh IDs and stable order");
        }
        var archive = new Archive { profile = Profile.Default() };
        archive.profile.actions[0] = new Sector("futureAction", "保留图标", "private") { symbol = "star" };
        var pending = Archive.Import(Json.Write(archive)).actions[0];
        Check(pending.kind == "unassigned" && pending.name == "保留图标" && pending.symbol == "star" &&
              pending.target == "", "unknown local action");
        archive.profile.actions[1].id = archive.profile.actions[0].id.ToUpperInvariant();
        Invalid(() => Archive.Import(Json.Write(archive)));
        archive.profile = Profile.Default();
        archive.version = 8;
        Invalid(() => Archive.Import(Json.Write(archive)));
        archive.version = 5;
        Invalid(() => Archive.Import(Json.Write(archive)));
        Invalid(() => Archive.Import(Encoding.UTF8.GetBytes("{")));
        Invalid(() => Archive.Import(Array.Empty<byte>()));
    }

    private static void UnicodeTests()
    {
        string Repeat(string text, int n) => string.Concat(Enumerable.Repeat(text, n));
        var p = Profile.Default();
        p.actions[1] = new Sector("group");
        p.actions[1].children[0].name = Repeat("🌎", 128);
        p.actions[1].children[0].symbol = Repeat("e\u0301", 128);
        foreach (string name in new[] { Repeat("😀", 13), Repeat("😀", 24), Repeat("e\u0301", 24),
            Repeat("👩‍💻", 8), "开发𠮷野家" }) {
            p.name = name;
            var fromMac = Archive.Import(Json.Write(new Archive { platform = "macOS", profile = p }));
            var copy = Archive.Import(Archive.Export(fromMac));
            Check(copy.name == name && copy.actions[1].children[0].name == p.actions[1].children[0].name &&
                copy.actions[1].children[0].symbol == p.actions[1].children[0].symbol, "Unicode round trip preserves spelling");
            var saved = new Settings();
            saved.profiles.Add(copy);
            Check(Settings.Load(Json.Write(saved)).profiles[1].name == name, "Unicode settings reload");
        }
        p.name = Repeat("😀", 24);
        Check(ProfileText.UniqueName(p.name, new[] { p }) == Repeat("😀", 20) + " (2)", "whole emoji before suffix");
        p.name = Repeat("👩‍💻", 8);
        Check(ProfileText.UniqueName(p.name, new[] { p }) == Repeat("👩‍💻", 6) + " (2)", "keep joined emoji intact");
        foreach (string pair in new[] { "👍🏽", "🇭🇰", "✈️" }) {
            var prefix = Repeat("字", 19);
            p.name = prefix + pair + "123";
            Check(ProfileText.UniqueName(p.name, new[] { p }) == prefix + " (2)", "keep paired emoji intact");
        }
        p.name = "Café";
        Check(ProfileText.UniqueName("Cafe\u0301", new[] { p }) == "Cafe\u0301 (2)", "canonical name collision");
        foreach (string invalid in new[] { Repeat("😀", 25), Repeat("👩‍💻", 9), "line\u2028break", "bad\u202e" }) {
            p.name = invalid;
            Invalid(() => Archive.Import(Json.Write(new Archive { profile = p })));
            Invalid(() => Archive.Export(p));
        }
        p.name = "开发";
        p.actions[1].children[0].name += "x";
        Invalid(() => Archive.Export(p));
        var old = new Settings();
        old.Active.name = new string('a', 48);
        Check(Settings.Load(Json.Write(old)).Active.name == old.Active.name, "legacy local name remains readable");
    }

    private static void PollingTests()
    {
        uint? last = 0;
        int samples = 0;
        var polling = new TriggerPolling(() => { samples++; return last; });
        int Poll(uint now, bool paused = false, bool held = false, bool quick = false, int delay = 220) =>
            polling.Interval(paused, held, quick, delay, now);
        Check(Poll(29000) == 32 && Poll(29999) == 32 && samples == 1, "active polling limits idle queries");
        Check(Poll(30000) == 64 && Poll(30249) == 64 && samples == 2, "back off after 30 seconds");
        last = 30249;
        Check(Poll(30250) == 32, "resume after activity");
        last = 0;
        Check(Poll(32000) == 64 && Poll(32001, held: true) == 16, "hold immediately overrides idle");
        Check(Poll(32002, quick: true) == 16 && Poll(32003, delay: 199) == 32, "fast gestures never slow down");
        Check(Poll(32004, paused: true, held: true, quick: true) == 0 && samples == 4, "paused and fast paths skip idle query");
        last = null;
        Check(Poll(32005) == 32, "missing input timestamp uses normal polling");
        last = 34000;
        Check(Poll(33005) == 32, "future input timestamp is not idle");
        last = uint.MaxValue - 32000;
        Check(Poll(100) == 64, "tick counter wrap");
        Check(Poll(101, paused: true) == 0, "stop from idle");
        last = 101;
        Check(Poll(102) == 32, "resume samples immediately");
        last = 0;
        Check(Poll(50000) == 64, "idle before diagnosis");
        int beforeTrial = samples;
        Check(polling.Interval(false, false, false, 220, 50001, diagnosing: true) == 16 &&
            samples == beforeTrial, "a manual trial overrides idle without extra sampling");
        Check(Poll(50002) == 64, "trial completion restores idle policy immediately");
        Check(polling.Interval(true, false, false, 220, 50003, diagnosing: true) == 0,
            "suspension still wins during a manual trial");

        foreach (int button in new[] { 7, 8, 9 }) {
            int beforeMouse = samples;
            int Mouse(bool held = false, bool quick = false, bool trial = false, bool drag = false,
                      bool paused = false, int delay = 220) =>
                polling.Interval(paused, held, quick, delay, 51000, trial, button, drag);
            Check(Mouse() == 0 && Mouse(quick: true) == 0 && Mouse(delay: 100) == 0,
                "idle mouse listener needs no polling, including short holds and flicks");
            Check(Mouse(held: true) == 16 && Mouse() == 0 &&
                Mouse(trial: true) == 16 && Mouse() == 0 && beforeMouse == samples,
                "mouse hold and trial each wake and park without querying last input");
            Check(Mouse(paused: true, held: true, drag: true, trial: true) == 0,
                "suspension always stops mouse polling");
            Check(Mouse(drag: true) == 64 && Mouse(drag: true, quick: true) == 16 &&
                Mouse(drag: true, delay: 100) == 32 && Mouse() == 0,
                "optional file drag still polls Alt + left until disabled");
            last = 51000;
            Check(Poll(51001) == 32 && samples == beforeMouse + 2,
                "switching back to the keyboard rechecks activity");
            last = 0;
        }
    }

    private static void SettingsWriterTests()
    {
        var model = new Settings();
        for (int i = 1; i < 25; i++) model.profiles.Add(Profile.Default());
        model.Active.actions[1] = new Sector("group");
        model.Bind(@"C:\Demo\editor.exe", model.profiles[2].id);
        model.Install(Plugin.Read("Shared/Plugins/Developer.plugin.json"));
        model.plugins[0].bindings["editor"] = @"C:\Demo\editor.exe";
        model.plugins[0].enabled = true;
        string expected = Encoding.UTF8.GetString(Json.Write(model));
        var detached = model.Snapshot();
        model.Active.actions[1].children[0].name = "change";
        model.profiles[2].name = "new";
        model.rules[0].profileID = null;
        model.plugins[0].bindings.Clear();
        model.plugins[0].enabled = false;
        model.look.durationMS = 232;
        Check(Encoding.UTF8.GetString(Json.Write(detached)) == expected, "snapshot isolates mutable settings");
        var saved = new List<int>();
        var writer = new SettingsWriter(s => saved.Add(s.size), _ => { });
        for (int i = 0; i < 160; i++) {
            model.size = 260 + i % 19 * 10;
            writer.Mark(i);
        }
        Check(saved.Count == 0, "editing does not block on disk writes");
        Check(writer.Finish(model) == null && saved.SequenceEqual(new[] { model.size }), "flush latest burst on exit");
        writer.Finish(model);
        Check(saved.Count == 1, "no duplicate flush");
        Check(writer.Mark(300) == 250 && writer.Mark(1220) == 80 && writer.Mark(1300) == 0, "one second maximum debounce");
        writer.Submit(model);
        writer.Finish(model);
        Check(saved.Count == 2 && writer.Mark(1700) == 250, "new burst after autosave");

        using (var started = new System.Threading.ManualResetEventSlim(false))
        using (var release = new System.Threading.ManualResetEventSlim(false)) {
            saved.Clear();
            writer = new SettingsWriter(s => {
                started.Set();
                if (!release.Wait(5000)) throw new TimeoutException();
                saved.Add(s.size);
            }, _ => {});
            model.size = 260; writer.Mark(0); writer.Submit(model);
            Check(started.Wait(5000), "background write started");
            for (int i = 270; i <= 420; i += 10) {
                model.size = i;
                writer.Mark(i);
                writer.Submit(model);
            }
            release.Set();
            Check(writer.Finish(model) == null && saved.SequenceEqual(new[] { 260, 420 }), "slow disk keeps only the latest pending snapshot");
        }
        int failures = 0;
        writer = new SettingsWriter(s => { if (s.size == 420) throw new IOException(); }, ex => failures++);
        writer.Mark(0);
        Check(writer.Finish(model) is IOException && failures == 1, "errors reported");
        model.size = 330;
        writer.Mark(300);
        Check(writer.Finish(model) == null, "successful retry clears failure");
        Console.WriteLine("Settings replay: 160 changes, 1 write, latest snapshot survived.");
    }

    private static void SettingsFileTests()
    {
        string directory = Path.Combine(Path.GetTempPath(), "orbit-test-" + Guid.NewGuid().ToString("N"));
        string path = Path.Combine(directory, "settings.json");
        string backup = path + ".bak";
        bool Unexpected(string message) => throw new Exception("Unexpected recovery: " + message);
        try {
            var model = SettingsWriter.LoadFile(path, Unexpected);
            Check(model.profiles.Count == 1 && !Directory.Exists(directory), "first launch does not write defaults");
            for (int i = 0; i < 70; ++i) {
                var groups = Enumerable.Range(0, 8).Select(_ => new Sector("group") {
                    children = Enumerable.Range(0, 8).Select(n => new Sector("folder", "Downloads", "~/Downloads")).ToList()
                }).ToList();
                model.profiles.Add(new Profile("Wheel " + i, groups));
            }
            model.current = 70;
            model.Bind(@"C:\Demo\editor.exe", model.Active.id);
            SettingsWriter.SaveFile(path, model);
            var loaded = SettingsWriter.LoadFile(path, Unexpected);
            Check(loaded.profiles.Count == 71 && loaded.Active.actions[7].children[7].target == "~/Downloads" &&
                loaded.Resolve(@"C:\Demo\editor.exe") == loaded.Active, "reload settings beyond the old 40000-item quota");
            Check(!File.Exists(backup), "first save has no previous version");

            SettingsWriter.SaveFile(path, new Settings { size = 410 });
            Check(SettingsWriter.LoadFile(path, Unexpected).size == 410 && Settings.Load(File.ReadAllBytes(backup)).profiles.Count == 71,
                "replacement keeps last complete settings");
            var newest = new Settings { size = 380 };
            SettingsWriter.SaveFile(path, newest);
            Check(Settings.Load(File.ReadAllBytes(backup)).size == 410 && Directory.GetFiles(directory).Length == 2,
                "rotate a single backup without temporary files");
            File.SetLastWriteTimeUtc(path, new DateTime(2020, 1, 2, 3, 4, 6, DateTimeKind.Utc));
            DateTime savedAt = File.GetLastWriteTimeUtc(path);
            byte[] previous = File.ReadAllBytes(backup);
            SettingsWriter.SaveFile(path, newest.Snapshot());
            Check(File.GetLastWriteTimeUtc(path) == savedAt && File.ReadAllBytes(backup).SequenceEqual(previous),
                "an unchanged save preserves the primary and last distinct backup");
            Invalid(() => SettingsWriter.SaveFile(path, new Settings { current = 5 }));
            Check(Settings.Load(File.ReadAllBytes(path)).size == 380 && Settings.Load(File.ReadAllBytes(backup)).size == 410,
                "failed validation preserves both files");

            using (File.Open(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) {
                try { SettingsWriter.LoadFile(path, Unexpected); throw new Exception("Expected sharing violation"); }
                catch (IOException) { count++; }
            }
            File.WriteAllText(path, "{");
            byte[] knownGood = File.ReadAllBytes(backup);
            Invalid(() => SettingsWriter.SaveFile(path, newest));
            Check(File.ReadAllText(path) == "{" && File.ReadAllBytes(backup).SequenceEqual(knownGood),
                "autosave must not rotate a broken primary over the last good backup");
            Check(SettingsWriter.LoadFile(path, _ => false) == null && File.ReadAllText(path) == "{" &&
                Directory.GetFiles(directory).Length == 2, "declining recovery changes nothing");
            Check(SettingsWriter.LoadFile(path, _ => true).size == 410 && SettingsWriter.LoadFile(path, Unexpected).size == 410 &&
                Settings.Load(File.ReadAllBytes(backup)).size == 410, "restore a readable primary and retain the backup");
            Check(File.ReadAllText(Directory.GetFiles(directory, "settings.json.corrupt-*").Single()) == "{",
                "preserve corrupt primary for manual recovery");
            File.Delete(path);
            Invalid(() => SettingsWriter.SaveFile(path, new Settings { size = 400 }));
            Check(!File.Exists(path) && File.ReadAllBytes(backup).SequenceEqual(knownGood),
                "a missing primary with a backup requires consent before any save");
            Check(SettingsWriter.LoadFile(path, _ => true).size == 410 && File.Exists(path), "restore missing primary");
            SettingsWriter.SaveFile(path, new Settings { size = 370 });
            Check(SettingsWriter.LoadFile(path, Unexpected).size == 370 && Settings.Load(File.ReadAllBytes(backup)).size == 410,
                "editing after recovery backs up the restored settings");

            File.WriteAllText(path, "{}");
            File.WriteAllText(backup, "broken");
            Check(SettingsWriter.LoadFile(path, _ => false) == null && File.ReadAllText(path) == "{}" &&
                File.ReadAllText(backup) == "broken", "no implicit reset when both files are invalid");
            Check(SettingsWriter.LoadFile(path, _ => true).profiles.Count == 1 &&
                SettingsWriter.LoadFile(path, Unexpected).size == 330, "explicitly reset invalid settings");
            Check(Directory.GetFiles(directory, "*.corrupt-*").Select(File.ReadAllText).OrderBy(x => x, StringComparer.Ordinal)
                .SequenceEqual(new[] { "broken", "{", "{}" }), "keep every unreadable copy");
            File.Delete(backup);
            using (var file = File.Create(path)) file.SetLength(Settings.MaxBytes + 1);
            Check(SettingsWriter.LoadFile(path, _ => false) == null && new FileInfo(path).Length == Settings.MaxBytes + 1,
                "reject oversized primary without resetting it");
            Check(SettingsWriter.LoadFile(path, _ => true).size == 330 &&
                Directory.GetFiles(directory, "settings.json.corrupt-*").Any(name => new FileInfo(name).Length == Settings.MaxBytes + 1),
                "reset without backup preserves oversized primary");
            Check(Directory.GetFiles(directory, "*.tmp").Length == 0, "no temporary files after recovery");
        } finally {
            if (Directory.Exists(directory)) Directory.Delete(directory, true);
        }
    }


    private static void PrecisionTests()
    {
        var items = Profile.Default().actions;
        items[0] = new Sector("group");
        var aim = new Aim();
        void Up(double radius, long time) => aim.Track(items, 0, -radius / 330, radius, false, time);
        Up(110, 0);
        Check(aim.OpenAt == 250, "one deadline on parent entry");
        Up(118, 170);
        Check(aim.OpenAt == 250, "same sector keeps original deadline");
        Up(203, 180);
        Check(aim.OpenAt == null && aim.Index < 0, "outside parent clears deadline");
        Up(105, 1000);
        Check(aim.OpenAt == 1250, "fresh deadline");
        Check(aim.Branch == -1, "outside time does not count toward submenu dwell");
        Up(110, 1249);
        Check(aim.Branch == -1, "dwell restarts on reentry");
        Up(110, 1250);
        Check(aim.Branch == 0 && aim.OpenAt == null, "continuous dwell opens submenu once");
        items[0].children[0] = new Sector("unassigned", "旧电脑的编辑器");
        Up(201, 1300);
        Check(aim.Child == 0 && aim.Selected(items) == null, "pending leaf never commits");
        Up(0, 1400);
        items[0] = new Sector("unassigned", "旧电脑的编辑器");
        Up(108, 1500);
        Check(aim.Index == 0 && aim.Selected(items) == null, "pending sector never commits");
        items[0] = new Sector("terminal");
        Up(201, 1600);
        Check(aim.Selected(items).kind == "terminal", "unbounded direction still works");
        Up(54, 1700);
        foreach (var radius in new[] { 57, 58, 59, 55, 58 }) {
            Up(radius, 1800);
            Check(aim.Selected(items) == null, "hub jitter after cancellation");
        }
        Up(62, 1900);
        Check(aim.Index == 0, "intentional return");
        Up(57, 2000);
        Check(aim.Index == 0, "no early cancellation");
        for (int count = 3; count <= 8; count++) {
            for (int parent = 0; parent < count; ++parent) {
                double a = 2 * Math.PI * parent / count - Math.PI / 2;
                Check(Math.Abs(Aim.Bearing(parent, count, -1, 0) - a) < 1e-10, "parent arc");
                for (int leaf = 0; leaf < 5; ++leaf)
                    Check(Math.Abs(Aim.Bearing(parent, count, leaf, 5) - a - 2 * Math.PI * leaf / 5) < 1e-10,
                        "hub angle follows rotated child");
            }
        }
    }


    private static void WheelMotionTests()
    {
        int boundaries = 0, raw = 0, filtered = 0;
        for (int count = 3; count <= 8; count++) {
            var items = Enumerable.Range(0, count).Select(i => new Sector("folder")).ToList();
            for (int i = 0; i < count; i++) {
                foreach (var sign in new[] { -1, 1 }) {
                    double edge = (2*i + sign) * Math.PI / count - Math.PI / 2;
                    var aim = new Aim();
                    long sampleTime = 0;
                    int Sample(double offset) {
                        var a = edge + sign * offset/120;
                        double x = 120*Math.Cos(a)/330, y = 120*Math.Sin(a)/330;
                        aim.Track(items, x, y, 120, false, sampleTime++);
                        return Aim.Direction(x, y, count);
                    }
                    int last = Sample(-12);
                    Check(aim.Index == i, "initial direction");
                    foreach (double j in new[] { 1, -1, 2, -2, 1.5, -1.5, 2.5, -2.5, 3, -3 }) {
                        int old = aim.Index;
                        int next = Sample(j);
                        if (last != next) raw++;
                        if (old != aim.Index) filtered++;
                        last = next;
                    }
                    boundaries++;
                    Sample(6);
                    Check(aim.Index == (i + sign + count) % count, "intentional switch");
                    aim.Track(items, 0, 0, 0, false, 12);
                    Check(aim.Index < 0 && Sample(1) == aim.Index, "release into hub clears memory");
                }
            }
        }
        Check(boundaries == 66 && raw == 660 && filtered == 0, "jitter on 66 boundaries");
        var nested = Profile.Default().actions;
        nested[2] = new Sector("group");
        var outer = new Aim();
        double phase = Math.PI * 4 / nested.Count - Math.PI/2;
        void AimAt(double a, double r, int time) => outer.Track(nested, r*Math.Cos(a), r*Math.Sin(a), r*330, true, time);
        double boundary = phase + Math.PI/nested.Count;
        AimAt(boundary-.08, .36, 0);
        AimAt(boundary+.015, .36, 251);
        Check(outer.Branch == 2, "jitter does not reset dwell");
        double leafBoundary = phase + Math.PI/nested[2].children.Count;
        AimAt(leafBoundary-.06, .65, 260);
        AimAt(leafBoundary+.012, .65, 270);
        Check(outer.Child == 0, "rotated child jitter");
        AimAt(leafBoundary+.04, .65, 280);
        Check(outer.Child == 1, "rotated child switch");
        AimAt(phase, .50, 290);
        Check(outer.Child == -1 && outer.Selected(nested) == null, "neutral gap");
        outer.Track(nested, 0, -.35, 24, true, 300, 330, true);
        Check(outer.Index == -1 && outer.Branch == -1, "shifted edge guard");
        outer.Track(nested, 0, -.35, 30, true, 310, 330, true);
        Check(outer.Index == 0, "intentional edge move");
        outer.Track(nested, 0, -.55, 60, true, 320, 330, true);
        Check(outer.Index == -1, "overshooting edge cancels");
        Check(WheelMotion.Fit(330, 1.64, 1280, 720, 300) == 330, "center size stable");
        Check(Math.Abs(WheelMotion.Fit(330, 1.64, 1280, 720, 0) - 270.6) < .01, "compact edge size");
        Check(WheelMotion.Fit(440, 1.64, 500, 320, -10)*1.64 <= 311, "fit small work area");
        bool Flick(long ms, double dx = 100, double clearance = 320, bool same = true) =>
            WheelMotion.Flick(ms, dx, 0, 330, 1.64, clearance, same);
        Check(WheelMotion.FlickHint(330, 220).Contains("93 DIP") && WheelMotion.FlickHint(330, 220).Contains("55–220"), "quick hint defaults");
        Check(WheelMotion.FlickHint(260, 600).Contains("80 DIP") && WheelMotion.FlickHint(440, 600).Contains("55–280"), "quick hint limits");
        Check(Flick(55) && Flick(280) && !Flick(54) && !Flick(281), "quick time");
        Check(!Flick(100, 90) && !Flick(100, 102, 229) && !Flick(100, 110, 320, false), "quick safeguards");
        var settings = new Settings();
        Check(!settings.quickFlick, "opt-in flick");
        settings.quickFlick = true;
        Check(Settings.Load(Json.Write(settings)).quickFlick, "flick saved locally");
        Console.WriteLine("Boundary replay: {0} cases, raw {1}, stable {2}", boundaries, raw, filtered);
    }


    private static void WorkflowTests()
    {
        var draft = new WorkflowDraft();
        var key = draft.File.id;
        Check(Plugin.Identifier(key) && key != new WorkflowDraft().File.id, "unique generated plugin id");
        Check(draft.Problem() == null && draft.File.commands.Count == 1, "starter draft");
        var old = Plugin.Read("Shared/Plugins/Desk.plugin.json");
        draft = new WorkflowDraft(old);
        var top = draft.Current;
        Check(draft.File.revision == old.revision + 1 && top.id == old.commands[0].id, "revision and stable action ids");
        Check(draft.Move(0, 2) && top.steps[2].kind == "folder" && top.steps[1].kind == "terminal", "drop at destination");
        Check(old.commands[0].steps[0].kind == "folder", "editing keeps original untouched");
        Check(!draft.Move(-1, 0) && !draft.Move(0, 3) && !draft.Move(0, 0), "move bounds");
        draft.Move(0, 2);
        Check(draft.Problem().Contains("最后"), "trailing wait");
        draft.Move(2, 1);
        draft.AddStep("website");
        Check(draft.Problem().Contains("第 4 步"), "highlight step number");
        draft.Current.steps[3].value = "https://example.org";
        draft.AddStep("wait");
        draft.AddStep("application");
        var steps = draft.Current.steps;
        steps[1].value = "30000";
        steps[4].value = "30000";
        for (int i = 0; i < 3; i++) steps.Insert(5, new PluginStep { kind = "wait", value = "20001" });
        Check(draft.Problem().Contains("120 秒"), "combined wait limit");
        steps[4].value = "29997";
        Check(draft.Problem() == null, "wait boundary");
        steps.RemoveRange(5, 3);
        Invalid(() => draft.TrialStep(-1, null, _ => true));
        Invalid(() => draft.TrialStep(draft.Current.steps.Count, null, _ => true));
        Invalid(() => draft.TrialStep(5, null, _ => true));
        Invalid(() => draft.TrialStep(5, @"C:\Apps\demo.exe", _ => false));
        Check(draft.TrialStep(5, @"C:\Apps\demo.exe", _ => true).Target == @"C:\Apps\demo.exe" &&
            !draft.File.EditableSource().Contains("demo.exe"), "ephemeral trial application");
        var starter = WorkflowDraft.Workspace(@"C:\Demo 中文", @"C:\Tools\Code.exe");
        Check(starter.File.commands.Count == 3 && starter.Current.steps.Count == 2 &&
            starter.File.commands[1].steps.Single().value == starter.Current.steps[0].value &&
            starter.File.commands[2].steps.Single().kind == "projectTerminal", "workspace actions reuse one project");
        Check(starter.ProjectProblems(starter.Current.steps[0], null, _ => false, _ => false).Count() == 2,
            "report missing app and folder together");
        Check(!starter.ProjectProblems(starter.Current.steps[0], null, _ => true, _ => true).Any(),
            "valid workspace application and directory");

        var local = new WorkflowDraft();
        local.Current.steps.Clear();
        local.AddStep("application");
        local.AddStep("application");
        var first = local.Current.steps[0];
        Check(first.value != local.Current.steps[1].value, "new applications use distinct slots");
        local.Bindings[first.value] = @"C:\Apps\Code.exe";
        local.Current.steps[1] = WorkflowDraft.NewStep("script");
        Check(local.Problem() != null && local.TrialStep(0, null, _ => true).Target == @"C:\Apps\Code.exe",
            "single trial resolves saved binding despite another incomplete step");
        Check(local.TrialStep(0, @"C:\Apps\Other.exe", _ => true).Target == @"C:\Apps\Other.exe" &&
              local.Bindings[first.value] == @"C:\Apps\Code.exe", "trial override is ephemeral");
        first.kind = "projectApp";
        local.Project = @"D:\项目 Demo";
        local.Current.steps[1].value = "Write-Output 'ok'";
        local.Current.steps.Add(new PluginStep { kind = "projectTerminal", value = "" });
        Check(local.Problem() == null && local.File.LocalOnly, "editor accepts native project and scripts");
        Invalid(() => local.File.Export());
        Invalid(() => Plugin.Parse(Json.Write(local.File)));
        Invalid(() => new Settings().Install(local.File));
        foreach (var item in local.Current.steps) Invalid(() => item.Validate());
        Invalid(() => new PluginStep {kind = "script", value = "hello\u202e"}.Validate(true));
        Invalid(() => new PluginStep {kind = "script", value = new string('a',16385)}.Validate(true));
        Invalid(() => new PluginStep {kind = "scriptFile", value = @"C:\Bad.cmd"}.Validate(true));
        var saved = new Settings();
        saved.workflowDraft = local.SaveCopy();
        var resumed = WorkflowDraft.Resume(Settings.Load(Json.Write(saved)).workflowDraft);
        Check(resumed.File.revision == local.File.revision && resumed.Project == local.Project &&
              resumed.Bindings[first.value] == local.Bindings[first.value], "saved draft resumes without a revision bump");
        resumed.Current.steps.Clear();
        Check(saved.workflowDraft.manifest.commands[0].steps.Count == 3, "resume is detached");
        saved.Install(local.File, local);
        var restored = Settings.Load(Json.Write(saved)).plugins.Single();
        Check(!restored.enabled && restored.project == local.Project && restored.bindings[first.value] == @"C:\Apps\Code.exe",
            "local install persists only draft targets and remains disabled");
        restored.enabled = true;
        Check(restored.Plan(local.Current.id, _ => true)[0].Target == @"C:\Apps\Code.exe", "local project plan");
        var edited = new WorkflowDraft(restored.manifest, restored);
        edited.Bindings.Clear();
        Check(restored.bindings.Count == 1 && !local.Current.steps[1].Summary.Contains("Write-Output"),
              "edit cancellation and secret-free summaries");
        var effects = new List<string>();
        PluginFlow.Execute(new[] { draft.TrialStep(3, null, _ => false) }, a => effects.Add(a.target),
            System.Threading.CancellationToken.None).GetAwaiter().GetResult();
        Check(effects.SequenceEqual(new[] { "https://example.org" }), "single step only");
        Check(WorkflowDraft.NewStep("terminal", "~/Desktop").value == "~/Desktop", "preserve folder");
        Check(WorkflowDraft.NewStep("browser", "x").value == "", "clear unrelated fields");
        for (int n = 0; n < 36; n++) draft.AddStep("browser");
        Check(steps.Count == 32, "max steps");
        for (int n = 0; n < 36; n++) draft.RemoveStep(0);
        Check(steps.Count == 1, "min steps");
        for (int n = 0; n < 14; n++) draft.AddCommand();
        string id = draft.Current.id;
        Check(draft.File.commands.Count == 12 && draft.Problem() == null, "max actions and valid identifiers");
        Invalid(() => draft.LoadSource(Encoding.UTF8.GetBytes("{}")));
        Check(draft.Current.id == id, "broken source does not destroy edits");
        draft.LoadSource(Encoding.UTF8.GetBytes(draft.File.EditableSource()));
        Check(draft.Current.id == id, "retain selection on source toggle");
        for (int n = 0; n < 14; n++) draft.RemoveCommand();
        Check(draft.File.commands.Single() == draft.Current, "min actions");
        draft.Current.name = " ";
        Check(draft.Problem() != null, "reject empty action name");
    }


    private static void WheelHistoryTests()
    {
        var profile = Profile.Default();
        var original = new Sector("group", "目录");
        original.children[0] = new Sector("website", "文档", "https://example.org/") { symbol = "star" };
        profile.actions[1] = original;
        Check(WheelMotion.EditorHit(0, 0, 400, 5) == -1 && WheelMotion.EditorHit(0, -68, 400, 5) == -1 &&
              WheelMotion.EditorHit(0, -201, 400, 5) == -1, "hub and outside cancel editor drag");
        Check(WheelMotion.EditorHit(0, -200, 400, 5) == 0 && WheelMotion.EditorHit(0, -69, 400, 5) == 0,
              "editor drag includes rim and excludes neutral zone");
        for (int count = 3; count <= 8; count++) for (int i = 0; i < count; i++) {
            double angle = 2 * Math.PI * i / count - Math.PI / 2;
            Check(WheelMotion.EditorHit(120 * Math.Cos(angle), 120 * Math.Sin(angle), 380, count) == i,
                  "editor clockwise hit " + count + "/" + i);
        }
        var edits = new WheelHistory();
        int selected = 1;
        Sector group = null;
        Check(!edits.Swap(profile, group, ref selected, -1, 0) &&
              !edits.Swap(profile, group, ref selected, 2, 2) && !edits.CanUndo, "ignore cancelled drag");
        Check(edits.Duplicate(profile, group, ref selected) && selected == 2, "select clockwise duplicate");
        var copy = profile.actions[2];
        Check(copy.id != original.id && profile.All.Select(a => a.id).Distinct().Count() == profile.All.Count(),
              "fresh group and child ids");
        Check(copy.children[0].target == "https://example.org/" && copy.children[0].symbol == "star",
              "copy retains action fields");
        string copyID = copy.id;
        group = copy;
        selected = 0;
        foreach (var name in new[] { "A", "AB", "ABC" }) {
            edits.Record(profile, group, selected, "name");
            group.children[selected].name = name;
        }
        Check(original.children[0].name == "文档", "independent children");
        Check(edits.Swap(profile, group, ref selected, 0, 3) && selected == 3 &&
              group.children[3].name == "ABC", "nested swap selects moved action");
        profile.name = "Other name";
        Check(edits.Restore(profile, ref group, ref selected, false) && group == profile.actions[2] &&
              group.children[0].name == "ABC" && selected == 0 && profile.name == "Other name", "undo nested swap");
        Check(edits.Restore(profile, ref group, ref selected, false) && group.children[0].name == "文档",
              "coalesce typing");
        Check(edits.Restore(profile, ref group, ref selected, false) && group == null && profile.actions.Count == 5 &&
              selected == 1 && !edits.CanUndo, "undo duplicate at parent");
        Check(edits.Restore(profile, ref group, ref selected, true) && group.id == copyID &&
              group == profile.actions[2] && selected == 0, "redo preserves IDs and location");
        Check(edits.Duplicate(profile, group, ref selected) && selected == 1 && !edits.CanRedo, "branch after undo");
        while (group.children.Count < 8) edits.Duplicate(profile, group, ref selected);
        Check(!edits.Duplicate(profile, group, ref selected) && group.children.Count == 8, "duplicate respects capacity");
        var other = Profile.Default();
        Check(!edits.Restore(other, ref group, ref selected, false) && !edits.CanUndo && !edits.CanRedo &&
              other.actions.Count == 5, "history cannot cross profiles");
        group = null;
        selected = 0;
        for (int n = 0; n < 40; n++) {
            edits.Record(other, group, selected);
            other.actions[0].name = n.ToString();
        }
        int depth = 0;
        while (edits.Restore(other, ref group, ref selected, false)) depth++;
        Check(depth == 32 && other.actions[0].name == "7", "history bounded at 32 steps");
        edits.Reset();
        Check(!edits.CanRedo && !edits.CanUndo, "discard both stacks on plugin changes or close");
    }

    private static void SharedPluginTests()
    {
        using var fixture = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes("Shared/Fixtures/plugins.json"));
        foreach (var row in fixture.RootElement.EnumerateArray()) {
            var file = Plugin.Read("Shared/Plugins/Desk.plugin.json");
            var bytes = Encoding.UTF8.GetBytes(row.GetProperty("steps").GetRawText());
            var steps = Json.Read<List<PluginStep>>(bytes, Plugin.Limit);
            file.commands[0].steps = steps;
            if (!row.GetProperty("valid").GetBoolean()) {
                Invalid(() => Plugin.Parse(Json.Write(file)));
                Invalid(() => file.Steps("documents"));
                continue;
            }
            var installed = new InstalledPlugin { enabled = true, manifest = Plugin.Parse(file.Export()) };
            const string app = @"C:\Local\Editor.exe";
            if (file.Slots.Any()) installed.bindings["editor"] = app;
            var plan = installed.Plan("downloads", _ => true);
            Check(plan.Count == steps.Count && plan.Select((op, i) => op.Kind == steps[i].kind &&
                op.Delay == steps[i].Validate() && op.Target == (op.Kind == "application" ? app : steps[i].value))
                .All(ok => ok), "plugin fixture " + row.GetProperty("name").GetString());
        }
    }

    private static void WorkflowStopTests()
    {
        var step = new PluginStep { kind = "browser", value = "" };
        var open = new PluginOperation(step, null, null);
        step.kind = "folder";
        using var stop = new System.Threading.CancellationTokenSource();
        try {
            PluginFlow.Execute(new[] { open }, a => {
                Check(a.kind == "browser", "plan is a snapshot");
                stop.Cancel();
            }, stop.Token).GetAwaiter().GetResult();
            throw new Exception("final action ignored cancellation");
        } catch (OperationCanceledException) { Check(stop.IsCancellationRequested, "final step cancellation"); }
        var wait = new PluginOperation(new PluginStep { kind = "wait", value = "3000" }, null, null);
        using (var launching = new System.Threading.CancellationTokenSource()) {
            var gate = new System.Threading.Tasks.TaskCompletionSource<bool>();
            var progress = new List<int>();
            var launch = PluginFlow.ExecuteAsync(new[] { open, open }, _ => gate.Task, launching.Token,
                onStep: progress.Add);
            Check(!launch.IsCompleted && progress.SequenceEqual(new[] { 0 }), "wait for first application before advancing");
            launching.Cancel();
            gate.SetResult(true);
            try {
                launch.GetAwaiter().GetResult();
                throw new Exception("launch ignored cancellation");
            } catch (OperationCanceledException) {
                Check(launch.IsCanceled && progress.Count == 1, "stop while application starts");
            }
        }
        using var waiting = new System.Threading.CancellationTokenSource();
        var task = PluginFlow.Execute(new[] { wait, open }, _ => throw new Exception("unexpected dispatch"), waiting.Token);
        waiting.Cancel();
        try {
            task.GetAwaiter().GetResult();
            throw new Exception("wait ignored cancellation");
        } catch (OperationCanceledException) { Check(task.IsCanceled, "cancel pending timer"); }
        try {
            PluginFlow.Execute(new[] { open }, _ => throw new IOException("offline"),
                System.Threading.CancellationToken.None, 4).GetAwaiter().GetResult();
            throw new Exception("trial ignored failure");
        } catch (InvalidOperationException ex) {
            Check(ex.Message.Contains("第 5 步") && ex.InnerException is IOException, "trial step number");
        }
    }

    private static void PluginTests()
    {
        SharedPluginTests();
        WorkflowStopTests();
        var desk = Plugin.Read("Shared/Plugins/Desk.plugin.json");
        var dev = Plugin.Read("Shared/Plugins/Developer.plugin.json");
        Check(desk.commands.Count == 2 && dev.Slots.Single() == "editor", "plugin examples");
        string output = Environment.GetEnvironmentVariable("ORBIT_PLUGIN_OUTPUT");
        if (!string.IsNullOrEmpty(output)) File.WriteAllBytes(output, desk.Export());
        Check(Plugin.Parse(desk.Export()).commands[0].steps.Count == 3, "plugin round trip");
        Check(Plugin.Parse(Encoding.UTF8.GetBytes(dev.EditableSource())).commands[1].steps[0].value ==
            "https://github.com/powerless520/Vekori", "readable source preserves URL");
        var serialized = Encoding.UTF8.GetString(desk.Export());
        foreach (string bad in new[] {
            serialized.Replace("OrbitRingPlugin","OrbitRing"),
            serialized.Replace("\"revision\":1","\"revision\":0"),
            serialized.Replace("\"kind\":\"folder\"","\"kind\":\"shell\""),
            serialized.Replace("\"value\":\"350\"","\"value\":\"30001\""),
            serialized.Replace("\"value\":\"350\"","\"value\":\"-1\""),
            serialized.Replace("\"value\":\"350\"","\"value\":350"),
            serialized.Replace("\"kind\":\"wait\"","\"kind\":\"wait\",\"script\":\"not allowed\""),
            serialized.Replace("org.orbitring.desk","unsafe folder")
        }) Invalid(() => Plugin.Parse(Encoding.UTF8.GetBytes(bad)));
        foreach (string path in new[] {"./file", "/tmp", "C:/Test.exe", "~/private", "~/Downloads/.."})
            Invalid(() => new PluginStep { kind = "folder", value = path }.Validate());
        foreach (string address in new[] {"file:///tmp", "javascript:test", "https://me:secret@host/",
                                          "http://example.org", "https://bad\\path/"})
            Invalid(() => new PluginStep { kind = "website", value = address }.Validate());
        Invalid(() => new PluginStep { kind = "application", value = @"C:\test.exe" }.Validate());
        Invalid(() => Plugin.Parse(new byte[65537]));
        var badSteps = Plugin.Parse(desk.Export());
        badSteps.commands[0].steps.Add(new PluginStep { kind = "wait", value = "300" });
        Invalid(badSteps.Validate);
        badSteps.commands[0].steps = Enumerable.Repeat(new PluginStep { kind = "browser", value = "" }, 33).ToList();
        Invalid(badSteps.Validate);
        var model = new Settings();
        model.Install(dev);
        var installed = model.plugins[0];
        Check(!installed.enabled, "disabled at installation");
        Invalid(() => installed.Plan("work", _ => true));
        installed.enabled = true;
        var effects = new List<string>();
        var reference = dev.id + "/work";
        dev.commands[0].steps.Reverse();
        Invalid(() => PluginFlow.Run(model, reference, _ => true, s => effects.Add(s.kind),
            System.Threading.CancellationToken.None).GetAwaiter().GetResult());
        Check(effects.Count == 0, "missing binding cancels entire plan");
        installed.bindings["editor"] = @"C:\Local\Editor.exe";
        Invalid(() => installed.Plan("work", _ => false));
        Check(!Encoding.UTF8.GetString(dev.Export()).Contains("Editor.exe"), "bindings excluded");
        dev.commands[0].steps[1].value = "1";
        PluginFlow.Run(model, reference, _ => true, s => effects.Add(s.kind), System.Threading.CancellationToken.None)
            .GetAwaiter().GetResult();
        Check(effects.SequenceEqual(new[] {"terminal","application"}), "ordered workflow");
        var stop = new System.Threading.CancellationTokenSource();
        effects.Clear();
        try {
            PluginFlow.Run(model, reference, _ => true, s => { effects.Add(s.kind); stop.Cancel(); }, stop.Token)
                .GetAwaiter().GetResult();
            throw new Exception("missing cancellation");
        } catch (OperationCanceledException) { Check(effects.Count == 1, "cancel stops next step"); }
        effects.Clear();
        try {
            PluginFlow.Run(model, reference, _ => true, s => { effects.Add(s.kind); throw new IOException(); },
                System.Threading.CancellationToken.None).GetAwaiter().GetResult();
            throw new Exception("expected failure");
        } catch (InvalidOperationException) { Check(effects.Count == 1, "failed steps stop execution"); }
        model.Active.actions[0] = new Sector("plugin", "工作", reference);
        model.Active.actions[2] = new Sector("group");
        model.Active.actions[2].children[1] = new Sector("plugin","同一动作",reference);
        var copy = Settings.Load(Json.Write(model));
        Check(copy.plugins.Single().bindings["editor"] == installed.bindings["editor"], "local bindings persist");
        Check(Archive.Import(Archive.Export(model.Active)).PendingCount == 2, "profile carries no installed plugin");
        model.Install(dev);
        Check(!model.plugins[0].enabled && model.plugins[0].bindings.Count == 0, "replacement cannot retain consent");
        model.RemovePlugin(dev.id);
        Check(model.Active.PendingCount == 2, "uninstall restores pending slots");
        var old = new Settings { plugins = null };
        Check(Settings.Load(Json.Write(old)).plugins.Count == 0, "old configurations");
    }

    private static void ThemeTests()
    {
        var original = ThemeSpec.Read("Shared/PolarNight.theme.json");
        var fromWindows = ThemeSpec.Read("Shared/RoseGlass.theme.json");
        Check(fromWindows.theme == "glass" && fromWindows.tint == "pink" && fromWindows.durationMS == 220 &&
            fromWindows.soundTheme == "tactile" && !fromWindows.customRGB.HasValue && fromWindows.frostPercent == 54,
            "Windows shared theme");
        Check(original.theme == "neon" && original.motion == "spin" && original.durationMS == 190, "shared theme");
        Check(original.soundTheme == "synth" && original.ColorText == "#528BFF", "shared accent");
        var application = new Settings { look = original, volume = 0, sound = false };
        application.Bind(@"C:\test\editor.exe", application.Active.id);
        var saved = Settings.Load(Json.Write(application));
        Check(saved.look.customRGB == 0x528bff && saved.volume == 0 && !saved.sound, "theme persistence");
        var old = new Settings { look = null, volume = null, sound = false };
        var upgraded = Settings.Load(Json.Write(old));
        Check(upgraded.look.theme == "classic" && upgraded.volume == 42 && !upgraded.sound, "old settings");
        var bytes = original.Export();
        var json = Encoding.UTF8.GetString(bytes);
        foreach (string forbidden in new[] {"editor.exe","volume","profiles","rules","trigger","wav","target","paused"})
            Check(!json.Contains(forbidden), "theme privacy " + forbidden);
        Check(ThemeSpec.Import(bytes).customRGB == original.customRGB, "custom color round trip");
        var other = new ThemeSpec { theme = "glass", motion = "fade", soundTheme = "tactile",
                                    frostPercent = 54, durationMS = 220, tint = "pink" };
        string destination = Environment.GetEnvironmentVariable("ORBIT_THEME_OUTPUT");
        if (!string.IsNullOrEmpty(destination)) File.WriteAllBytes(destination, other.Export());
        foreach (var theme in ThemeSpec.Styles.Keys)
        foreach (var motion in ThemeSpec.Motion.Keys) {
            var copy = other.Copy();
            copy.theme = theme; copy.motion = motion;
            var roundTrip = ThemeSpec.Import(copy.Export());
            Check(roundTrip.theme == theme && roundTrip.motion == motion && roundTrip.ColorText == "#D83489", "mode round trip");
        }
        foreach (var invalid in new[] {
            new ThemeSpec { format = "OrbitRing" }, new ThemeSpec { version = 0 },
            new ThemeSpec { customRGB = -1 }, new ThemeSpec { customRGB = 0x1000000 },
            new ThemeSpec { theme = "unknown" }, new ThemeSpec { motion = "invalid" },
            new ThemeSpec { durationMS = 79 }, new ThemeSpec { durationMS = 321 },
            new ThemeSpec { frostPercent = 37 }, new ThemeSpec { frostPercent = 93 },
            new ThemeSpec { soundTheme = "unknown" }, new ThemeSpec { tint = null }
        }) Invalid(() => ThemeSpec.Import(Json.Write(invalid)));
        Invalid(() => ThemeSpec.Import(Archive.Export(Profile.Default())));
        Invalid(() => ThemeSpec.Import(new byte[ThemeSpec.MaxBytes + 1]));
        Invalid(() => ThemeSpec.Import(Encoding.UTF8.GetBytes("{")));
        foreach (SoundSlot slot in Enum.GetValues(typeof(SoundSlot))) {
            var sounds = ThemeSpec.Sounds.Keys.Select(tone => WaveClip.BuiltIn(slot, tone)).ToList();
            Check(!sounds[0].SequenceEqual(sounds[1]) && !sounds[1].SequenceEqual(sounds[2]), "distinct tones");
            foreach (var sound in sounds) {
                var loaded = WaveClip.Normalize(sound, slot);
                Check(loaded.SequenceEqual(sound), "WAV round trip");
                Check(WaveClip.Scale(loaded, 0).Skip(44).All(b => b == 0), "silence");
                Check(WaveClip.Scale(loaded, 100).SequenceEqual(sound), "full gain");
            }
        }
        var damaged = WaveClip.BuiltIn(SoundSlot.Open, "glass");
        damaged[20] = 3;
        Invalid(() => WaveClip.Normalize(damaged, SoundSlot.Open));
        var longClip = WaveClip.BuiltIn(SoundSlot.Confirm, "synth");
        Array.Resize(ref longClip, 44100*2+44);
        BitConverter.GetBytes(longClip.Length-8).CopyTo(longClip,4);
        BitConverter.GetBytes(longClip.Length-44).CopyTo(longClip,40);
        Check(WaveClip.Normalize(longClip, SoundSlot.Open).Length == longClip.Length, "one second allowed");
        Invalid(() => WaveClip.Normalize(longClip, SoundSlot.Hover));
        Invalid(() => WaveClip.Normalize(new byte[WaveClip.MaxBytes + 1], SoundSlot.Open));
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
