using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

[assembly: AssemblyTitle("Vekori · 维刻")]
[assembly: AssemblyProduct("Vekori · 维刻")]
[assembly: AssemblyVersion("3.1.1.0")]
[assembly: AssemblyFileVersion("3.1.1.0")]
[assembly: AssemblyInformationalVersion("3.1.1-dev")]

namespace OrbitRing
{
    internal sealed partial class Program : Application
    {
        private Settings settings;
        private Studio studio;
        private Forms.NotifyIcon tray;
        private System.Drawing.Icon trayIcon;
        private Monitor monitor;
        private SceneHotkeys sceneKeys;
        private CuePlayer audio;
        private bool checking;
        private SettingsWriter writer;
        private CancellationTokenSource bridge;
        private DispatcherTimer saveTimer;
        private readonly Stopwatch saveClock = Stopwatch.StartNew();
        private readonly string directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OrbitRing");

        [STAThread]
        public static int Main(string[] args)
        {
            bool test = args.Length == 1 && args[0] == "--self-test";
            string link = args.Length == 2 && args[0] == "--import-link" ? args[1] : null;
            if (args.Length != 0 && !test && link == null) return 1;
            if (link != null) {
                try {
                    if (!LinkRegistration.Enabled) throw new InvalidDataException("请先在「AI 助手 → 连接设置」注册导入链接。");
                    ImportLink.Decode(link);
                } catch (Exception e) { MessageBox.Show(e.Message, "Vekori · 链接无效"); return 1; }
            }
            bool owner;
            using (var mutex = new Mutex(true, test ? null : @"Local\OrbitRing.Desktop", out owner)) {
                if (!owner && link != null) {
                    try { return LinkResult(LocalBridge.Send(link)); }
                    catch (Exception) { MessageBox.Show("无法转交链接，请改用「粘贴并预览」。", "Vekori"); return 1; }
                }
                if (!owner) { MessageBox.Show("Vekori 已在运行，请从系统托盘打开。"); return 0; }
                var app = new Program { ShutdownMode = ShutdownMode.OnExplicitShutdown };
                if (test) return app.Smoke();
                try {
                    if (!app.Start()) return 0;
                    if (link != null) app.Dispatcher.BeginInvoke(new Action(() => LinkResult(app.studio.ReceiveLink(link))));
                    return app.Run();
                }
                catch (Exception error) { MessageBox.Show(error.Message, "Vekori"); return 1; }
                finally {
                    Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= app.DisplaySettingsChanged;
                    app.bridge?.Cancel();
                    app.monitor?.Dispose();
                    app.sceneKeys?.Dispose();
                    app.saveTimer?.Stop();
                    var error = app.writer?.Finish(app.settings);
                    if (error != null) MessageBox.Show("设置未能保存 · " + error.Message, "Vekori");
                    app.audio?.Dispose(); app.tray?.Dispose(); app.trayIcon?.Dispose();
                }
            }
        }

        // The tray follows the shell, independently of the monitor hosting the editor.
        private void DisplaySettingsChanged(object sender, EventArgs args)
        {
            if (Dispatcher.HasShutdownStarted) return;
            Dispatcher.BeginInvoke(new Action(() => {
                if (tray?.Visible != true) return;
                int pixels = Forms.SystemInformation.SmallIconSize.Width;
                if (trayIcon?.Width == pixels) return;
                var previous = trayIcon;
                tray.Icon = trayIcon = Native.ApplicationIcon(pixels);
                previous?.Dispose();
            }));
        }

        private static int LinkResult(string result)
        {
            if (result.StartsWith("+", StringComparison.Ordinal)) return 0;
            MessageBox.Show(result.Substring(1), "Vekori · 导入失败");
            return 1;
        }

        private void RefreshBridge()
        {
            if (!LinkRegistration.Enabled) {
                bridge?.Cancel();
                bridge = null;
            } else if (bridge == null) {
                bridge = new CancellationTokenSource();
                var stop = bridge.Token;
                _ = Task.Run(() => LocalBridge.Listen(link => Dispatcher.Invoke(() => studio.ReceiveLink(link)), stop));
            }
        }

