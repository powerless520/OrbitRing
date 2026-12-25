using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private static string[] WorkflowApplications()
        {
            var paths = new HashSet<string>(LocalApp.Comparer);
            foreach (var process in Process.GetProcesses()) {
                using (process) {
                    try {
                        string path = Native.ExecutableFor(process.MainWindowHandle);
                        if (path != null) paths.Add(path);
                    } catch (InvalidOperationException) { }
                    catch (System.ComponentModel.Win32Exception) { }
                }
            }
            foreach (var hive in new[] { Registry.CurrentUser, Registry.LocalMachine }) {
                using (var apps = hive.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths")) {
                    if (apps == null) continue;
                    foreach (var key in apps.GetSubKeyNames()) {
                        try {
                            using (var entry = apps.OpenSubKey(key)) {
                                var path = LocalApp.Canonical((entry?.GetValue("") as string)?.Trim('"'));
                                if (path != null) paths.Add(path);
                            }
                        } catch (UnauthorizedAccessException) { }
                        catch (System.Security.SecurityException) { }
                        catch (IOException) { }
                    }
                }
            }
            return paths.Where(File.Exists).OrderBy(p => Path.GetFileName(p), LocalApp.Comparer).ToArray();
        }

        private static Image WorkflowIcon(string path)
        {
            var image = new Image { Width = 28, Height = 28 };
            try {
                using (var icon = System.Drawing.Icon.ExtractAssociatedIcon(path))
                    if (icon != null) image.Source = Imaging.CreateBitmapSourceFromHIcon(icon.Handle,
                        Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
            } catch (ArgumentException) { }
            catch (IOException) { }
            catch (System.ComponentModel.Win32Exception) { }
            return image;
        }

        private static string PickSceneApp(Window owner)
        {
            string choice = null;
            var panel = new DockPanel { Margin = new Thickness(20) };
            var dialog = new Window {
                Title = "选择本机应用", Owner = owner, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                FontFamily = Paint.Font, Width = 558, Height = 506, Content = panel, ResizeMode = ResizeMode.NoResize
            };
            string[] apps = Array.Empty<string>();
            var rows = new StackPanel();
            var status = FixedLabel("正在查找已注册和正在运行的应用…", 346, 12, Paint.Muted);
            void Filter(string text) {
                rows.Children.Clear();
                var matches = apps.Where(p => p.IndexOf(text.Trim(), StringComparison.OrdinalIgnoreCase) >= 0).ToArray();
                foreach (var path in matches) {
                    var details = new StackPanel();
                    details.Children.Add(FixedLabel(Path.GetFileNameWithoutExtension(path), 393, 14, Paint.Dark, true));
                    details.Children.Add(FixedLabel(path, 393, 11, Paint.Muted));
                    var item = Button("", () => { choice = path; dialog.DialogResult = true; }, false, 474);
                    item.Content = Line(WorkflowIcon(path), Gap(details, 0, 12));
                    item.Height = 53; item.ToolTip = path;
                    rows.Children.Add(Gap(item, 5));
                }
                status.Text = matches.Length == 0 ? "没有匹配的应用，可浏览选择 .exe 文件。" :
                    matches.Length + " 个应用 · 点击选择，不会启动";
            }
            var search = Input("", Filter, 377);
            DockItem(panel, Line(FixedLabel("搜索名称或路径", 116, 13, Paint.Dark, true), search));
            DockItem(panel, Gap(Line(status, Button("浏览 .exe 文件…", () => {
                var picker = new OpenFileDialog { Filter = "本机应用|*.exe", Title = "选择本机应用" };
                if (picker.ShowDialog(dialog) != true) return;
                choice = LocalApp.Canonical(picker.FileName);
                if (choice != null) dialog.DialogResult = true;
                else MessageBox.Show(dialog, "请选择本机的 .exe 应用。", "无法绑定");
            })), 10), Dock.Bottom);
            panel.Children.Add(Gap(Scroll(rows), 8));
            dialog.Loaded += async (_, __) => {
                search.Focus();
                try {
                    apps = await Task.Run(WorkflowApplications);
                    if (dialog.IsVisible) Filter(search.Text);
                } catch (Exception) { status.Text = "未能列出应用，请浏览选择 .exe 文件。"; }
            };
            dialog.PreviewKeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) dialog.Close(); };
            return dialog.ShowDialog() == true ? choice : null;
        }
    }
}
