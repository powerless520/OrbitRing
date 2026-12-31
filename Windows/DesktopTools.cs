using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static partial class DesktopTools
    {
        internal static ToolOptions Options = new ToolOptions();
        internal static Action Save = () => { };
        internal static Action<string> Notify = s => MessageBox.Show(s, "Vekori");
        internal static Button Btn(string title, Action run)
        {
            var b = new Button
            {
                Content = title,
                Padding = new Thickness(10, 6, 10, 6),
                Margin = new Thickness(3),
                Background = Paint.White,
                BorderBrush = Paint.Ink("#D5D1E8"),
                Foreground = Paint.Dark,
                MinHeight = 31
            };
            b.Click += (s, e) => Guard(run);
            return b;
        }
        internal static void Guard(Action run)
        {
            try { run(); } catch (Exception ex) { MessageBox.Show(ex.Message, "Vekori"); }
        }
        internal static Window Panel(string title, double width, double height)
        {
            var w = new Window
            {
                Title = "Vekori · " + title,
                Width = Math.Min(width, SystemParameters.WorkArea.Width),
                Height = Math.Min(height, SystemParameters.WorkArea.Height),
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                FontFamily = Paint.Font,
                FontSize = 14,
                Background = Paint.Ink("#F6F6FC")
            };
            w.PreviewKeyDown += (s, e) => { if (e.Key == System.Windows.Input.Key.Escape) w.Close(); };
            return w;
        }
        internal static async void OpenTarget(Func<Task<bool>> launch)
        {
            try {
                if (!await launch()) Notify("已发送打开请求，未确认窗口切到前台。");
            } catch (Exception ex) { Notify(ex.Message); }
        }
        internal static void Open(string path) => OpenTarget(() => Native.OpenShell(path, default));
        internal static void ShowPanel(Window window)
        {
            if (!window.IsVisible) window.Show();
            var handle = new WindowInteropHelper(window).Handle;
            OpenTarget(() => Native.FocusPanel(handle));
        }

        internal static async void Send(IntPtr original, string chord, bool requireFocus = false)
        {
            for (int i = 0; i < 35; i++)
            {
                if (requireFocus && Native.GetForegroundWindow() != original) break;
                if (original != IntPtr.Zero && Native.GetForegroundWindow() == original &&
                    !Native.Pressed(18) && !Native.Pressed(17) && !Native.Pressed(16))
                {
                    Guard(() => Forms.SendKeys.SendWait(chord));
                    return;
                }
                await Task.Delay(20);
            }
            Notify("目标窗口没有获得焦点，已取消按键。");
        }

        internal static void Run(Sector item, IntPtr original)
        {
            switch (ColorTools.IsTool(item.kind) ? item.kind : item.target)
            {
                case "clipboard": case "clips": ShowHistory(false); break;
                case "recentShots": ShowHistory(true); break;
                case "plain":
                case "smart":
                    if (original == IntPtr.Zero || Native.GetForegroundWindow() != original) return;
                    if (Clipboard.ContainsFileDropList()) Clipboard.SetText(string.Join(Environment.NewLine, Clipboard.GetFileDropList().Cast<string>()));
                    else if (item.target == "smart" && Clipboard.ContainsImage()) { /* paste unchanged */ }
                    else if (Clipboard.ContainsText()) Clipboard.SetText(Clipboard.GetText());
                    else { Notify("没有可粘贴的内容。"); return; }
                    Send(original, "^v"); break;
                case "color": PickColor(Options.DefaultColor); break;
                case "colorHex": case "hex": PickColor("HEX"); break;
                case "colorRGB": case "rgb": PickColor("RGB"); break;
                case "colorHSL": PickColor("HSL"); break;
                case "recentColors": ShowColors(); break;
                case "textTools": TextPanel(); break;
                case "recent": case "favorites": FileList(item.target == "recent"); break;
                case "pin": case "ocr": case "translate": case "saveAs": case "edit": new Snip(item.target).Show(); break;
                default:
                    if (item.selection != null) FileAction(item.target, item.selection);
                    else if (item.target.StartsWith("key:") && Chord.Valid(item.target.Substring(4))) Send(original, item.target.Substring(4));
                    else throw new InvalidOperationException("此工具不可用。");
                    break;
            }
        }
        private static readonly List<System.Drawing.Color> colors = new List<System.Drawing.Color>();
        private static ContextMenu colorMenu;
        private static void ClearColors()
        {
            colors.Clear();
            if (colorMenu != null) colorMenu.IsOpen = false;
            colorMenu = null;
        }
        private static void CopyColor(System.Drawing.Color c, string format)
        {
            var code = ColorTools.Format(c.R, c.G, c.B, format);
            Clipboard.SetText(code);
            colors.RemoveAll(old => old.ToArgb() == c.ToArgb());
            colors.Insert(0, c);
            if (colors.Count > 12) colors.RemoveAt(colors.Count - 1);
            Notify("已复制 " + code);
        }
        private static void ShowColors()
        {
            if (colors.Count == 0) { Notify("暂无颜色，请先在屏幕上取色"); return; }
            var menu = new ContextMenu();
            foreach (var color in colors) {
                var row = new MenuItem {
                    Header = ColorTools.Format(color.R, color.G, color.B, Options.DefaultColor),
                    Icon = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(3),
                        Background = new SolidColorBrush(Color.FromRgb(color.R, color.G, color.B)),
                        BorderBrush = Brushes.LightGray, BorderThickness = new Thickness(1) }
                };
                row.Click += (s, e) => Guard(() => CopyColor(color, Options.DefaultColor));
                menu.Items.Add(row);
            }
            menu.Items.Add(new Separator());
            var clear = new MenuItem { Header = "清空最近颜色" };
            clear.Click += (s, e) => ClearColors();
            menu.Items.Add(clear);
            menu.Closed += (s, e) => { if (colorMenu == menu) colorMenu = null; };
            colorMenu = menu;
            menu.IsOpen = true;
        }

        private static void PickColor(string format)
        {
            var p = Forms.Cursor.Position;
            var bounds = Forms.Screen.FromPoint(p).Bounds;
            var w = new Window
            {
                WindowStyle = WindowStyle.None,
                Topmost = true,
                ShowInTaskbar = false,
                AllowsTransparency = true,
                Background = Paint.Ink("#01000000"),
                Cursor = System.Windows.Input.Cursors.Cross,
                ResizeMode = ResizeMode.NoResize
            };
            w.Loaded += (s, e) =>
            {
                Native.PlaceOverlay(new WindowInteropHelper(w).Handle, bounds.X, bounds.Y, bounds.Width, bounds.Height);
                w.Activate();
            };
            w.MouseRightButtonDown += (s, e) => w.Close();
            w.KeyDown += (s, e) => { if (e.Key == System.Windows.Input.Key.Escape) w.Close(); };
            w.MouseLeftButtonDown += async (s, e) =>
            {
                var pos = Forms.Cursor.Position; w.Close(); await Task.Delay(90);
                Guard(() =>
                {
                    using (var image = new System.Drawing.Bitmap(1, 1))
                    {
                        using (var g = System.Drawing.Graphics.FromImage(image)) g.CopyFromScreen(pos, System.Drawing.Point.Empty, image.Size);
                        CopyColor(image.GetPixel(0, 0), format);
                    }
                });
            };
            w.Show();
        }

        private sealed class Clip
        {
            internal string text;
            internal BitmapSource image;
            internal bool pinned;
            internal long Size => image == null ? 0 : 4L * image.PixelWidth * image.PixelHeight;
        }
        private static readonly List<Clip> clips = new List<Clip>(), shots = new List<Clip>();
        private static Window history;
        private static HwndSource source;
        private static bool listening;
        [DllImport("user32.dll")] private static extern bool AddClipboardFormatListener(IntPtr window);
        [DllImport("user32.dll")] private static extern bool RemoveClipboardFormatListener(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetClipboardOwner();
        internal static void Init(Window window, ToolOptions options)
        {
            Options = options;
            source = HwndSource.FromHwnd(new WindowInteropHelper(window).Handle);
            source.AddHook(Watch);
            Refresh();
        }
        internal static readonly DesktopSession Session = new DesktopSession();
        private static uint? ignoredClipboard;

        internal static bool UpdateSession(bool locked, bool sleeping)
        {
            if (!Session.Update(locked, sleeping)) return false;
            RefreshClipboardListener();
            if (Session.Suspended) ResetHistory();
            return true;
        }
        internal static void ResetHistory()
        {
            CaptureUI.DismissPreview();
            ClearColors(); clips.Clear(); shots.Clear(); searchWindow?.Close(); history?.Close(); drag?.Close();
        }
        internal static void Refresh()
        {
            searchWindow?.Close();
            if (!Options.drag) drag?.Close();
            if (!Options.clipboard) { Options.images = false; clips.Clear(); }
            if (!Options.images) clips.RemoveAll(c => c.image != null);
            if (!Options.shots) shots.Clear();
            RefreshClipboardListener();
        }
        private static void RefreshClipboardListener()
        {
            bool enabled = Options.clipboard && !Session.Suspended;
            if (source == null || source.IsDisposed || listening == enabled) return;
            if (enabled) {
                // Ignore messages already queued before resuming. Do not fetch
                // the clipboard contents to establish the baseline.
                ignoredClipboard = ScreenshotClipboard.GetClipboardSequenceNumber();
                listening = AddClipboardFormatListener(source.Handle);
            }
            else { RemoveClipboardFormatListener(source.Handle); listening = false; }
        }
        private static IntPtr Watch(IntPtr hwnd, int message, IntPtr wp, IntPtr lp, ref bool handled)
        {
            if (message != 0x031D || !listening || !Options.clipboard || Session.Suspended) return IntPtr.Zero;
            if (ignoredClipboard.HasValue) {
                var number = ScreenshotClipboard.GetClipboardSequenceNumber();
                if (number == 0 || number == ignoredClipboard.Value) return IntPtr.Zero;
                ignoredClipboard = null;
            }
            var session = Session.Token;
            try
            {
                if (Options.excluded.Count > 0)
                {
                    var owner = Native.ExecutableFor(GetClipboardOwner());
                    var front = Native.ExecutableFor(Native.GetForegroundWindow());
                    if (owner == null || front == null || Options.excluded.Contains(owner, LocalApp.Comparer) ||
                        Options.excluded.Contains(front, LocalApp.Comparer)) return IntPtr.Zero;
                }
                var data = Clipboard.GetDataObject();
                if (data == null || data.GetFormats(false).Any(f => f == "ExcludeClipboardContentFromMonitorProcessing" ||
                    f == "CanIncludeInClipboardHistory" || f == "Clipboard Viewer Ignore" || f == "CanUploadToCloudClipboard" ||
                    f == "org.nspasteboard.ConcealedType" || f == "org.nspasteboard.TransientType")) return IntPtr.Zero;
                if (Options.images && Clipboard.ContainsImage())
                {
                    var bitmap = Clipboard.GetImage();
                    if (bitmap == null || 4L * bitmap.PixelWidth * bitmap.PixelHeight > 16 * 1024 * 1024) return IntPtr.Zero;
                    var copy = new WriteableBitmap(bitmap); copy.Freeze();
                    if (!session.IsCancellationRequested) Remember(clips, new Clip { image = copy }, 20, 48);
                }
                else if (Clipboard.ContainsText())
                {
                    string value = Clipboard.GetText();
                    if (!session.IsCancellationRequested && !string.IsNullOrWhiteSpace(value) && Encoding.UTF8.GetByteCount(value) <= 16384)
                        Remember(clips, new Clip { text = value }, 20, 48);
                }
            }
            catch (Exception) { /* Another application may have changed the clipboard. */ }
            return IntPtr.Zero;
        }
        internal static void RememberShot(BitmapSource bitmap)
        {
            if (Options.shots && !Session.Suspended) Remember(shots, new Clip { image = bitmap }, 6, 64);
        }
        private static void Remember(List<Clip> list, Clip entry, int limit, int mb)
        {
            if (entry.Size > mb * 1048576L) return;
            var previous = list.FirstOrDefault(c => entry.text != null ? c.text == entry.text : c.image != null && SameImage(c.image, entry.image));
            if (previous != null) { entry.pinned = previous.pinned; list.Remove(previous); }
            list.Insert(0, entry);
            while (list.Count > limit || list.Sum(c => c.Size) > mb * 1048576L) list.Remove(list.LastOrDefault(c => !c.pinned) ?? list.Last());
        }
        private static bool SameImage(BitmapSource a, BitmapSource b)
        {
            if (a.PixelWidth != b.PixelWidth || a.PixelHeight != b.PixelHeight || a.Format != b.Format) return false;
            int stride = (a.PixelWidth * a.Format.BitsPerPixel + 7) / 8;
            var x = new byte[stride]; var y = new byte[stride];
            for (int i = 0; i < a.PixelHeight; i++)
            {
                var row = new Int32Rect(0, i, a.PixelWidth, 1);
                a.CopyPixels(row, x, stride, 0); b.CopyPixels(row, y, stride, 0);
                if (!x.SequenceEqual(y)) return false;
            }
            return true;
        }
        internal static void ShowHistory(bool screenshots)
        {
            history?.Close();
            var list = screenshots ? shots : clips;
            var w = Panel(screenshots ? "最近截图" : "剪贴板历史", 650, 490);
            history = w; w.Closed += (s, e) => history = null;
            var area = new DockPanel { Margin = new Thickness(16) };
            w.Content = area;
            var header = new WrapPanel();
            var query = new TextBox { Width = 212, Margin = new Thickness(3), Padding = new Thickness(6), ToolTip = "搜索文本" };
            var filter = new ComboBox { ItemsSource = new[] { "全部", "文字", "图片" }, SelectedIndex = 0, Width = 82, Margin = new Thickness(3) };
            var stack = new StackPanel();
            Action draw = () =>
            {
                stack.Children.Clear();
                foreach (var entry in list.OrderByDescending(x => x.pinned).ToArray())
                {
                    if (filter.SelectedIndex == 1 && entry.text == null || filter.SelectedIndex == 2 && entry.image == null ||
                        (entry.text ?? "图片").IndexOf(query.Text, StringComparison.OrdinalIgnoreCase) < 0) continue;
                    var row = new DockPanel { Margin = new Thickness(3), Background = Paint.White };
                    void right(Button b) { DockPanel.SetDock(b, Dock.Right); row.Children.Add(b); }
                    right(Btn("移除", () => { list.Remove(entry); ShowHistory(screenshots); }));
                    if (!screenshots) right(Btn(entry.pinned ? "取消置顶" : "置顶", () => { entry.pinned = !entry.pinned; ShowHistory(false); }));
                    if (entry.image != null) right(Btn("标注", () => CaptureUI.Edit(entry.image)));
                    right(Btn("复制", () => { if (entry.image == null) Clipboard.SetText(entry.text); else Clipboard.SetImage(entry.image); w.Close(); }));
                    if (entry.image != null) row.Children.Add(new Image { Source = entry.image, Height = 85, Stretch = Stretch.Uniform });
                    else row.Children.Add(new TextBlock
                    {
                        Text = entry.text.Replace("\r", " ").Replace("\n", " "),
                        ToolTip = entry.text,
                        TextTrimming = TextTrimming.CharacterEllipsis,
                        Margin = new Thickness(7),
                        VerticalAlignment = VerticalAlignment.Center
                    });
                    stack.Children.Add(row);
                }
                if (stack.Children.Count == 0) stack.Children.Add(new TextBlock { Text = "暂无记录。可在偏好设置中开启记录，仅保留在内存中。", Margin = new Thickness(9, 25, 5, 5) });
            };
            if (!screenshots) { header.Children.Add(query); header.Children.Add(filter); }
            header.Children.Add(Btn("清空记录", () => { list.Clear(); draw(); }));
            header.Children.Add(Btn("管理", () => { w.Close(); SettingsWindow(); }));
            query.TextChanged += (s, e) => draw(); filter.SelectionChanged += (s, e) => draw();
            DockPanel.SetDock(header, Dock.Top); area.Children.Add(header);
            area.Children.Add(new ScrollViewer { Content = stack, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
            draw(); ShowPanel(w);
        }
    }
}
