using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        internal GestureTiming Timing = new GestureTiming();
        internal Action StartProbe;
        internal Action RecheckListener;
        internal Func<bool> Probing;
        internal Func<string> ListenerStatus;
        private string probeResult = "";
        private GesturePractice practice = new GesturePractice();

        internal void RecordProbe(string message)
        {
            probeResult = message;
            if (page == Page.Preferences && preferenceSection == "触发与手势" && !Exiting)
                Dispatcher.BeginInvoke(new Action(Render));
        }

        private string Diagnostics()
        {
            var timing = Timing.Summary;
            return "Vekori · Windows " + Product.Version + " · 轮盘 v7 · 引擎 " + (RustCore.Enabled ? "Rust" : "C#") +
                "\n" + (ListenerStatus?.Invoke() ?? "状态未知") + " · 触发键 " + TriggerBinding.Labels[model.trigger] +
                " · 长按 " + model.delay + " ms · 边界保护 " + model.boundaryDegrees + "°" +
                (Probing?.Invoke() == true ? "\n请在 12 秒内切到目标应用，单独按住触发键再松开。" : probeResult == "" ? "" : "\n" + probeResult) +
                (practice.Total == 0 ? "" : "\n" + practice.Summary) + (timing == "" ? "" : "\n" + timing);
        }

        private void PracticeControls(StackPanel panel)
        {
            panel.Children.Add(Gap(Label("方向练习与边界保护", 16, Paint.Dark, true), 24));
            panel.Children.Add(Gap(Body("在一级分区交界两侧指定角度内松开会取消，快速划选也适用。练习不改变分区位置。"), 8));
            panel.Children.Add(Gap(Choice(new[] { "关闭", "2°", "4°", "6°" }, Array.IndexOf(GesturePractice.Thresholds, model.boundaryDegrees),
                i => { model.boundaryDegrees = GesturePractice.Thresholds[i]; Changed(); Render(); }, 240), 10));
            panel.Children.Add(Gap(Line(Button("练习八个方向", PracticeBoundaries),
                Gap(Button("关闭并清除练习", () => { model.boundaryDegrees = 0; practice = new GesturePractice(); Changed(); Render(); }), 0, 8)), 10));
            panel.Children.Add(Gap(Label("本机诊断", 16, Paint.Dark, true), 24));
            var timing = new CheckBox { Content = "本次会话统计划选耗时", IsChecked = Timing.Enabled };
            timing.Click += (s, e) => Timing.Enabled = timing.IsChecked == true;
            panel.Children.Add(Gap(timing, 10));
            panel.Children.Add(Gap(Body("唤起总耗时从检测到按下计到轮盘内容首次呈现，包含长按等待。未显示轮盘的快划不计入。"), 8));
            panel.Children.Add(Gap(Body(Diagnostics()), 8));
            panel.Children.Add(Gap(Line(Button(Probing?.Invoke() == true ? "取消试按" : "试按触发键", () => {
                StartProbe?.Invoke(); Render();
            }), Gap(Button("应用规则", ShowRules), 0, 8)), 10));
            panel.Children.Add(Gap(Line(Button("复制诊断摘要", () => CopyValue(Diagnostics(), "已复制诊断摘要。")),
                Gap(Button("重新检测", () => { RecheckListener?.Invoke(); Render(); }), 0, 8),
                Gap(Button("清除记录", () => { practice = new GesturePractice(); probeResult = ""; Timing.Clear(); Render(); }), 0, 8)), 10));
            panel.Children.Add(Gap(Body("重新检测会尝试恢复未连接的鼠标监听，不会开启已暂停的监听。仅保留本次试按、练习计数及每段最近 256 次耗时，不记录按键内容、轨迹或路径。"), 8));
        }

        private void PracticeBoundaries()
        {
            if (previewing || Exiting || Probing?.Invoke() == true) return;
            previewing = true;
            var items = GesturePractice.Directions.Select(name => new Sector("folder", name, "~")).ToList();
            var order = items.OrderBy(_ => Guid.NewGuid()).ToArray();
            int n = 0;
            void Ask(string feedback)
            {
                if (Exiting || n == order.Length) {
                    previewing = false;
                    if (!Exiting) { Render(); MessageBox.Show(this, practice.Summary, "练习完成 · 未更改设置"); }
                    return;
                }
                var target = order[n];
                if (MessageBox.Show(this, feedback + "请点击「" + target.name + "」分区。\n练习不执行动作。按 Esc 退出。",
                    "方向练习 " + (n + 1) + " / 8", MessageBoxButton.OKCancel) != MessageBoxResult.OK) {
                    previewing = false; Render(); return;
                }
                Overlay dial = null;
                dial = new Overlay(items, model, true, audio, item => {
                    if (item == null) { previewing = false; Render(); return; }
                    bool hit = item.id == target.id;
                    practice.Record(hit, dial.PreviewMargin);
                    n++;
                    Dispatcher.BeginInvoke(new Action(() => Ask(hit ? "上次选对了。\n" : "上次选中「" + item.name + "」。\n")));
                });
                dial.Show();
            }
            Ask("");
        }

        private string preferenceSection = "触发与手势";
        private TextBox preferenceQuery;

        internal void SearchPage(string title)
        {
            switch (title) {
                case "偏好设置": ShowPreferences(); break;
                case "轮盘方案": ShowRules(); break;
                case "场景": ShowScenes(); break;
                case "插件": ShowPlugins(); break;
                case "脚本管理": ShowScripts(); break;
                case "效率工具": DesktopTools.SettingsWindow(); break;
                default: page = Page.Editor; Render(); break;
            }
        }

        private void RenderPreferences()
        {
            var grid = new Grid();
            Grid.SetColumnSpan(grid, 2);
            workspace.Children.Add(grid);
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(240) });
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            var side = new DockPanel { Margin = new Thickness(18, 25, 18, 16) };
            grid.Children.Add(side);
            var query = preferenceQuery = new TextBox { Text = preferenceQuery?.Text ?? "", MaxLength = 100,
                FontSize = 14, Padding = new Thickness(9), ToolTip = "搜索设置 · Ctrl+F" };
            var caption = Label("搜索设置    Ctrl+F", 13, Paint.Muted);
            caption.Margin = new Thickness(0,0,0,9);
            DockPanel.SetDock(caption, Dock.Top); side.Children.Add(caption);
            DockPanel.SetDock(query, Dock.Top); side.Children.Add(query);
            var choices = new StackPanel { Margin = new Thickness(0,10,0,0) };
            side.Children.Add(new ScrollViewer { Content = choices, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            var body = new StackPanel { Margin = new Thickness(30,26,30,30) };
            var scroll = new ScrollViewer { Content = body, Background = Paint.Ink("#F6F6FC"),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            Grid.SetColumn(scroll,1); grid.Children.Add(scroll);

            void Draw()
            {
                var matches = PreferenceIndex.Find(query.Text);
                choices.Children.Clear();
                body.Children.Clear();
                scroll.ScrollToTop();
                if (matches.Length == 0) {
                    body.Children.Add(Label("没有匹配的设置，试试其他关键词", 16, Paint.Muted));
                    return;
                }
                if (!matches.Contains(preferenceSection)) preferenceSection = matches[0];
                foreach (string section in matches) {
                    var tab = Button(section, () => { preferenceSection = section; Draw(); }, section == preferenceSection, 180);
                    tab.HorizontalContentAlignment = HorizontalAlignment.Left;
                    choices.Children.Add(Gap(tab, 6));
                }
                body.Children.Add(Label(preferenceSection, 22, Paint.Dark, true));
                var content = new StackPanel();
                body.Children.Add(Gap(Card(content, "#FFFFFF", 22), 20));
                void Link(string title, Action show) => content.Children.Add(Gap(Button(title, show), 10));
                void Edit(string type) {
                    var root = model.Active.actions.FirstOrDefault(a => a.kind == type || a.children?.Any(c => c.kind == type) == true);
                    Link(root == null ? "打开轮盘编辑…" : "编辑「" + model.Active.name + "」的" + Sector.Titles[type] + "分区…", () => {
                        if (root != null) {
                            group = root.kind == "group" ? root : null;
                            selected = group == null ? Items.IndexOf(root) : Items.FindIndex(c => c.kind == type);
                        }
                        page = Page.Editor;
                        Render();
                    });
                }
                switch (preferenceSection) {
                    case "触发与手势": GestureControls(content); PracticeControls(content); break;
                    case "外观与反馈": Link("外观动效", ShowAppearance); Link("自定义音效", ShowAudio); break;
                    case "应用规则": Link("管理轮盘方案和应用规则", ShowRules); break;
                    case "窗口管理":
                        DesktopTools.FillToolSettings(content, preferenceSection);
                        content.Children.Add(Gap(Body("试用轮盘始终显示目标区域。新建专用轮盘后，可向下松开最小化，停留后选择置顶、还原、居中或跨屏。"), 12));
                        LayoutPreferences(content);
                        Link("新建窗口管理轮盘", NewWindowProfile);
                        Edit("window");
                        break;
                    case "截图与贴图": DesktopTools.FillToolSettings(content, preferenceSection); Edit("captureClipboard"); break;
                    case "划词工具":
                    case "剪贴板": DesktopTools.FillToolSettings(content, preferenceSection); break;
                    case "文件与资源管理器":
                        TerminalChoice(content);
                        DesktopTools.FillToolSettings(content, preferenceSection);
                        break;
                    case "插件与工作流":
                        Link("管理插件与工作流", ShowPlugins);
                        Link("编辑场景", ShowScenes);
                        Link("脚本管理", () => ShowScripts());
                        break;
                    case "快捷键":
                        content.Children.Add(Label("超级搜索", 17, Paint.Dark, true));
                        Edit("search");
                        var hotkey = new CheckBox { Content = "全局快捷键 · Ctrl + Shift + 空格", IsChecked = model.searchHotkey };
                        hotkey.Click += (s,e) => { model.searchHotkey = hotkey.IsChecked == true; Changed(); Draw(); };
                        content.Children.Add(Gap(hotkey, 18));
                        bool conflict = model.searchHotkey && !model.paused && Hotkeys != null && !Hotkeys.Diagnosing && !Hotkeys.SearchRegistered;
                        content.Children.Add(Gap(Body(conflict ? "快捷键已被占用，可从托盘或轮盘打开。" :
                            "编辑器按 Ctrl+K 打开。全局快捷键默认关闭，暂停监听时停用。"), 10));
                        content.Children.Add(Gap(Label("轮盘编辑    Ctrl+Z 撤销    Ctrl+Y 重做    Ctrl+D 复制分区"), 28));
                        Link("管理场景快捷键", ShowScenes);
                        break;
                    case "通用设置":
                        content.Children.Add(Label("Vekori · 维刻 " + Product.Version, 17, Paint.Dark, true));
                        Link("检查更新", checkUpdates);
                        Link("效率工具", DesktopTools.SettingsWindow);
                        break;
                }
            }
            query.TextChanged += (s,e) => Draw();
            query.PreviewKeyDown += (s, e) => {
                if (e.Key == Key.Escape && query.Text.Length > 0) { query.Clear(); e.Handled = true; }
                if (e.Key == Key.Enter) {
                    var first = PreferenceIndex.Find(query.Text).FirstOrDefault();
                    if (first != null) { preferenceSection = first; Draw(); }
                    e.Handled = true;
                }
            };
            Draw();
            Note("搜索设置  Ctrl+F     ·     超级搜索  Ctrl+K     ·     设置自动保存");
        }
    }
}
