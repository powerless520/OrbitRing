using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static partial class DesktopTools
    {
        private static readonly Dictionary<string, string> FileLabels = new Dictionary<string, string>{
            {"paths","复制路径"},{"names","复制名称"},{"favorite","收藏"},{"editor","编辑器打开"},
            {"zip","压缩 ZIP"},{"terminal","选中项终端"},{"create","新建文本"},
            {"openWith","打开方式"},{"copy","复制到"},{"move","移动到"}
        };
        private static Sector FileTool(string action, string[] files) =>
            new Sector("utility", FileLabels[action], action) { selection = files, symbol = "folder" };

        internal static void Context(List<Sector> items, Settings model, IntPtr original, bool multi)
        {
            if (model.rules.Count > 0 || !Options.noContext)
            {
                var app = Native.ExecutableFor(original);
                if (model.rules.Any(r => LocalApp.Comparer.Equals(r.executable, app))) return;
                if (!Options.noContext && app != null)
                {
                    var keys = Options.shortcuts.FirstOrDefault(p => LocalApp.Comparer.Equals(p.Key, app)).Value ?? Preset(app);
                    var shortcuts = new List<Sector>();
                    foreach (string key in keys.Take(3))
                    {
                        var parts = key.Split('|');
                        if (parts.Length != 2 || !Chord.Valid(parts[1])) continue;
                        shortcuts.Add(new Sector("utility", parts[0], "key:" + parts[1]) { symbol = "app" });
                    }
                    WheelMenus.AddWindowShortcuts(items, multi, shortcuts);
                }
            }
            if (!Options.selection) return;
            var file = items.FirstOrDefault(i => i.name == "文件" && i.kind == "group" && i.Primary?.target == "~" &&
                string.Join(",", i.children.Select(c => c.Label)) == "下载,桌面,文档,最近文件,收藏夹,主目录" &&
                string.Join(",", i.children.Select(c => c.target)) == "~/Downloads,~/Desktop,~/Documents,recent,favorites,~");
            if (file == null) return;
            var files = ExplorerFolder.Selected(original);
            if (!Local(files)) return;
            file.name = files.Length == 1 ? "选中项" : files.Length + " 项";
            var primary = file.Primary;
            file.children = new List<Sector>();
            foreach (var action in new[] { "paths", "names", "editor", "favorite", "zip" }) file.children.Add(FileTool(action, files));
            if (files.Length == 1)
            {
                file.children.Add(FileTool("terminal", files)); file.children.Add(FileTool("create", files));
            }
            if (primary != null) file.children.Add(primary);
        }

        private static bool Local(string[] files) => files != null && files.Length > 0 && files.Length <= 64 &&
            files.All(f => !string.IsNullOrEmpty(f) && f.Length > 3 && f[1] == ':' && f[2] == '\\' &&
                (File.Exists(f) || Directory.Exists(f)));
        private static string Folder(string file) => Directory.Exists(file) ? file : Path.GetDirectoryName(file);
        private static string PickApp(string title)
        {
            var picker = new Microsoft.Win32.OpenFileDialog { Title = title, Filter = "本机应用|*.exe" };
            return picker.ShowDialog() == true ? LocalApp.Canonical(picker.FileName) : null;
        }
        private static void Favorite(string[] files)
        {
            var all = Options.favorites.Concat(files).Distinct(LocalApp.Comparer).ToList();
            if (all.Count > 100) throw new InvalidOperationException("最多收藏 100 项。");
            Options.favorites = all; Save(); Notify("已加入收藏夹");
        }
        private static void FileAction(string action, string[] files)
        {
            if (!Local(files)) throw new IOException("请选择 1–64 个可访问的本地文件或文件夹。");
            string first = files[0];
            switch (action)
            {
                case "paths": Clipboard.SetText(string.Join(Environment.NewLine, files)); return;
                case "names": Clipboard.SetText(string.Join(Environment.NewLine, files.Select(Path.GetFileName))); return;
                case "favorite": Favorite(files); return;
                case "editor":
                case "openWith":
                    string app = action == "editor" ? Options.editor : null;
                    if (action == "editor" && string.IsNullOrEmpty(app))
                        app = new[]{Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs")}
                            .Select(dir => Path.Combine(dir, "Microsoft VS Code", "Code.exe")).FirstOrDefault(File.Exists);
                    if (!File.Exists(app))
                    {
                        app = PickApp("选择打开这些项目的应用"); if (app == null) return;
                        if (action == "editor") { Options.editor = app; Save(); }
                    }
                    OpenTarget(() => Native.Launch(Native.DesktopApp(app,
                        string.Join(" ", files.Select(f => "\"" + f + "\""))), default)); return;
                case "terminal":
                    OpenTarget(() => Native.Launch(Terminal.StartInfo(terminalPath, Folder(first), IntPtr.Zero),
                        default, terminal: true)); return;
                case "create":
                    var save = new Microsoft.Win32.SaveFileDialog { InitialDirectory = Folder(first), FileName = "新建文本.txt", Filter = "文本文件|*.txt" };
                    if (save.ShowDialog() == true) File.Open(save.FileName, FileMode.CreateNew, FileAccess.Write).Dispose();
                    return;
                case "zip":
                    if (files.Any(f => !LocalApp.Comparer.Equals(Path.GetDirectoryName(f), Path.GetDirectoryName(first))))
                        throw new IOException("压缩项目须在同一目录。");
                    var zip = new Microsoft.Win32.SaveFileDialog { InitialDirectory = Path.GetDirectoryName(first), FileName = "归档.zip", Filter = "ZIP 文件|*.zip" };
                    if (zip.ShowDialog() == true) Transfer(files, action, zip.FileName);
                    return;
                case "copy":
                case "move":
                    using (var choose = new Forms.FolderBrowserDialog { Description = FileLabels[action] })
                    {
                        if (choose.ShowDialog() != Forms.DialogResult.OK) return;
                        if (action == "move" && MessageBox.Show("移动 " + files.Length + " 项到 " + choose.SelectedPath + "？\n" + string.Join("\n", files.Take(6)),
                            "确认移动", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                        Transfer(files, action, choose.SelectedPath);
                    }
                    return;
            }
        }
        internal static string terminalPath;
        private static IEnumerable<string> Walk(string path)
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException("请跳过链接或重解析点：" + path);
            yield return path;
            if (Directory.Exists(path))
                foreach (var child in Directory.EnumerateFileSystemEntries(path))
                    foreach (var item in Walk(child)) yield return item;
        }
        private static async void Transfer(string[] files, string action, string destination)
        {
            try
            {
                await Task.Run(() =>
                {
                    var paths = new HashSet<string>(LocalApp.Comparer);
                    foreach (var file in files)
                    {
                        if (destination.StartsWith(file + "\\", StringComparison.OrdinalIgnoreCase)) throw new IOException("目标不能位于选中的文件夹内。");
                        string target = Path.Combine(destination, Path.GetFileName(file));
                        if (!paths.Add(target) || File.Exists(target) || Directory.Exists(target)) throw new IOException("存在重名项目，已停止。");
                    }
                    if (action == "zip")
                    {
                        using (var output = File.Open(destination, FileMode.CreateNew, FileAccess.Write))
                        using (var zip = new ZipArchive(output, ZipArchiveMode.Create))
                        {
                            foreach (string path in files.SelectMany(Walk))
                            {
                                var entry = path.Substring(Path.GetDirectoryName(files[0]).TrimEnd('\\').Length + 1).Replace('\\', '/');
                                if (Directory.Exists(path)) zip.CreateEntry(entry + "/"); else zip.CreateEntryFromFile(path, entry);
                            }
                        }
                    }
                    else foreach (var file in files)
                        {
                            var target = Path.Combine(destination, Path.GetFileName(file));
                            if (action == "move")
                            {
                                if (Directory.Exists(file)) Directory.Move(file, target); else File.Move(file, target);
                            }
                            else foreach (var path in Walk(file))
                                {
                                    string to = target + path.Substring(file.Length);
                                    if (Directory.Exists(path)) Directory.CreateDirectory(to); else File.Copy(path, to, false);
                                }
                        }
                });
                Notify("已完成 · " + FileLabels[action]);
            }
            catch (Exception e) { MessageBox.Show("操作中断，已完成的项目会保留。\n" + e.Message, "OrbitRing"); }
        }

        private static readonly Action[] showFilePanel = new Action[2];

        private static void EnableFavoriteDrop(Window window, Action refresh)
        {
            window.AllowDrop = true;
            void CheckDrop(object sender, DragEventArgs e)
            {
                e.Handled = true;
                e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop, false)
                    ? e.AllowedEffects & DragDropEffects.Copy : DragDropEffects.None;
            }
            window.PreviewDragEnter += CheckDrop;
            window.PreviewDragOver += CheckDrop;
            window.PreviewDrop += (sender, e) => {
                CheckDrop(sender, e);
                if (e.Effects == DragDropEffects.None) return;
                try {
                    var files = e.Data.GetData(DataFormats.FileDrop, false) as string[];
                    if (files == null || !Local(files)) throw new IOException("请拖入 1–64 个可访问的本地文件或文件夹。");
                    Favorite(files);
                    refresh();
                } catch (Exception ex) { e.Effects = DragDropEffects.None; Notify(ex.Message); }
            };
        }
        internal static void FileList(bool recent)
        {
            int index = recent ? 1 : 0;
            var existing = showFilePanel[index];
            if (existing != null) {
                existing();
                return;
            }
            var w = Panel(recent ? "最近文件" : "收藏夹", 620, 470);
            var rows = new StackPanel { Margin = new Thickness(12) };
            var panel = new DockPanel();
            var filter = new TextBox { Margin = new Thickness(16, 12, 16, 0), Padding = new Thickness(6), ToolTip = "按名称、路径或网址筛选" };
            var find = new DockPanel();
            find.Children.Add(new TextBlock { Text = "搜索", Margin = new Thickness(18, 18, 0, 0) });
            find.Children.Add(filter);
            DockPanel.SetDock(find, Dock.Top);
            panel.Children.Add(find);
            var header = new StackPanel { Margin = new Thickness(12, 4, 12, 0) };
            DockPanel.SetDock(header, Dock.Top);
            panel.Children.Add(header);
            if (!recent)
            {
                header.Children.Add(new TextBlock { Text = "拖入文件或文件夹即可收藏，原文件保留在原处。", Margin = new Thickness(6) });
                var add = new WrapPanel();
                add.Children.Add(Btn("添加文件", () => { var f = new Microsoft.Win32.OpenFileDialog { Multiselect = true }; if (f.ShowDialog() == true) { Favorite(f.FileNames); Reload(); } }));
                add.Children.Add(Btn("添加目录", () => { using (var f = new Forms.FolderBrowserDialog()) if (f.ShowDialog() == Forms.DialogResult.OK) { Favorite(new[] { f.SelectedPath }); Reload(); } }));
                var address = new TextBox { Width = 216, Padding = new Thickness(6), Margin = new Thickness(3), ToolTip = "完整的 HTTP 或 HTTPS 网址" };
                add.Children.Add(address);
                add.Children.Add(Btn("添加网址", () => {
                    var url=address.Text.Trim();
                    if (!Sector.ValidWeb(url)) throw new InvalidDataException("请填写完整的 HTTP 或 HTTPS 网址。");
                    Favorite(new[]{url}); address.Clear(); Reload();
                }));
                header.Children.Add(add);
            }
            panel.Children.Add(new ScrollViewer { Content = rows, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            w.Content = panel;
            void Filter()
            {
                string query = filter.Text.Trim();
                foreach (FrameworkElement row in rows.Children)
                    row.Visibility = ((string)row.Tag).IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0
                        ? Visibility.Visible : Visibility.Collapsed;
            }
            filter.TextChanged += (s, e) => Filter();
            void Reload()
            {
                rows.Children.Clear();
                IEnumerable<string> paths = Options.favorites.ToArray();
                if (recent) paths = new DirectoryInfo(Environment.GetFolderPath(Environment.SpecialFolder.Recent)).EnumerateFiles("*.lnk")
                    .Where(f => f.LastWriteTime > DateTime.Now.AddDays(-30)).OrderByDescending(f => f.LastWriteTime).Take(30).Select(f => f.FullName);
                foreach (var path in paths)
                {
                    var row = new DockPanel { Tag = path };
                    void right(Button b) { DockPanel.SetDock(b, Dock.Right); row.Children.Add(b); }
                    if (recent) right(Btn("收藏", () =>
                    {
                        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
                        string file = shell.CreateShortcut(path).TargetPath;
                        if (Local(new[] { file })) Favorite(new[] { file });
                    }));
                    else
                    {
                        right(Btn("移除", () => { Options.favorites.Remove(path); Save(); Reload(); }));
                        right(Btn("置顶", () => { Options.favorites.Remove(path); Options.favorites.Insert(0, path); Save(); Reload(); }));
                    }
                    string caption=recent?Path.GetFileNameWithoutExtension(path):Sector.ValidWeb(path)?path:Path.GetFileName(path);
                    var b = Btn(string.IsNullOrEmpty(caption)?path:caption, () => { w.Close(); Open(path); });
                    b.ToolTip = path; b.HorizontalContentAlignment = HorizontalAlignment.Left; row.Children.Add(b); rows.Children.Add(row);
                }
                Filter();
            }
            if (!recent) EnableFavoriteDrop(w, Reload);
            Reload();
            w.Closed += (s,e) => showFilePanel[index] = null;
            ShowPanel(w);
            showFilePanel[index] = () => { Reload(); ShowPanel(w); };
        }
        private static Window drag;
        private static bool latched;
        internal static void CancelDrag() { drag?.Close(); latched = false; }
        internal static bool DragTick(Settings settings, bool busy)
        {
            bool alt = Native.Pressed(0xA4), down = Native.Pressed(1);
            if (!Options.drag || busy || !alt || !down || Native.Pressed(27))
            {
                drag?.Close();
                if (Native.Pressed(27)) latched = true;
                if (!alt || !down) latched = false;
                return false;
            }
            if (latched) return true;
            latched = true;
            var origin = Native.GetForegroundWindow();
            string app = Native.ExecutableFor(origin);
            if (!string.Equals(Path.GetFileName(app), "explorer.exe", StringComparison.OrdinalIgnoreCase) || settings.Resolve(app) == null) return false;
            var items = new[] { "paths", "names", "favorite", "editor", "openWith", "copy", "move" }.Select(k => FileTool(k, null)).ToList();
            var mouse = Forms.Cursor.Position;
            var area = Forms.Screen.FromPoint(mouse).Bounds;
            double dpi = Native.Scale(mouse.X, mouse.Y);
            var dial = new Dial(items, settings.size, false, "松开鼠标", settings.look);
            var w = new Window
            {
                WindowStyle = WindowStyle.None,
                AllowsTransparency = true,
                Background = Paint.Ink("#01000000"),
                Topmost = true,
                ShowActivated = false,
                AllowDrop = true,
                ShowInTaskbar = false,
                ResizeMode = ResizeMode.NoResize,
                Width = area.Width / dpi,
                Height = area.Height / dpi
            };
            var canvas = new Canvas(); canvas.Children.Add(dial); w.Content = canvas;
            Canvas.SetLeft(dial, Math.Max(0, Math.Min(w.Width - dial.Width, (mouse.X - area.Left) / dpi - dial.Width / 2)));
            Canvas.SetTop(dial, Math.Max(0, Math.Min(w.Height - dial.Height, (mouse.Y - area.Top) / dpi - dial.Height / 2)));
            int Hit(DragEventArgs e)
            {
                var p = e.GetPosition(dial);
                return WheelMotion.EditorHit(p.X - dial.Width / 2, p.Y - dial.Height / 2, dial.Diameter, items.Count);
            }
            w.DragOver += (s, e) =>
            {
                dial.Selected = Hit(e); dial.InvalidateVisual();
                e.Effects = dial.Selected >= 0 && e.Data.GetDataPresent(DataFormats.FileDrop) ? e.AllowedEffects & DragDropEffects.Copy : DragDropEffects.None;
                e.Handled = true;
            };
            w.Drop += (s, e) =>
            {
                int i = Hit(e); e.Effects = DragDropEffects.None; e.Handled = true;
                try
                {
                    var files = e.Data.GetDataPresent(DataFormats.FileDrop, false) ? e.Data.GetData(DataFormats.FileDrop, false) as string[] : null;
                    if (i >= 0 && Native.Pressed(0xA4) && Local(files))
                        w.Dispatcher.BeginInvoke(new Action(() => Guard(() => FileAction(items[i].target, files))));
                }
                catch (Exception error) { Notify(error.Message); }
                finally { w.Close(); }
            };
            w.Closed += (s, e) => drag = null;
            w.SourceInitialized += (s, e) => Native.PlaceOverlay(new WindowInteropHelper(w).Handle, area.Left, area.Top, area.Width, area.Height);
            drag = w; w.Show(); return true;
        }
    }
}
