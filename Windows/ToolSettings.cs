using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace OrbitRing
{
    internal static partial class DesktopTools
    {
        internal static string[] Preset(string path)
        {
            switch (Path.GetFileNameWithoutExtension(path)?.ToLowerInvariant())
            {
                case "explorer": return new[] { "地址栏|^l", "新建目录|^+n", "属性|%{ENTER}" };
                case "chrome":
                case "firefox":
                case "msedge":
                case "brave":
                case "vivaldi":
                case "opera":
                    return new[] { "地址栏|^l", "重开标签|^+t", "页内查找|^f" };
                case "code":
                case "cursor":
                case "windsurf":
                case "code - insiders":
                    return new[] { "快速打开|^p", "命令面板|^+p", "全局搜索|^+f" };
                case "windowsterminal": return new[] { "新标签页|^+t", "新建窗口|^+n", "查找|^+f" };
                default: return Array.Empty<string>();
            }
        }
        internal sealed class ChordBox : TextBox
        {
            internal ChordBox(string value, Action<string> change)
            {
                Width = 194; IsReadOnly = true; Text = Chord.Pretty(value);
                Padding = new Thickness(6); Margin = new Thickness(5);
                PreviewKeyDown += (s, e) => {
                    var k = e.Key == Key.System ? e.SystemKey : e.Key;
                    var m = Keyboard.Modifiers;
                    if ((m & (ModifierKeys.Control | ModifierKeys.Alt)) == 0 || (m & ModifierKeys.Windows) != 0) return;
                    if (k < Key.A || k > Key.Z) if (k < Key.D0 || k > Key.D9) return;
                    e.Handled = true;
                    if (e.IsRepeat) return;
                    string chord = ((m & ModifierKeys.Control) != 0 ? "^" : "") + ((m & ModifierKeys.Alt) != 0 ? "%" : "") +
                        ((m & ModifierKeys.Shift) != 0 ? "+" : "") + char.ToLowerInvariant((char)KeyInterop.VirtualKeyFromKey(k));
                    Text = Chord.Pretty(chord); change(chord);
                };
            }
        }

        private static void Shortcuts()
        {
            string path = PickApp("选择要设置快捷操作的应用"); if (path == null) return;
            var entries = Options.shortcuts.FirstOrDefault(x => LocalApp.Comparer.Equals(x.Key, path)).Value ?? Preset(path);
            var editor = Panel("应用快捷操作", 525, 325);
            var body = new StackPanel { Margin = new Thickness(17) }; editor.Content = body;
            body.Children.Add(new TextBlock { Text = Path.GetFileName(path) + "  ·  输入名称后，在右侧按 Ctrl 或 Alt 组合键。", Margin = new Thickness(6) });
            var labels = new TextBox[3]; var keys = new string[3];
            for (int j = 0; j < 3; j++)
            {
                int i = j;
                var pair = entries.ElementAtOrDefault(i)?.Split('|');
                keys[i] = pair?.Last() ?? "";
                var row = new WrapPanel();
                labels[i] = new TextBox { Text = pair?.First() ?? "", MaxLength = 12, Width = 146, Padding = new Thickness(6), Margin = new Thickness(5) };
                var key = new ChordBox(keys[i], value => keys[i] = value);
                row.Children.Add(labels[i]); row.Children.Add(key);
                row.Children.Add(Btn("清除", () => { labels[i].Clear(); keys[i] = ""; key.Clear(); })); body.Children.Add(row);
            }
            var buttons = new WrapPanel();
            buttons.Children.Add(Btn("保存", () =>
            {
                if (Enumerable.Range(0, 3).Any(i => (keys[i] == "") != string.IsNullOrWhiteSpace(labels[i].Text) || labels[i].Text.Contains("|")))
                    throw new InvalidOperationException("请填写名称和组合键，名称不能包含 |。");
                Options.shortcuts[path] = Enumerable.Range(0, 3).Where(i => keys[i] != "").Select(i => labels[i].Text.Trim() + "|" + keys[i]).ToArray();
                Save(); editor.Close();
            }));
            buttons.Children.Add(Btn("恢复预设", () => { Options.shortcuts.Remove(path); Save(); editor.Close(); }));
            body.Children.Add(buttons); editor.ShowDialog();
        }
        private static Window toolsWindow;
        internal static void SettingsWindow()
        {
            if (toolsWindow != null) { ShowPanel(toolsWindow); return; }
            var window = Panel("效率工具", 590, 690); toolsWindow = window;
            window.Closed += (s, e) => toolsWindow = null;
            var body = new StackPanel { Margin = new Thickness(21, 13, 21, 20), Background = Paint.Ink("#F6F6FC") };
            window.Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            EnableFavoriteDrop(window, () => showFilePanel[0]?.Invoke());
            FillToolSettings(body);
            ShowPanel(window);
        }

        internal static void FillToolSettings(StackPanel body, string section = null)
        {
            void Heading(string label) => body.Children.Add(new TextBlock { Text = label, FontSize = 17, FontWeight = FontWeights.SemiBold, Foreground = Paint.Dark, Margin = new Thickness(3, 15, 0, 6) });
            CheckBox Toggle(string name, bool enabled, Action<bool> action)
            {
                var check = new CheckBox { Content = name, IsChecked = enabled, Margin = new Thickness(5, 7, 0, 4) };
                check.Click += (s, e) => { action(check.IsChecked == true); Refresh(); Save(); };
                body.Children.Add(check); return check;
            }
            void Row(params UIElement[] controls)
            {
                var line = new WrapPanel(); foreach (var c in controls) line.Children.Add(c); body.Children.Add(line);
            }
            if (section == null || section == "划词工具") {
                Heading("划词工具");
                Toggle("触发轮盘时读取前台选中文字，自动显示划词轮盘", Options.textSelection, x => Options.textSelection = x);
                body.Children.Add(new TextBlock { Text = "仅读取支持辅助功能的非密码选区，不模拟复制。网页翻译和搜索需另行确认。", TextWrapping = TextWrapping.Wrap, Margin = new Thickness(5) });
                Row(Btn("打开划词工具", () => TextPanel()));
            }
            if (section == null || section == "剪贴板") {
                Heading("剪贴板与取色");
                var format = new ComboBox { ItemsSource = ColorTools.Formats, SelectedItem = Options.DefaultColor,
                    Margin = new Thickness(6), Width = 100 };
                format.SelectionChanged += (s, e) => {
                    Options.colorFormat = (string)format.SelectedItem;
                    Options.rgb = Options.colorFormat == "RGB";
                    Save();
                };
                Row(new TextBlock { Text = "默认取色格式", VerticalAlignment = VerticalAlignment.Center }, format);
                Row(Btn("最近颜色", ShowColors), Btn("清空最近颜色", ClearColors));
                body.Children.Add(new TextBlock { Text = "最近 12 种颜色仅保存在本次运行的内存中。", Margin = new Thickness(5), Foreground = Paint.Muted });
                CheckBox images = null;
                Toggle("记录剪贴板历史（仅内存，最多 20 条）", Options.clipboard, x =>
                {
                    Options.clipboard = x; images.IsEnabled = x;
                    if (!x) images.IsChecked = false;
                    history?.Close();
                });
                images = Toggle("同时记录图片（单张 16 MiB，合计 48 MiB）", Options.images, x => { Options.images = x; history?.Close(); });
                images.IsEnabled = Options.clipboard;
                body.Children.Add(new TextBlock { Text = "未标记的密码也可能被收录。建议先排除密码管理器等应用。", TextWrapping = TextWrapping.Wrap, Foreground = Paint.Muted, Margin = new Thickness(5) });
                var excluded = new ComboBox { ItemsSource = Options.excluded.ToArray(), Width = 298, Height = 32, ToolTip = "已排除的应用" };
                excluded.SelectedIndex = Options.excluded.Count - 1;
                Row(excluded, Btn("排除应用", () =>
                {
                    var path = PickApp("排除该程序的剪贴板内容");
                    if (path == null || Options.excluded.Contains(path, LocalApp.Comparer)) return;
                    Options.excluded.Add(path); excluded.ItemsSource = Options.excluded.ToArray(); excluded.SelectedIndex = Options.excluded.Count - 1; Save();
                }), Btn("移除", () => { if (excluded.SelectedIndex < 0) return; Options.excluded.RemoveAt(excluded.SelectedIndex); excluded.ItemsSource = Options.excluded.ToArray(); Save(); }));
                Row(Btn("剪贴板历史", () => ShowHistory(false)), Btn("清空内存记录", ResetHistory));
            }
            if (section == null || section == "截图与贴图") {
                Heading("冻结画面后框选");
                Toggle("冻结所有显示器", !Options.captureSingle, x => Options.captureSingle = !x);
                Toggle("包含鼠标指针", Options.captureCursor, x => Options.captureCursor = x);
                var delay = new ComboBox { ItemsSource = ToolOptions.CaptureDelays, SelectedItem = Options.captureDelay,
                    Margin = new Thickness(6), Width = 70 };
                delay.SelectionChanged += (s, e) => { Options.captureDelay = (int)delay.SelectedItem; Save(); };
                Row(new TextBlock { Text = "延时秒数（0 为立即）", VerticalAlignment = VerticalAlignment.Center }, delay);
                var key = new ChordBox(Options.captureKey, value => { Options.captureKey = value; Save(); });
                Row(new TextBlock { Text = "截图到剪贴板", VerticalAlignment = VerticalAlignment.Center }, key,
                    Btn("清除", () => { Options.captureKey = null; key.Clear(); Save(); }));
                body.Children.Add(new TextBlock { Text = "在框内按 Ctrl 或 Alt 加字母或数字录制。截图时按 Esc 取消。" });
                Heading("截图与标注");
                var duration = new ComboBox { ItemsSource = ToolOptions.PreviewTimes, SelectedItem = Options.previewSeconds,
                    Margin = new Thickness(6), Width = 70 };
                duration.SelectionChanged += (s, e) => { Options.previewSeconds = (int)duration.SelectedItem; Save(); };
                Row(new TextBlock { Text = "截图预览停留时间（秒）", VerticalAlignment = VerticalAlignment.Center }, duration);
                Toggle("记录最近截图（仅内存，最多 6 张，合计 64 MiB）", Options.shots, x => { Options.shots = x; history?.Close(); });
                Row(Btn("最近截图", () => ShowHistory(true)), Btn("直接标注", () => Snip.Begin("edit")), Btn("屏幕取色 HEX", () => PickColor("HEX")), Btn("取色 RGB", () => PickColor("RGB")));
            }
            if (section == null || section == "文件与资源管理器") {
                Heading(section == null ? "资源管理器与应用 · 可拖入文件或目录收藏" : "资源管理器与应用");
                Toggle("终端跟随资源管理器当前目录", !Options.noFollow, x => Options.noFollow = !x);
                Toggle("选中文件时显示选中项菜单", Options.selection, x => Options.selection = x);
                Toggle("文件拖拽轮盘（拖动文件后按住左 Alt）", Options.drag, x => Options.drag = x);
                Row(Btn("选择文件编辑器…", () =>
                {
                    var exe = PickApp("选择文件编辑器"); if (exe != null) { Options.editor = exe; Save(); Notify(Path.GetFileName(exe)); }
                }), Btn("最近文件", () => FileList(true)), Btn("收藏夹", () => FileList(false)));
            }
            if (section == null || section == "窗口管理") {
                Toggle("划选时预览窗口位置", !Options.noWindowPreview, x => Options.noWindowPreview = !x);
                Toggle("窗口菜单显示应用快捷操作（单屏最多两项，多屏一项）", !Options.noContext, x => Options.noContext = !x);
                Row(Btn("管理应用操作…", Shortcuts));
            }
        }
    }
}
