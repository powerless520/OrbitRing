using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace OrbitRing
{
    internal static partial class DesktopTools
    {
        private static Window searchWindow;
        internal static bool SearchActive => searchWindow != null;

        private static IEnumerable<SearchEntry> ClipboardEntries()
        {
            if (!Options.clipboard) yield break;
            foreach (var clip in clips.ToArray().OrderByDescending(c => c.pinned)) {
                yield return new SearchEntry("clips", clip.text ?? "图片", "剪贴板 · 仅本次会话", () => {
                    if (!Options.clipboard || !clips.Contains(clip)) { Notify("记录已失效"); return; }
                    if (clip.image == null) Clipboard.SetText(clip.text);
                    else Clipboard.SetImage(clip.image);
                });
            }
        }

        // Enumerate only regular local entries. Never traverse junctions or inspect file contents.
        private static List<SearchEntry> FindNames(bool apps, string query, CancellationToken token)
        {
            var roots = apps ? new[] { Environment.GetFolderPath(Environment.SpecialFolder.Programs),
                                        Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms) }
                             : new[] { Native.Expand("~/Desktop"), Native.Expand("~/Documents"), Native.Expand("~/Downloads") };
            var dirs = new Queue<string>(roots.Where(p => !string.IsNullOrEmpty(p) && !p.StartsWith(@"\\")).Distinct(LocalApp.Comparer));
            var hits = new List<SearchEntry>();
            var seen = new HashSet<string>(LocalApp.Comparer);
            var terms = query.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            int visited = 0;
            while (dirs.Count > 0 && visited < 25000) {
                token.ThrowIfCancellationRequested();
                var dir = new DirectoryInfo(dirs.Dequeue());
                try {
                    if ((dir.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    foreach (var file in dir.EnumerateFileSystemInfos()) {
                        token.ThrowIfCancellationRequested();
                        if (++visited > 25000) break;
                        if ((file.Attributes & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0) continue;
                        if (file is DirectoryInfo) { dirs.Enqueue(file.FullName); continue; }
                        if (apps && !file.Extension.Equals(".lnk", StringComparison.OrdinalIgnoreCase)) continue;
                        string title = apps ? Path.GetFileNameWithoutExtension(file.Name) : file.Name;
                        if (!terms.All(t => title.IndexOf(t, StringComparison.OrdinalIgnoreCase) >= 0)) continue;
                        string path = file.FullName;
                        if (!seen.Add(apps ? title : path)) continue;
                        hits.Add(new SearchEntry(apps ? "apps" : "files", title, apps ? "应用 · 开始菜单" : path, () => {
                            if (!File.Exists(path)) { Notify("文件已移动或删除"); return; }
                            if (!apps && MessageBox.Show("打开此文件？\n" + path, "超级搜索", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
                            Open(path);
                        }));
                        if (hits.Count >= (apps ? 2000 : 500)) return hits;
                    }
                } catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is System.Security.SecurityException) { }
            }
            return hits;
        }

        internal static void Search(Settings settings, Profile profile, string scope, Action<Sector> run, Action<string> navigate, IntPtr original = default)
        {
            if (searchWindow != null) { ShowPanel(searchWindow); return; }
            var window = Panel("超级搜索", 640, 510);
            window.ShowInTaskbar = false;
            window.ResizeMode = ResizeMode.NoResize;
            var layout = new DockPanel { Margin = new Thickness(20, 16, 20, 12) };
            window.Content = layout;
            var input = new TextBox { FontSize = 19, Padding = new Thickness(12, 9, 12, 9), MaxLength = 256,
                BorderBrush = Paint.Accent, ToolTip = "输入名称、拼音或首字母" };
            var tabs = new WrapPanel { Margin = new Thickness(0, 9, 0, 9) };
            var footer = Studio.Label("Ctrl+1–6  分类      ↑ ↓  选择      Enter  执行      Esc  关闭", 12, Paint.Muted);
            footer.Margin = new Thickness(4, 12, 4, 0);
            var list = new ListBox { BorderThickness = new Thickness(0), Background = Paint.White };
            ScrollViewer.SetHorizontalScrollBarVisibility(list, ScrollBarVisibility.Disabled);
            DockPanel.SetDock(input, Dock.Top); layout.Children.Add(input);
            DockPanel.SetDock(tabs, Dock.Top); layout.Children.Add(tabs);
            DockPanel.SetDock(footer, Dock.Bottom); layout.Children.Add(footer);
            layout.Children.Add(list);

            bool pinned = Native.IsTopmost(original);
            var catalog = SearchEntry.Actions(settings, profile).Select(a =>
                SearchEntry.ActionRow(a, pinned, () => run(a))).ToList();
            foreach (var item in DesktopLayouts.Commands)
                catalog.Add(new SearchEntry("actions", item.name, "组合布局", () => run(item)));
            foreach (var page in new[] { "偏好设置", "轮盘编辑", "轮盘方案", "场景", "脚本管理", "插件", "效率工具" })
                catalog.Add(new SearchEntry("actions", page, "OrbitRing", () => navigate(page),
                    page == "脚本管理" ? "本机脚本 脚本库 script" : ""));
            foreach (var path in Options.favorites.Where(p => !string.IsNullOrWhiteSpace(p))) {
                var title = Sector.ValidWeb(path) ? path : Path.GetFileName(path);
                catalog.Add(new SearchEntry("favorites", title, path, () => Open(path)));
            }
            var searchIndex = new SearchIndex(catalog);
            var lifetime = new CancellationTokenSource();
            var token = lifetime.Token;
            CancellationTokenSource pending = null;
            var files = new List<SearchEntry>();
            bool loadingApps = true, loadingFiles = false;
            void Display(bool preserveSelection = false)
            {
                var previous = preserveSelection ? (list.SelectedItem as ListBoxItem)?.Tag : null;
                var hits = scope == "clips" ? SearchEntry.Results(ClipboardEntries(), scope, input.Text) :
                    scope == "files" ? SearchEntry.Results(files, scope, input.Text) : searchIndex.Results(scope, input.Text);
                list.Items.Clear();
                foreach (var hit in hits) {
                    var row = new StackPanel { Margin = new Thickness(9, 5, 9, 5), MaxWidth = 510 };
                    row.Children.Add(Studio.Label(hit.Title.Replace('\n',' ').Replace('\r',' '), 15, Paint.Dark, true));
                    row.Children.Add(Studio.Label(hit.Detail, 12, Paint.Muted));
                    var entry = new ListBoxItem { Content = row, Tag = hit, HorizontalContentAlignment = HorizontalAlignment.Stretch };
                    entry.MouseLeftButtonUp += (s, e) => Choose(hit);
                    list.Items.Add(entry);
                }
                if (hits.Count != 0) {
                    list.SelectedIndex = Math.Max(0, hits.FindIndex(hit => ReferenceEquals(hit, previous)));
                    list.ScrollIntoView(list.SelectedItem);
                }
                else list.Items.Add(new ListBoxItem { IsEnabled = false, Padding = new Thickness(18),
                    Content = scope == "clips" && !Options.clipboard ? "剪贴板历史未开启，请在偏好设置中开启" :
                    scope == "files" && string.IsNullOrWhiteSpace(input.Text) ? "输入文件名，搜索桌面、文档和下载" :
                    loadingFiles || (loadingApps && (scope == "apps" || scope == "all")) ? "正在搜索…" : "没有匹配结果" });
            }
            void Choose(SearchEntry hit)
            {
                if (hit == null || searchWindow != window) return;
                window.Close();
                window.Dispatcher.BeginInvoke(new Action(() => Guard(hit.Choose)));
            }
            async void RefreshRows()
            {
                pending?.Cancel(); pending?.Dispose(); pending = null;
                files.Clear();
                string query = input.Text.Trim();
                loadingFiles = scope == "files" && query.Length > 0;
                Display();
                if (!loadingFiles) return;
                pending = CancellationTokenSource.CreateLinkedTokenSource(token);
                var request = pending.Token;
                try {
                    await Task.Delay(200, request);
                    var found = await Task.Run(() => FindNames(false, query, request), request);
                    if (!request.IsCancellationRequested) files = found;
                } catch (OperationCanceledException) { return; }
                  catch (Exception e) { if (!request.IsCancellationRequested) Notify(e.Message); }
                if (!request.IsCancellationRequested) { loadingFiles = false; Display(); }
            }
            void Select(string next)
            {
                bool clear = scope != next && (scope == "clips" || next == "clips");
                scope = next;
                for (int i = 0; i < tabs.Children.Count; i++) {
                    var tab = (Button)tabs.Children[i];
                    bool selected = SearchScopes.Keys[i] == scope;
                    tab.Background = selected ? Paint.Accent : Paint.White;
                    tab.Foreground = selected ? Paint.White : Paint.Dark;
                }
                if (clear) input.Clear();
                input.Focus();
                RefreshRows();
            }
            foreach (var key in SearchScopes.Keys) {
                var tab = Btn(SearchScopes.Titles[Array.IndexOf(SearchScopes.Keys, key)], () => Select(key));
                tabs.Children.Add(tab);
            }
            input.TextChanged += (s, e) => RefreshRows();
            window.PreviewKeyDown += (s, e) => {
                int index = (int)e.Key - (int)Key.D1;
                if (Keyboard.Modifiers == ModifierKeys.Control && index >= 0 && index < 6) Select(SearchScopes.Keys[index]);
                else if (e.Key == Key.Enter) Choose((list.SelectedItem as ListBoxItem)?.Tag as SearchEntry);
                else if ((e.Key == Key.Down || e.Key == Key.Up) && list.SelectedIndex >= 0) {
                    list.SelectedIndex = (list.SelectedIndex + list.Items.Count + (e.Key == Key.Down ? 1 : -1)) % list.Items.Count;
                    list.ScrollIntoView(list.SelectedItem);
                } else return;
                e.Handled = true;
            };
            window.Closed += (s,e) => {
                searchWindow = null;
                lifetime.Cancel(); pending?.Dispose(); lifetime.Dispose();
            };
            window.Deactivated += (s,e) => window.Dispatcher.BeginInvoke(new Action(() => {
                if (searchWindow == window && !window.IsActive) window.Close();
            }));
            window.Loaded += async (s,e) => {
                Select(scope);
                try {
                    var apps = await Task.Run(() => FindNames(true, "", token), token);
                    if (token.IsCancellationRequested) return;
                    searchIndex = new SearchIndex(catalog.Concat(apps));
                } catch (OperationCanceledException) { return; }
                  catch (Exception ex) { if (!token.IsCancellationRequested) Notify(ex.Message); }
                loadingApps = false;
                if (!token.IsCancellationRequested && (scope == "all" || scope == "apps")) Display(preserveSelection: true);
            };
            searchWindow = window;
            try { ShowPanel(window); }
            catch { searchWindow = null; window.Close(); throw; }
        }
    }
}