        private bool Start()
        {
            string path = Path.Combine(directory, SettingsWriter.CurrentFile);
            settings = SettingsWriter.Open(directory, message =>
                MessageBox.Show(message, "Vekori · 恢复设置", MessageBoxButton.YesNo,
                    MessageBoxImage.Warning, MessageBoxResult.No) == MessageBoxResult.Yes);
            if (settings == null) return false;
            bool needsUpgrade = !settings.searchMigrated || !settings.windowMenuMigrated;
            WheelMenus.UpgradeDaily(settings);
            DesktopTools.Options = settings.tools;
            DesktopTools.terminalPath = settings.terminalPath;
            writer = new SettingsWriter(value => SettingsWriter.SaveFile(path, value), error => {
                if (!Dispatcher.HasShutdownStarted)
                    Dispatcher.BeginInvoke(new Action(() => studio.Note("无法保存设置 · " + error.Message)));
            });
            saveTimer = new DispatcherTimer(DispatcherPriority.Background);
            saveTimer.Tick += (s, e) => SubmitSettings();
            audio = new CuePlayer(settings, Path.Combine(directory, "Sounds"));
            studio = new Studio(settings, audio, Save, CheckUpdate, next => {
                // Drain delayed edits before rotating the on-disk backup. Publish to the UI only on success.
                saveTimer.Stop();
                var error = writer.Finish(settings);
                if (error != null) throw error;
                if (!File.Exists(path)) SettingsWriter.SaveFile(path, settings);
                SettingsWriter.SaveFile(path, next);
            });
            studio.ImportSaved = () => { monitor?.Refresh(); RefreshBindings(); };
            studio.BridgeChanged = RefreshBridge;
            studio.Closing += (s, e) => SubmitSettings();
            MainWindow = studio;
            sceneKeys = new SceneHotkeys(studio, settings);
            studio.Hotkeys = sceneKeys;
            sceneKeys.Search = OpenSearch;
            studio.PreviewKeyDown += (s, e) => {
                if (e.OriginalSource is DesktopTools.ChordBox) return;
                if (e.Key == System.Windows.Input.Key.K && System.Windows.Input.Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Control) {
                    e.Handled = true;
                    OpenSearch(Native.GetForegroundWindow());
                }
            };
            var menu = new Forms.ContextMenuStrip();
            menu.Items.Add("打开 Vekori", null, (s, e) => ShowEditor());
            menu.Items.Add("超级搜索…", null, (s, e) => Dispatcher.BeginInvoke(new Action(() => OpenSearch(Native.GetForegroundWindow()))));
            var pause = menu.Items.Add("暂停", null, (s, e) => studio.TogglePause());
            var diagnose = menu.Items.Add("试按触发键…", null, (s, e) => {
                if (!monitor.Diagnosing) {
                    string key = TriggerBinding.Labels[settings.trigger];
                    if (MessageBox.Show("点击确定后，在 12 秒内切到目标应用，单独按住「" + key + "」约 " +
                        settings.delay + " 毫秒再松开。试按期间不执行轮盘动作，按键仍传给目标应用。", "试按触发键",
                        MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
                    sceneKeys.Diagnosing = true;
                    sceneKeys.Refresh();
                }
                monitor.Diagnose(result => {
                    sceneKeys.Diagnosing = false;
                    sceneKeys.Refresh();
                    studio.RecordProbe(result);
                    studio.Note(result);
                    tray.ShowBalloonTip(5000, "Vekori · 试按结果", result, Forms.ToolTipIcon.Info);
                });
            });
            projectWheel = new ProjectWheelSelection(directory);
            var projects = new Forms.ToolStripMenuItem("项目轮盘");
            var profiles = new Forms.ToolStripMenuItem("默认轮盘");
            menu.Items.Add(profiles);
            menu.Items.Add(projects);
            menu.Opening += (s, e) => {
                UpdateProjectMenu(projects);
                diagnose.Text = monitor.Diagnosing ? "取消试按" : "试按触发键…";
                pause.Text = settings.paused ? "恢复监听" : "暂停监听";
                profiles.DropDownItems.Clear();
                foreach (var profile in settings.profiles) {
                    var entry = new Forms.ToolStripMenuItem(profile.name) { Checked = profile == settings.DefaultProfile };
                    entry.Click += (sender, args) => studio.SetDefault(profile);
                    profiles.DropDownItems.Add(entry);
                }
            };
            menu.Items.Add("检查更新", null, (s, e) => CheckUpdate());
            menu.Items.Add("我的场景", null, (s, e) => { ShowEditor(); studio.ShowScenes(); });
            menu.Items.Add("脚本管理", null, (s, e) => { ShowEditor(); studio.ShowScripts(); });
            menu.Items.Add("划词工具…", null, (s,e) => DesktopTools.Guard(() => DesktopTools.TextPanel()));
            menu.Items.Add("效率工具", null, (s,e) => DesktopTools.Guard(DesktopTools.SettingsWindow));
            menu.Items.Add("剪贴板历史", null, (s,e) => DesktopTools.Guard(()=>DesktopTools.ShowHistory(false)));
            menu.Items.Add("最近截图", null, (s,e) => DesktopTools.Guard(()=>DesktopTools.ShowHistory(true)));
            menu.Items.Add("插件管理", null, (s, e) => { ShowEditor(); studio.ShowPlugins(); });
            var stopFlow = menu.Items.Add("停止工作流", null, (s, e) => studio.StopPlugin());
            menu.Opening += (s, e) => {
                stopFlow.Text = studio.SceneRunning ? "停止场景" : "停止工作流";
                stopFlow.Enabled = studio.PluginRunning;
            };
            menu.Items.Add("退出", null, (s, e) => {
                studio.StopPlugin();
                studio.Exiting = true; tray.Visible = false; Shutdown();
            });
            trayIcon = Native.ApplicationIcon(Forms.SystemInformation.SmallIconSize.Width);
            tray = new Forms.NotifyIcon {
                Text = "Vekori · 维刻 " + Product.Version, ContextMenuStrip = menu,
                Icon = trayIcon,
                Visible = true
            };
            tray.DoubleClick += (s, e) => ShowEditor();
            Microsoft.Win32.SystemEvents.DisplaySettingsChanged += DisplaySettingsChanged;
            monitor = new Monitor(settings, audio, () => studio.Busy || Snip.Active || DesktopTools.SearchActive, DispatchAction) {
                Projects = projectWheel, ProjectFinished = DispatchProject, SessionActivityChanged = RefreshBindings
            };
            studio.Timing = monitor.Timing;
            studio.StartProbe = () => diagnose.PerformClick();
            studio.RecheckListener = monitor.RecheckListener;
            studio.Probing = () => monitor.Diagnosing;
            studio.ListenerStatus = () => monitor.ListenerStatus;
            ShowEditor();
            DesktopTools.Save = Save;
            DesktopTools.Notify = message => tray.ShowBalloonTip(2500,"Vekori",message,Forms.ToolTipIcon.Info);
            ProjectWindows.Start(settings, () => !studio.PluginRunning && !studio.Exiting);
            DesktopLayouts.Start(directory, () => !settings.paused && !DesktopTools.Session.Suspended,
                () => !studio.PluginRunning && !studio.Exiting && !studio.SceneBlocked && !Snip.Active);
            Exit += (_, e) => DesktopLayouts.Cancel();
            DesktopTools.Init(studio,settings.tools);
            sceneKeys.Attach();
            if (needsUpgrade) Save();
            RefreshBridge();
            return true;
        }

        private void OpenSearch(IntPtr original) => OpenSearch(original, "all");

        private void OpenSearch(IntPtr original, string scope)
        {
            if (studio.SceneBlocked || studio.PluginRunning || Snip.Active || sceneKeys.Diagnosing || studio.Exiting) return;
            var profile = settings.Resolve(Native.ExecutableFor(original));
            DesktopTools.Guard(() => DesktopTools.Search(settings, profile, scope ?? "all", item => DispatchAction(item, original),
                page => { ShowEditor(); studio.SearchPage(page); }, original));
        }

        private void DispatchAction(Sector item, IntPtr original)
        {
            var session = DesktopTools.Session.Token;
            Dispatcher.BeginInvoke(new Action(async () => {
                if (session.IsCancellationRequested || studio.Exiting) return;
                try {
                    if (item.kind == "search") OpenSearch(original, item.searchScope);
                    else if (item.kind == "layoutRef") DesktopLayouts.Run(item.target);
                    else if (item.kind == "plugin") studio.RunPlugin(item.target, original);
                    else if (item.kind == LocalScript.Reference) studio.RunScript(item.target, original: original);
                    else if (item.kind == "scene") studio.RunScene(item.target, original);
                    else if (item.kind == "shortcut") {
                        if (!Chord.Valid(item.target)) throw new InvalidOperationException("请先录制组合键。");
                        DesktopTools.Send(original, item.target, requireFocus: true);
                    }
                    else if (item.kind == "utility" || ColorTools.IsTool(item.kind)) DesktopTools.Run(item, original);
                    else if (!await Native.Run(item, original, settings.terminalPath))
                        DesktopTools.Notify("已请求打开「" + item.Label + "」，未确认窗口切到前台。");
                }
                catch (Exception error) {
                    tray.ShowBalloonTip(2800, "Vekori · " + item.Label, error.Message, Forms.ToolTipIcon.Warning);
                }
            }));
        }

        private void ShowEditor()
        {
            studio.Show(); studio.WindowState = WindowState.Normal; studio.Activate();
        }

        private void RefreshBindings()
        {
            sceneKeys?.Refresh();
            DesktopLayouts.RefreshWatcher();
        }

        private void Save()
        {
            DesktopTools.terminalPath = settings.terminalPath;
            monitor?.Refresh();
            RefreshBindings();
            int delay = writer.Mark(saveClock.ElapsedMilliseconds);
            saveTimer.Stop();
            if (delay == 0) SubmitSettings();
            else {
                saveTimer.Interval = TimeSpan.FromMilliseconds(delay);
                saveTimer.Start();
            }
        }

        private void SubmitSettings()
        {
            saveTimer.Stop();
            writer.Submit(settings);
        }

        private async void CheckUpdate()
        {
            if (checking) return;
            checking = true;
            studio.Note("正在检查 GitHub Releases…");
            try {
                using (var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
                using (var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(12) })
                using (var request = new HttpRequestMessage(HttpMethod.Head, Product.Releases + "latest")) {
                    request.Headers.UserAgent.ParseAdd("Vekori/" + Product.Version);
                    using (var result = await client.SendAsync(request)) {
                        var location = result.Headers.Location;
                        Version latest = Product.ReleaseVersion(location);
                        if (latest == null || (int)result.StatusCode < 300 || (int)result.StatusCode >= 400)
                            throw new InvalidDataException();
                        if (latest > Version.Parse(Product.Version)) {
                            if (MessageBox.Show("发现 Vekori " + latest + "，打开 GitHub 发布页？", "Vekori",
                                MessageBoxButton.YesNo) == MessageBoxResult.Yes) Process.Start(new ProcessStartInfo(location.AbsoluteUri) { UseShellExecute = true });
                        } else MessageBox.Show("当前为最新版本 " + Product.Version, "Vekori");
                    }
                }
            } catch { MessageBox.Show("暂时无法检查版本，请稍后再试。", "Vekori"); }
            finally { checking = false; studio.Note("Vekori " + Product.Version); }
        }

        private int Smoke()
        {
            int code = 1;
            try {
                string expected = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_ENGINE");
                if (!string.IsNullOrEmpty(expected) && expected != (RustCore.Enabled ? "rust" : "native"))
                    throw new InvalidDataException("Unexpected gesture engine");
                string expectedStep = Environment.GetEnvironmentVariable("ORBITRING_EXPECT_STEP");
                if (RustCore.Enabled && !string.IsNullOrEmpty(expectedStep) &&
                    (RustCore.InPlace ? "ref" : "value") != expectedStep)
                    throw new InvalidDataException("Unexpected gesture ABI path");
                var config = new Settings();
                WheelMenus.UpgradeDaily(config);
                if (config.Active.actions.Count != 6 || config.Active.actions[3].kind != "search")
                    throw new InvalidDataException("Missing daily search sector");
                var sample = Profile.Default();
                sample.name = "开发 👩‍💻";
                sample.actions[0] = new Sector("application", "本机", @"C:\Program Files\Example.exe");
                var restored = Archive.Import(Archive.Export(sample));
                if (restored.name != sample.name || restored.id == sample.id ||
                    restored.actions[0].kind != "unassigned" || restored.actions[0].target.Length != 0)
                    throw new InvalidDataException("Portable profile smoke test failed");
                var check = new Aim();
                check.Track(config.Active.actions, 0, -.35, 115, false, 0);
                if (check.Selected(config.Active.actions) != config.Active.actions[0])
                    throw new InvalidDataException("Gesture smoke test failed");
                var silent = new CuePlayer(config, null);
                var test = new Studio(config, silent, () => {}, () => {});
                MainWindow = test;
                test.Loaded += (s, e) => Dispatcher.BeginInvoke(new Action(async () => {
                    try {
                        test.UpdateLayout();
                        Snapshot(test, "windows-preview.png");
                        var original = config.Active.actions[0];
                        ClickEditorButton(test, "复制分区");
                        if (config.Active.actions.Count != 7 || config.Active.actions[1].id == original.id ||
                            config.Active.actions[1].kind != original.kind)
                            throw new InvalidDataException("Editor duplication failed");
                        var copyID = config.Active.actions[1].id;
                        ClickEditorButton(test, "撤销");
                        if (config.Active.actions.Count != 6) throw new InvalidDataException("Editor undo failed");
                        ClickEditorButton(test, "重做");
                        if (config.Active.actions[1].id != copyID) throw new InvalidDataException("Editor redo failed");
                        test.UpdateLayout();
                        var wheel = FindEditorControl<Dial>(test, d => d.Exchange != null);
                        if (wheel == null) throw new InvalidDataException("Editor drag handler not connected");
                        wheel.Exchange(1, 4);
                        if (config.Active.actions[4].id != copyID) throw new InvalidDataException("Editor swap failed");
                        ClickEditorButton(test, "撤销");
                        Snapshot(test, "windows-history.png");
                        ClickEditorButton(test, "撤销");
                        test.Close();
                        if (test.HasWorkspace || test.IsVisible) throw new InvalidDataException("Hidden editor kept its workspace");
                        test.SetDefault(config.Active);
                        if (test.HasWorkspace) throw new InvalidDataException("Tray change rebuilt hidden editor");
                        test.Show();
                        if (!test.HasWorkspace) throw new InvalidDataException("Editor failed to restore workspace");
                        Snapshot(test, "windows-restored.png");
                        test.ShowPreferences();
                        Snapshot(test, "windows-preferences.png");
                        config.trigger = 8;
                        config.continuous = true;
                        test.ShowPreferences();
                        Snapshot(test, "windows-gestures.png");
                        config.trigger = 0;
                        config.continuous = false;
                        var work = Profile.Default(); work.name = "开发工具";
                        config.profiles.Add(work);
                        config.Bind(@"C:\SampleApps\Code.exe", work.id);
                        config.Bind(@"C:\SampleApps\Game.exe", null);
                        config.current = 1;
                        test.ShowRules();
                        Snapshot(test, "windows-rules.png");
                        test.ShowBrowser();
                        Snapshot(test, "windows-browser.png");
                        var browsers = Native.Browsers();
                        File.WriteAllText("windows-browser-count.txt", browsers.Count.ToString());
                        foreach (var browser in browsers) {
                            if (!File.Exists(browser.Path) || Browser.Resolve(browsers, browser.Path) == null)
                                throw new InvalidDataException("Invalid browser registration");
                        }
                        var handle = new System.Windows.Interop.WindowInteropHelper(test).Handle;
                        if (!Native.IsStudioWindow(handle) || Native.IsStudioWindow(IntPtr.Zero))
                            throw new InvalidDataException("Studio window identity check failed");
                        var auxiliary = new Window { Owner = test, ShowActivated = false };
                        try {
                            var other = new System.Windows.Interop.WindowInteropHelper(auxiliary).EnsureHandle();
                            if (Native.IsStudioWindow(other)) throw new InvalidDataException("Auxiliary window accepted");
                            test.IsEnabled = false;
                            if (Native.IsStudioWindow(handle)) throw new InvalidDataException("Disabled editor accepted");
                        } finally { test.IsEnabled = true; auxiliary.Close(); }
                        var own = Native.ExecutableFor(handle);
                        if (own == null || !File.Exists(own)) throw new InvalidDataException("Cannot resolve test window");
                        if (Native.FindApplicationWindow(own) == IntPtr.Zero ||
                            Native.FindApplicationWindow(Path.Combine(Path.GetTempPath(), "missing", Path.GetFileName(own))) != IntPtr.Zero)
                            throw new InvalidDataException("Window lookup must match the full executable path");
                        var cmd = Path.Combine(Environment.SystemDirectory, "cmd.exe");
                        var terminal = Terminal.StartInfo(cmd, Environment.SystemDirectory, handle);
                        if (terminal.WorkingDirectory != Environment.SystemDirectory || terminal.UseShellExecute ||
                            terminal.Arguments != "/D" || Terminal.StartInfo(null, "", handle).WorkingDirectory != Native.Expand("~"))
                            throw new InvalidDataException("Terminal directory selection failed");
                        var custom = Terminal.StartInfo(own, Environment.SystemDirectory, handle);
                        if (custom.FileName != own || custom.Arguments != "" || custom.UseShellExecute)
                            throw new InvalidDataException("Custom terminal selection failed");
                        config.Bind(own, work.id);
                        if (config.Resolve(own) != work) throw new InvalidDataException("Incorrect test app route");
                        config.Bind(own, null);
                        if (config.Resolve(own) != null) throw new InvalidDataException("Exclusion ignored");
                        foreach (var mode in ThemeSpec.Styles.Keys) {
                            config.look.theme = mode;
                            config.look.tint = mode == "neon" ? "blue" : "violet";
                            test.ShowAppearance();
                            Snapshot(test, "windows-theme-" + mode + ".png");
                        }
                        test.ShowAudio();
                        Snapshot(test, "windows-audio.png");
                        config.Install(Plugin.Read("Shared/Plugins/Desk.plugin.json"));
                        var developer = Plugin.Read("Shared/Plugins/Developer.plugin.json");
                        config.Install(Plugin.Parse(developer.Export()));
                        var demo = config.plugins.Single(p => p.manifest.id == developer.id);
                        demo.enabled = true;
                        var plan = demo.Plan("project", _ => false);
                        if (plan.Count != 3 || plan[1].Delay != 300 || plan[2].Kind != "website")
                            throw new InvalidDataException("Plugin preflight smoke test failed");
                        demo.enabled = false;
                        config.plugins[0].enabled = true;
                        test.ShowPlugins();
                        Snapshot(test, "windows-plugins.png");
                        var editor = test.WorkflowWindow(config.plugins[0].manifest);
                        editor.Show();
                        Snapshot(editor, "windows-workflow.png");
                        ClickEditorButton(editor, "删除");
                        ClickEditorButton(editor, "撤销删除");
                        ClickEditorButton(editor, "编辑 JSON");
                        ClickEditorButton(editor, "返回表单");
                        editor.Close();
                        var local = new WorkflowDraft();
                        local.Current.steps.Clear();
                        local.AddStep("application");
                        local.Bindings[local.Current.steps[0].value] = own;
                        local.AddStep("script");
                        local.Current.steps[1].value = "Write-Output 'Vekori'";
                        config.workflowDraft = local.SaveCopy();
                        editor = test.WorkflowWindow(config.workflowDraft.manifest);
                        editor.Show();
                        Snapshot(editor, "windows-workflow-app.png");
                        ClickEditorButton(editor, "↓");
                        ClickEditorButton(editor, "↑");
                        ClickEditorButton(editor, "删除");
                        Snapshot(editor, "windows-workflow-script.png");
                        ClickEditorButton(editor, "撤销删除");
                        ClickEditorButton(editor, "保存草稿");
                        editor.Close();
                        if (config.workflowDraft.manifest.revision != local.File.revision ||
                            config.workflowDraft.bindings["editor"] != own || config.workflowDraft.enabled)
                            throw new InvalidDataException("Workflow draft changed on resume");
                        config.workflowDraft = null;
                        ClickEditorButton(test, "场景");
                        Snapshot(test, "windows-scenes.png");
                        var scene = new Scene { recipe = SceneRecipe.Templates()[0] };
                        var sceneEditor = test.SceneWindow(scene.Snapshot());
                        sceneEditor.Show();
                        Snapshot(sceneEditor, "windows-scene-editor.png");
                        ClickEditorButton(sceneEditor, "＋ 添加步骤");
                        if (scene.recipe.steps.Count != 3) throw new InvalidDataException("Scene draft leaked");
                        sceneEditor.Close();
                        var longScene = new Scene { recipe = new SceneRecipe { name = "九步测试" } };
                        for (int i = 0; i < 8; i++) longScene.recipe.steps.Add(WorkflowDraft.NewStep("browser"));
                        var extended = test.SceneWindow(longScene);
                        extended.Show();
                        ClickEditorButton(extended, "插入");
                        ClickEditorButton(extended, "复制");
                        ClickEditorButton(extended, "停用");
                        if (longScene.recipe.steps.Count != 10 || !longScene.recipe.steps[0].disabled ||
                            longScene.recipe.steps[1].disabled || longScene.Plan(_ => true).Count != 9)
                            throw new InvalidDataException("Long scene editing failed");
                        Snapshot(extended, "windows-scene-long.png");
                        extended.Close();
                        config.scenes.Add(scene);
                        test.ShowScenes();
                        ClickEditorButton(test, "AI 助手");
                        Snapshot(test, "windows-assistant.png");
                        var promptMode = FindEditorControl<System.Windows.Controls.ComboBox>(test, b => b.Items.Count == 4);
                        if (promptMode == null) throw new InvalidDataException("Missing prompt selector");
                        for (int i = 1; i <= 3; i++) {
                            promptMode.SelectedIndex = i;
                            var prompt = FindEditorControl<System.Windows.Controls.TextBox>(test, b => b.IsReadOnly);
                            if (prompt == null || !prompt.Text.Contains(i == 1 ? "OrbitRingScene" : "OrbitRing v7"))
                                throw new InvalidDataException("Missing assistant prompt");
                        }
                        var input = FindEditorControl<System.Windows.Controls.TextBox>(test, b => !b.IsReadOnly && b.MaxLength == Archive.Limit);
                        input.Text = "{}";
                        ClickEditorButton(test, "校验并预览");
                        if (config.scenes.Count != 1 || config.profiles.Count != 2)
                            throw new InvalidDataException("Rejected AI configuration changed the model");
                        input.Text = SceneRecipe.Templates()[1].Export();
                        _ = Dispatcher.BeginInvoke(new Action(() => {
                            var preview = test.OwnedWindows.Cast<Window>().FirstOrDefault(w => w.Title == "场景预览与编辑");
                            if (preview == null) return;
                            ClickEditorButton(preview, "保存场景");
                            if (preview.IsVisible) preview.Close();
                        }), DispatcherPriority.ApplicationIdle);
                        ClickEditorButton(test, "校验并预览");
                        if (config.scenes.Count != 2 || config.scenes[1].shortcut != 0 || config.scenes[1].copyText)
                            throw new InvalidDataException("Imported scene did not save with safe defaults");
                        Snapshot(test, "windows-scene-detail.png");
                        await CheckSceneInteractions(test, config);
                        await CheckSceneDelivery(test, config);
                        await CheckScriptLibrary(test, config);
                        CheckFailureDialog(test);
                        CheckWindowEditor(test, config);
                        MarkupWindow.CheckEditing();
                        await CheckTriggerTimer();
                        await CheckCapturePixels();
                        await CheckDelayedCaptureInterruption();
                        await CaptureUI.CheckReaderLifecycle();
                        var popup = new Overlay(config.Active.actions, config, false, silent, choice => {});
                        popup.Show(); popup.UpdateLayout(); popup.Complete(false);
                        var nested = Profile.Default().actions;
                        nested[1] = new Sector("group", "常用目录");
                        nested[1].children[1] = new Sector("unassigned", "旧项目");
                        var preview = new Overlay(nested, config, true, silent, choice => {
                            if (choice != null) throw new InvalidDataException("Preview committed an action");
                        });
                        preview.Show();
                        var dial = (Dial)preview.Content;
                        dial.Update(new Aim { Index = 1, Branch = 1, Child = 1 });
                        Snapshot(preview, "windows-precision.png");
                        preview.Complete(false);
                        code = 0;
                    } catch (Exception ex) { File.WriteAllText("smoke-error.txt", ex.ToString()); }
                    finally { test.Exiting = true; Shutdown(); }
                }));
                test.Show(); Run(); return code;
            } catch (Exception ex) { File.WriteAllText("smoke-error.txt", ex.ToString()); return 1; }
        }

        // Use a real WPF dispatcher without installing hooks or injecting input.
        private static async Task CheckTriggerTimer()
        {
            var policy = new TriggerPolling(() => 0u);
            var timer = new DispatcherTimer();
            var tick = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            timer.Tick += (_, __) => tick.TrySetResult(true);
            void Apply(bool held = false, bool trial = false, bool drag = false, bool paused = false) =>
                Monitor.Schedule(timer, policy.Interval(paused, held, true, 220, 50000, trial, 8, drag));
            try {
                Apply();
                if (timer.IsEnabled) throw new InvalidDataException("Idle mouse timer is running");
                Apply(held: true);
                if (timer.Interval.TotalMilliseconds != 16 || await Task.WhenAny(tick.Task, Task.Delay(3000)) != tick.Task)
                    throw new InvalidDataException("Mouse hold did not wake the timer");
                Apply();
                if (timer.IsEnabled) throw new InvalidDataException("Mouse release kept polling");
                Apply(trial: true);
                if (!timer.IsEnabled) throw new InvalidDataException("Trial did not resume polling");
                Apply(paused: true, trial: true);
                if (timer.IsEnabled) throw new InvalidDataException("Suspend kept polling");
                Apply(drag: true);
                if (!timer.IsEnabled) throw new InvalidDataException("File drag needs polling");
            } finally { timer.Stop(); }
        }

        private static async Task CheckDelayedCaptureInterruption()
        {
            // Simulate session notifications during the countdown, before any screen is read.
            var options = DesktopTools.Options;
            int previous = options.captureDelay;
            try {
                options.captureDelay = 5;
                Snip.Begin("copy");
                if (!Snip.Active) throw new InvalidDataException("Delayed selection did not start");
                DesktopTools.UpdateSession(true, false);
                if (Snip.Active) throw new InvalidDataException("Lock did not cancel delayed selection");
                Snip.Begin("copy");
                if (Snip.Active) throw new InvalidDataException("Selection started while locked");
                DesktopTools.UpdateSession(false, false);
                Snip.Begin("copy");
                await Task.Yield();
                if (!Snip.Active) throw new InvalidDataException("Old cancellation closed a new selection");
                DesktopTools.UpdateSession(false, true);
                if (Snip.Active) throw new InvalidDataException("Sleep did not cancel delayed selection");
            } finally {
                options.captureDelay = previous;
                DesktopTools.UpdateSession(false, false);
            }
        }

        private static async Task CheckCapturePixels()
        {
            // Exercise both thread boundaries without capturing the desktop or needing an OCR language pack.
            var image = await Task.Run(() => {
                using (var bitmap = new System.Drawing.Bitmap(3, 2)) {
                    bitmap.SetPixel(0, 0, System.Drawing.Color.Red);
                    bitmap.SetPixel(2, 1, System.Drawing.Color.Blue);
                    return CaptureUI.ImageOf(bitmap);
                }
            });
            if (!image.IsFrozen || image.PixelWidth != 3 || image.PixelHeight != 2)
                throw new InvalidDataException("Invalid screenshot snapshot");
            var crop = await Task.Run(() => Snip.Crop(image, new Int32Rect(1, 0, 2, 2)));
            var cropped = CaptureUI.OcrPixels(crop);
            if (!crop.IsFrozen || crop.PixelWidth != 2 || crop.PixelHeight != 2 || cropped[12] != 255 || cropped[2] != 0)
                throw new InvalidDataException("Frozen selection retained out-of-region pixels or changed pixel order");
            var converted = new FormatConvertedBitmap(image, PixelFormats.Bgr24, null, 0);
            converted.Freeze();
            var pixels = await Task.Run(() => CaptureUI.OcrPixels(converted));
            if (pixels.Length != 24 || pixels[2] != 255 || pixels[3] != 255 || pixels[20] != 255 || pixels[23] != 255)
                throw new InvalidDataException("Unexpected OCR pixel format or row order");
            using (var stream = new MemoryStream()) {
                CaptureUI.Write(image, stream);
                stream.Position = 0;
                var frame = BitmapFrame.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                frame.Freeze();
                var decoded = await Task.Run(() => CaptureUI.OcrPixels(frame));
                if (!decoded.SequenceEqual(CaptureUI.OcrPixels(image)))
                    throw new InvalidDataException("Screenshot PNG round trip changed pixels");
            }
        }

        private static void CheckWindowEditor(Studio test, Settings config)
        {
            var original = config.DefaultProfile;
            test.ShowPreferences();
            ClickEditorButton(test, "窗口管理");
            ClickEditorButton(test, "新建窗口管理轮盘");
            if (config.DefaultProfile != original || config.Active.actions.Count != 8)
                throw new InvalidDataException("Window preset replaced the default");
            Snapshot(test, "windows-layouts.png");
            var tile = FindEditorControl<System.Windows.Controls.Button>(test,
                b => System.Windows.Automation.AutomationProperties.GetName(b) == "右下角");
            if (tile == null) throw new InvalidDataException("Missing window grid");
            tile.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
            if (config.Active.actions[0].placement != "bottomRight") throw new InvalidDataException("Window picker failed");
            ClickEditorButton(test, "撤销");
            if (config.Active.actions[0].placement != "maximize") throw new InvalidDataException("Layout undo failed");
            var foreground = Native.GetForegroundWindow();
            ClickEditorButton(test, "试用布局");
            var guide = Current.Windows.OfType<WindowGuide>().Single();
            guide.UpdateLayout();
            if (!guide.IsVisible || guide.ShowActivated || guide.IsHitTestVisible || Native.GetForegroundWindow() != foreground)
                throw new InvalidDataException("Layout preview captured focus");
            foreach (var state in new[] { "minimize", "toggleTopmost" }) {
                var option = config.Active.actions[4].children.Single(c => c.placement == state);
                guide.Update(option);
                guide.UpdateLayout();
                if (!guide.IsVisible || guide.ActualHeight > 100 || Native.GetForegroundWindow() != foreground)
                    throw new InvalidDataException("State preview should only show a passive caption");
            }
            guide.Update(config.Active.actions[2]);
            guide.UpdateLayout();
            if (guide.ActualWidth < 100 || guide.ActualHeight < 100) throw new InvalidDataException("Empty window guide");
            guide.Update(null);
            if (guide.IsVisible) throw new InvalidDataException("Preview did not hide");
            test.Render();
            if (Current.Windows.OfType<WindowGuide>().Any()) throw new InvalidDataException("Preview leaked");

            // Drive the same hit testing as the mouse without moving the user's cursor.
            config.tools.noWindowPreview = true;
            var overlay = new Overlay(config.Active.actions, config, true, new CuePlayer(config, null), _ => {});
            overlay.Show();
            overlay.UpdateLayout();
            var dial = (Dial)overlay.Content;
            void AimAt(double dx) {
                var point = dial.PointToScreen(new Point(dial.ActualWidth / 2 + dx * dial.Diameter, dial.ActualHeight / 2));
                overlay.TrackAt(new System.Drawing.Point((int)point.X, (int)point.Y));
            }
            AimAt(-.34);
            if (!Current.Windows.OfType<WindowGuide>().Any(g => g.IsVisible)) AimAt(.34);
            var trial = Current.Windows.OfType<WindowGuide>().Single(g => g.IsVisible);
            AimAt(0);
            if (trial.IsVisible) throw new InvalidDataException("Returning to hub left a preview");
            overlay.Complete(false);
            if (Current.Windows.OfType<WindowGuide>().Any()) throw new InvalidDataException("Wheel leaked a guide");
            config.tools.noWindowPreview = false;
        }

        private async Task CheckSceneInteractions(Studio test, Settings config)
        {
            // Exercise the real editor and workflow scheduler without launching other apps.
            var calls = new System.Collections.Generic.List<string>();
            test.DispatchSceneStep = (step, _, __, reuse, concurrent, token) => {
                calls.Add(step.kind);
                return Task.FromResult(true);
            };
            async Task Finish()
            {
                for (int i = 0; i < 100 && test.PluginRunning; i++) await Task.Delay(10);
                if (test.PluginRunning) throw new InvalidDataException("Scene did not stop");
            }
            void Edit(string button, Action<Window> action)
            {
                Exception failure = null;
                Dispatcher.BeginInvoke(new Action(() => {
                    var dialog = test.OwnedWindows.Cast<Window>().FirstOrDefault(w => w.IsVisible &&
                        (w.Title == "场景预览与编辑" || w.Title == "导入预览"));
                    try {
                        if (dialog == null) throw new InvalidDataException("Missing preview or editor");
                        dialog.UpdateLayout();
                        action(dialog);
                    } catch (Exception ex) { failure = ex; }
                    finally { if (dialog?.IsVisible == true) dialog.Close(); }
                }), DispatcherPriority.ApplicationIdle);
                ClickEditorButton(test, button);
                if (failure != null) throw failure;
            }
            ClickEditorButton(test, "AI 助手");
            test.UpdateLayout();
            var input = FindEditorControl<System.Windows.Controls.TextBox>(test, b => !b.IsReadOnly && b.MaxLength == Archive.Limit);
            input.Text = ImportLink.ForScene(SceneRecipe.Templates()[1]);
            Edit("校验并预览", dialog => ClickEditorButton(dialog, "取消"));
            if (config.scenes.Count != 2) throw new InvalidDataException("Cancelling link preview changed the model");
            Edit("校验并预览", dialog => ClickEditorButton(dialog, "保存场景"));
            if (config.scenes.Count != 3 || config.scenes[2].recipe.name != config.scenes[1].recipe.name + " (2)")
                throw new InvalidDataException("Link import did not save a separate copy");
            ClickEditorButton(test, "从模板开始");
            // Answer only the native prompt. Keep the real preview button and WPF editor in the test.
            var template = SceneRecipe.Templates()[0];
            int previews = 0;
            test.ShowTemplatePreview = (owner, text, title, buttons) => {
                if (owner != test || title != template.name || buttons != MessageBoxButton.OKCancel ||
                    !text.Contains(SceneTools.Guidance(template)) || template.steps.Any(step => !text.Contains(step.Summary)))
                    throw new InvalidDataException("Incomplete scene template preview");
                return ++previews == 1 ? MessageBoxResult.Cancel : MessageBoxResult.OK;
            };
            ClickEditorButton(test, "预览模板");
            if (previews != 1 || config.scenes.Count != 3)
                throw new InvalidDataException("Cancelling template preview changed the model");
            Edit("预览模板", dialog => {
                ClickEditorButton(dialog, "＋ 添加步骤");
                ClickEditorButton(dialog, "取消");
            });
            if (previews != 2 || config.scenes.Count != 3)
                throw new InvalidDataException("Cancelling template editing changed the model");
            Edit("预览模板", dialog => ClickEditorButton(dialog, "保存场景"));
            var dev = config.scenes.Last();
            if (previews != 3 || config.scenes.Count != 4 || dev.recipe.name != "开始开发 (2)" || dev.recipe.steps.Count != 3)
                throw new InvalidDataException("Cancelled draft leaked or duplicate template was rejected");
            config.scenes[0].shortcut = 1;
            Edit("编辑", dialog => {
                var keys = FindEditorControl<System.Windows.Controls.ComboBox>(dialog, b => b.Items.Count == 10);
                keys.SelectedIndex = 1;
                ClickEditorButton(dialog, "保存场景");
                if (!dialog.IsVisible || dev.shortcut != 0)
                    throw new InvalidDataException("A conflicting shortcut was saved");
                keys.SelectedIndex = 2;
                ClickEditorButton(dialog, "保存场景");
            });
            dev = config.scenes.Last();
            if (dev.shortcut != 2) throw new InvalidDataException("Corrected shortcut did not save");
            // Use the real local checks without relying on Documents being available on CI.
            dev.recipe.steps[0].value = dev.recipe.steps[1].value = "~";
            string missing = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString(), "terminal.exe");
            config.terminalPath = missing;
            ClickEditorButton(test, "检查场景");
            await Finish();
            Snapshot(test, "windows-scene-check.png");
            if (calls.Count != 0 || FindEditorControl<System.Windows.Controls.TextBlock>(test,
                t => t.Text.Contains("第 2 步需要处理")) == null)
                throw new InvalidDataException("Dry run did not report the broken terminal");
            ClickEditorButton(test, "运行场景");
            await Finish();
            if (calls.Count != 0) throw new InvalidDataException("Late error launched earlier steps");
            config.terminalPath = Path.Combine(Environment.SystemDirectory, "cmd.exe");
            ClickEditorButton(test, "检查场景");
            await Finish();
            if (calls.Count != 0 || FindEditorControl<System.Windows.Controls.TextBlock>(test,
                t => t.Text.Contains("本机检查通过")) == null)
                throw new InvalidDataException("Rechecking a repaired scene should not run it");
            config.terminalPath = missing;
            test.Close(); // Studio normally hides in the tray.
            test.RunScene(dev.id, IntPtr.Zero);
            await Finish();
            test.UpdateLayout();
            if (!test.IsVisible || calls.Count != 0 || FindEditorControl<System.Windows.Controls.Button>(test,
                b => b.Content as string == "终端设置") == null)
                throw new InvalidDataException("Hidden editor did not surface a newly unavailable terminal");
            config.terminalPath = Path.Combine(Environment.SystemDirectory, "cmd.exe");
            ClickEditorButton(test, "运行场景");
            await Finish();
            if (string.Join(",", calls) != "folder,terminal,website") throw new InvalidDataException("Scene dispatch order");
            calls.Clear();
            dev.recipe.steps.Insert(0, WorkflowDraft.NewStep("wait"));
            test.ShowScenes();
            ClickEditorButton(test, "运行场景");
            ClickEditorButton(test, "从模板开始");
            ClickEditorButton(test, "停止场景");
            await Finish();
            if (calls.Count != 0) throw new InvalidDataException("Stopped scene dispatched later steps");
            test.UpdateLayout();
            var row = FindEditorControl<System.Windows.Controls.Button>(test, b =>
                b.Content is System.Windows.Controls.StackPanel && FindEditorControl<System.Windows.Controls.TextBlock>(b,
                    text => text.Text == dev.recipe.name) != null);
            if (row == null) throw new InvalidDataException("Missing scene after stopping");
            row.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
            dev.recipe.steps[0] = new PluginStep { kind = "application", value = "editor" };
            test.ShowScenes();
            Snapshot(test, "windows-scene-unbound.png");
            if (FindEditorControl<System.Windows.Controls.Button>(test, b => b.Content as string == "选择应用") == null ||
                FindEditorControl<System.Windows.Controls.Button>(test, b => b.Content as string == "运行场景")?.IsEnabled != false)
                throw new InvalidDataException("Unbound scene looked ready");
            ClickEditorButton(test, "检查场景");
            await Finish();
            test.UpdateLayout();
            if (calls.Count != 0 || FindEditorControl<System.Windows.Controls.TextBlock>(test,
                t => t.Text.Contains("第 1 步需要处理")) == null)
                throw new InvalidDataException("Unbound application did not show the step to fix");
            dev.bindings["editor"] = Assembly.GetExecutingAssembly().Location;
            test.ShowScenes();
            Edit("编辑", dialog => {
                var reuse = FindEditorControl<System.Windows.Controls.CheckBox>(dialog, b => b.IsVisible);
                if (reuse?.IsChecked != true) throw new InvalidDataException("Missing application reuse option");
                var modes = FindEditorControl<System.Windows.Controls.ComboBox>(dialog, b => b.Items.Contains("混合"));
                if (modes?.SelectedIndex != 0) throw new InvalidDataException("Missing serial default");
                modes.SelectedIndex = (int)SceneMode.Mixed;
                Snapshot(dialog, "windows-scene-app.png");
                reuse.IsChecked = false;
                ClickEditorButton(dialog, "保存场景");
            });
            if (config.scenes.Last().reuseApps) throw new InvalidDataException("Window reuse choice was lost");
            if (config.scenes.Last().executionMode != SceneMode.Mixed) throw new InvalidDataException("Scene mode was lost");
            ClickEditorButton(test, "运行场景");
            await Finish();
            if (string.Join(",", calls) != "application,folder,terminal,website") throw new InvalidDataException("Bound scene did not run");
            int count = config.profiles.Count;
            var initial = config.DefaultProfile.id;
            ClickEditorButton(test, "AI 助手");
            test.UpdateLayout();
            input = FindEditorControl<System.Windows.Controls.TextBox>(test, b => !b.IsReadOnly && b.MaxLength == Archive.Limit);
            input.Text = ImportLink.ForWheel(Profile.Default());
            Edit("校验并预览", dialog => ClickEditorButton(dialog, "取消"));
            if (config.profiles.Count != count || input.Text.Length == 0)
                throw new InvalidDataException("Wheel cancellation changed configuration or discarded input");
            Edit("校验并预览", dialog => ClickEditorButton(dialog, "导入副本"));
            if (config.profiles.Count != count + 1 || config.Active != config.profiles.Last() || config.DefaultProfile.id != initial)
                throw new InvalidDataException("Wheel preview did not add an independent copy");
            ClickEditorButton(test, "轮盘方案");
            test.UpdateLayout();
            if (FindEditorControl<System.Windows.Controls.Button>(test, b => b.Content as string == "撤销上次导入") == null)
                throw new InvalidDataException("Missing wheel import undo");
        }

        // Exercise the actual WPF completion path, with no shell launch or system clipboard changes.
        private static async Task CheckSceneDelivery(Studio test, Settings config)
        {
            var dispatch = test.DispatchSceneStep;
            var write = test.WriteClipboardText;
            var prefill = test.StartPrefillApp;
            var first = new PluginStep { kind = "website", value = "https://example.org/first",
                node = Guid.NewGuid().ToString(), failure = FailureMode.Continue };
            var next = new PluginStep { kind = "website", value = "https://example.org/next", after = first.node };
            var scene = new Scene { recipe = new SceneRecipe { name = "交付验证", text = "fixture", steps = { first, next } } };
            config.scenes.Add(scene);
            try {
                int calls = 0, copies = 0, launches = 0;
                bool fail = false;
                test.WriteClipboardText = text => copies += text == scene.recipe.text ? 1 : 100;
                test.StartPrefillApp = (_, _) => { launches++; return Task.FromResult<Process>(null); };
                test.DispatchSceneStep = (_, _, _, _, _, _) => {
                    if (++calls == 1 && fail) throw new IOException("fixture");
                    return Task.FromResult(true);
                };
                async Task Run(bool shouldFail, int expectedCalls, int expectedCopies)
                {
                    calls = copies = launches = 0;
                    fail = shouldFail;
                    test.RunScene(scene.id, IntPtr.Zero);
                    for (int i = 0; i < 200 && test.PluginRunning; ++i) await Task.Delay(10);
                    if (test.PluginRunning || calls != expectedCalls || copies != expectedCopies || launches != 0)
                        throw new InvalidDataException($"Unexpected scene results: {scene.executionMode}, calls {calls}, copies {copies}, prefill launches {launches}");
                }
                foreach (var mode in new[] { SceneMode.Serial, SceneMode.Parallel, SceneMode.Mixed }) {
                    scene.executionMode = mode;
                    scene.copyText = true;
                    next.condition = StepCondition.Succeeded;
                    await Run(true, 1, 0);
                    next.condition = StepCondition.Failed;
                    await Run(true, 2, 0);
                    await Run(false, 1, 1);
                    first.disabled = true;
                    await Run(false, 0, 0);
                    first.disabled = false;
                }
                scene.copyText = false;
                scene.prefill = true;
                scene.recipe.steps[1] = new PluginStep { kind = "application", value = "editor" };
                scene.bindings["editor"] = Assembly.GetExecutingAssembly().Location;
                await Run(true, 2, 0);
            } finally {
                config.scenes.Remove(scene);
                test.DispatchSceneStep = dispatch;
                test.WriteClipboardText = write;
                test.StartPrefillApp = prefill;
            }
        }

        private static void CheckFailureDialog(Studio test)
        {
            const string diagnostic = "C:\\示例\\07-模拟失败.ps1 : 模拟错误：工作环境检查未通过\n    + CategoryInfo : WriteError";
            var error = new ScriptExitException(1, 2288, "", diagnostic, "脚本退出码 1 · 2288 毫秒\n" + diagnostic);
            var step = new PluginStep { kind = LocalScript.Reference, failure = FailureMode.Ask };
            var sample = new StepFailure(2, step, "07-模拟失败（预期退出码1）", error, 2290, 1);
            var choice = FailureChoice.Stop;
            var dialog = Studio.FailureWindow(test, sample, true, value => choice = value);
            dialog.Show();
            Snapshot(dialog, "windows-scene-failure.png");
            var details = FindEditorControl<System.Windows.Controls.Expander>(dialog, _ => true);
            if (details == null || details.IsExpanded) throw new InvalidDataException("Expected collapsed diagnostics");
            details.IsExpanded = true;
            Snapshot(dialog, "windows-scene-failure-expanded.png");
            ClickEditorButton(dialog, "跳过并继续");
            if (choice != FailureChoice.Skip) throw new InvalidDataException("Failure decision lost");
        }

        private async Task CheckScriptLibrary(Studio test, Settings config)
        {
            ClickEditorButton(test, "脚本管理");
            Snapshot(test, "windows-scripts-empty.png");
            Exception failure = null;
            _ = Dispatcher.BeginInvoke(new Action(() => {
                var dialog = test.OwnedWindows.Cast<Window>().FirstOrDefault(w => w.Title == "新建脚本");
                try {
                    if (dialog == null) throw new InvalidDataException("Missing script editor");
                    Snapshot(dialog, "windows-script-editor.png");
                    ClickEditorButton(dialog, "保存脚本");
                } catch (Exception e) { failure = e; }
                finally { if (dialog?.IsVisible == true) dialog.Close(); }
            }), DispatcherPriority.ApplicationIdle);
            ClickEditorButton(test, "打开示例");
            if (failure != null) throw failure;
            var script = config.scripts.Single();
            Snapshot(test, "windows-scripts.png");
            ClickEditorButton(test, "轮盘编辑");
            test.UpdateLayout();
            var actions = FindEditorControl<System.Windows.Controls.ComboBox>(test, b => b.Items.Contains("运行脚本"));
            actions.SelectedItem = "运行脚本";
            test.UpdateLayout();
            var binding = FindEditorControl<System.Windows.Controls.ComboBox>(test, b => b.Items.Contains(script.name));
            binding.SelectedItem = script.name;
            if (!config.Active.All.Any(s => s.kind == LocalScript.Reference && s.target == script.id))
                throw new InvalidDataException("Missing wheel script binding");
            Snapshot(test, "windows-script-wheel.png");
            var scene = new Scene { recipe = SceneRecipe.Templates()[1] };
            var editor = test.SceneWindow(scene);
            editor.Show(); editor.UpdateLayout();
            var kinds = FindEditorControl<System.Windows.Controls.ComboBox>(editor, b => b.Items.Contains("运行脚本"));
            kinds.SelectedItem = "运行脚本";
            editor.UpdateLayout();
            var pick = FindEditorControl<System.Windows.Controls.ComboBox>(editor, b => b.Items.Contains(script.name));
            pick.SelectedItem = script.name;
            var policy = FindEditorControl<System.Windows.Controls.ComboBox>(editor, b => b.Items.Contains("失败时询问"));
            policy.SelectedItem = "失败时询问";
            if (scene.recipe.steps[0].failure != FailureMode.Ask) throw new InvalidDataException("Missing failure policy");
            Snapshot(editor, "windows-scene-script.png");
            Exception graphError = null;
            _ = Dispatcher.BeginInvoke(new Action(() => {
                var graph = editor.OwnedWindows.Cast<Window>().FirstOrDefault(w => w.Title.StartsWith("流程图"));
                try {
                    if (graph == null) throw new InvalidDataException("No graph editor");
                    graph.UpdateLayout();
                    var source = FindEditorControl<System.Windows.Controls.ComboBox>(graph, b => b.Items.Contains("第 1 步"));
                    source.SelectedIndex = 1;
                    Snapshot(graph, "windows-dependencies.png");
                    ClickEditorButton(graph, "取消");
                } catch (Exception ex) { graphError = ex; }
                finally { if (graph?.IsVisible == true) graph.Close(); }
            }), DispatcherPriority.ApplicationIdle);
            ClickEditorButton(editor, "流程图");
            if (graphError != null) throw graphError;
            editor.Close();
            if (scene.recipe.steps[0].value != script.id) throw new InvalidDataException("Script selection lost");
            scene.recipe.steps.Reverse();
            scene.recipe.steps[0] = WorkflowDraft.NewStep("folder", "~");
            config.scenes.Add(scene);
            test.ShowScripts(script.id);
            bool prompted = false, opened = false;
            test.DispatchSceneStep = (_, _, _, _, _, _) => { opened = true; return Task.FromResult(true); };
            var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(30) };
            timer.Tick += (_, _) => {
                var dialog = test.OwnedWindows.Cast<Window>().FirstOrDefault(w => w.Title == "确认本次脚本执行");
                if (dialog == null) return;
                prompted = true;
                dialog.Close();
            };
            timer.Start();
            try {
                test.RunScene(scene.id, IntPtr.Zero);
                for (int i = 0; i < 150 && test.PluginRunning; i++) await Task.Delay(15);
                if (!prompted || opened || test.PluginRunning) throw new InvalidDataException("Script confirmation must precede all actions");
            } finally { timer.Stop(); }
        }

        private static T FindEditorControl<T>(DependencyObject root, Func<T, bool> match) where T : UIElement
        {
            if (root is T control && match(control)) return control;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++) {
                var child = FindEditorControl(VisualTreeHelper.GetChild(root, i), match);
                if (child != null) return child;
            }
            return null;
        }

        private static void ClickEditorButton(Window window, string label)
        {
            window.UpdateLayout();
            var button = FindEditorControl<System.Windows.Controls.Button>(window, b => b.Content as string == label);
            if (button == null || !button.IsEnabled) throw new InvalidDataException("Missing editor control: " + label);
            button.RaiseEvent(new RoutedEventArgs(System.Windows.Controls.Button.ClickEvent));
        }

        private static void Snapshot(Window test, string path)
        {
            test.UpdateLayout();
            var content = (FrameworkElement)test.Content;
            var image = new RenderTargetBitmap((int)content.ActualWidth, (int)content.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            image.Render(content);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(image));
            using (var file = File.Create(path)) png.Save(file);
            if (image.PixelWidth < 300 || new FileInfo(path).Length < 10000)
                throw new InvalidDataException("Editor did not render: " + path);
        }
    }
}
