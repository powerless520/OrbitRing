using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using static OrbitRing.DesktopTools;

namespace OrbitRing
{
    internal sealed class MarkupWindow : Window
    {
        private readonly Canvas canvas = new Canvas { Background = Brushes.White };
        private readonly Image picture = new Image();
        private readonly Image overlay = new Image();
        private readonly ComboBox tool = Picker(new[] { "箭头", "矩形", "画笔", "马赛克", "实色遮挡", "文字", "裁剪" });
        private readonly ComboBox colors = Picker(new[] { "红色", "黑色", "白色", "蓝色", "黄色" });
        private readonly ComboBox sizes = Picker(new[] { "24", "16", "32", "48", "64" });
        private readonly TextBox words = new TextBox { Width = 184, Padding = new Thickness(5), Margin = new Thickness(3), MaxLength = 320, ToolTip = "选择文字，在图上点击定位，输入后点添加" };
        private readonly TextBlock status = new TextBlock { Margin = new Thickness(6), VerticalAlignment = VerticalAlignment.Center };
        private readonly List<BitmapSource> undo = new List<BitmapSource>(), redo = new List<BitmapSource>();
        private BitmapSource image;
        private Point? start, textPoint;
        private readonly List<Point> points = new List<Point>();
        private static ComboBox Picker(string[] options) => new ComboBox { ItemsSource = options, SelectedIndex = 0, MinWidth = 72, Padding = new Thickness(7), Margin = new Thickness(3) };
        private Brush Ink => new Brush[] { Brushes.Crimson, Brushes.Black, Brushes.White, Brushes.DodgerBlue, Brushes.Gold }[colors.SelectedIndex];

        internal MarkupWindow(BitmapSource source)
        {
            Title = "OrbitRing · 截图标注"; Width = Math.Min(1080, SystemParameters.WorkArea.Width); Height = Math.Min(750, SystemParameters.WorkArea.Height);
            FontFamily = Paint.Font; WindowStartupLocation = WindowStartupLocation.CenterScreen; Background = Paint.Ink("#F3F3FA");
            var root = new DockPanel { Background = Background }; Content = root;
            var top = new WrapPanel { Margin = new Thickness(8) };
            top.Children.Add(tool); top.Children.Add(colors); top.Children.Add(sizes); top.Children.Add(words);
            top.Children.Add(Btn("添加文字", AddText)); top.Children.Add(Btn("撤销", () => Restore(undo, redo))); top.Children.Add(Btn("重做", () => Restore(redo, undo)));
            DockPanel.SetDock(top, Dock.Top); root.Children.Add(top);
            var foot = new WrapPanel { Margin = new Thickness(8) };
            foot.Children.Add(Btn("复制并关闭", Copy)); foot.Children.Add(Btn("另存为", () => CaptureUI.SaveImage(image)));
            foot.Children.Add(Btn("贴图", () => CaptureUI.Pin(image))); foot.Children.Add(Btn("识字", () => CaptureUI.Recognize(image, false)));
            foot.Children.Add(Btn("翻译", () => CaptureUI.Recognize(image, true))); foot.Children.Add(status);
            DockPanel.SetDock(foot, Dock.Bottom); root.Children.Add(foot);
            canvas.Children.Add(picture); canvas.Children.Add(overlay); canvas.Cursor = Cursors.Cross;
            root.Children.Add(new Border { Background = Paint.Dark, Padding = new Thickness(14), Child = new Viewbox { Child = canvas, Stretch = Stretch.Uniform } });
            Display(source);
            canvas.MouseLeftButtonDown += (s, e) =>
            {
                var p = e.GetPosition(canvas);
                if (tool.SelectedIndex == 5) { textPoint = p; words.Focus(); status.Text = "输入文字后点「添加文字」"; return; }
                start = p; points.Clear(); points.Add(p); canvas.CaptureMouse();
            };
            canvas.MouseMove += (s, e) =>
            {
                if (!start.HasValue || !canvas.IsMouseCaptured) return;
                var p = e.GetPosition(canvas);
                if (tool.SelectedIndex == 2) points.Add(p);
                var drawing = new DrawingGroup();
                using (var dc = drawing.Open())
                {
                    dc.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, image.PixelWidth, image.PixelHeight));
                    Draw(dc, p, true);
                }
                overlay.Source = new DrawingImage(drawing);
            };
            canvas.MouseLeftButtonUp += (s, e) =>
            {
                if (!start.HasValue) return;
                var p = e.GetPosition(canvas);
                Guard(() =>
                {
                    if ((p - start.Value).Length < 2) return;
                    if (tool.SelectedIndex == 6)
                    {
                        var area = Region(p);
                        if (area.Width > 0 && area.Height > 0) Commit(new WriteableBitmap(new CroppedBitmap(image, area)));
                    }
                    else PaintImage(dc => Draw(dc, p, false));
                });
                Cancel();
            };
            canvas.LostMouseCapture += (s, e) => { start = null; overlay.Source = null; };
            PreviewKeyDown += (s, e) =>
            {
                if (e.Key == Key.Escape) { if (start.HasValue) Cancel(); else Close(); return; }
                if (words.IsKeyboardFocused || (Keyboard.Modifiers & ModifierKeys.Control) == 0) return;
                switch (e.Key)
                {
                    case Key.C: Guard(Copy); break;
                    case Key.S: Guard(() => CaptureUI.SaveImage(image)); break;
                    case Key.Z: if (Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)) Restore(redo, undo); else Restore(undo, redo); break;
                    case Key.Y: Restore(redo, undo); break;
                    default: return;
                }
                e.Handled = true;
            };
        }
        private void Copy() { Clipboard.SetImage(image); Close(); }
        private void Cancel() { start = null; overlay.Source = null; canvas.ReleaseMouseCapture(); }
        private void Display(BitmapSource value)
        {
            image = value; picture.Source = value; textPoint = null;
            canvas.Width = picture.Width = overlay.Width = value.PixelWidth;
            canvas.Height = picture.Height = overlay.Height = value.PixelHeight;
            status.Text = $"{value.PixelWidth} × {value.PixelHeight}   ·   拖动绘制，敏感内容请用实色遮挡";
        }
        private void Commit(BitmapSource next)
        {
            next.Freeze(); redo.Clear(); undo.Add(image);
            long bytes = 0;
            for (int i = undo.Count - 1; i >= 0; i--)
            {
                bytes += 4L * undo[i].PixelWidth * undo[i].PixelHeight;
                if (i < undo.Count - 1 && (bytes > 160L * 1024 * 1024 || undo.Count - i > 25)) { undo.RemoveRange(0, i + 1); break; }
            }
            Display(next);
        }
        private void Restore(List<BitmapSource> from, List<BitmapSource> to)
        {
            if (from.Count == 0) return;
            to.Add(image); Display(from[from.Count - 1]); from.RemoveAt(from.Count - 1);
        }
        private void PaintImage(Action<DrawingContext> draw)
        {
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                dc.DrawImage(image, new Rect(0, 0, image.PixelWidth, image.PixelHeight)); draw(dc);
            }
            var next = new RenderTargetBitmap(image.PixelWidth, image.PixelHeight, 96, 96, PixelFormats.Pbgra32);
            next.Render(visual); Commit(next);
        }
        private Int32Rect Region(Point end)
        {
            var r = Rect.Intersect(new Rect(start.Value, end), new Rect(0, 0, image.PixelWidth, image.PixelHeight));
            if (r.IsEmpty) return Int32Rect.Empty;
            int x = (int)r.Left, y = (int)r.Top;
            return new Int32Rect(x, y, (int)Math.Ceiling(r.Right) - x, (int)Math.Ceiling(r.Bottom) - y);
        }
        private void Draw(DrawingContext dc, Point p, bool preview)
        {
            var a = start.Value; var rect = new Rect(a, p);
            var pen = new Pen(Ink, 4) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
            switch (tool.SelectedIndex)
            {
                case 0:
                    var direction = p - a; if (direction.Length < 1) return; direction.Normalize();
                    var side = new Vector(direction.Y, -direction.X);
                    dc.DrawLine(pen, a, p); dc.DrawLine(pen, p, p - direction * 17 + side * 8); dc.DrawLine(pen, p, p - direction * 17 - side * 8); break;
                case 1: dc.DrawRectangle(null, pen, rect); break;
                case 2: for (int i = 1; i < points.Count; i++) dc.DrawLine(pen, points[i - 1], points[i]); break;
                case 3:
                    if (preview) { dc.DrawRectangle(Paint.Ink("#60909090"), pen, rect); break; }
                    var area = Region(p); if (area.Width < 1 || area.Height < 1) return;
                    var crop = new CroppedBitmap(image, area);
                    var scaled = new TransformedBitmap(crop, new ScaleTransform(Math.Max(1, area.Width / 14) / (double)area.Width,
                        Math.Max(1, area.Height / 14) / (double)area.Height));
                    var tile = new DrawingVisual(); RenderOptions.SetBitmapScalingMode(tile, BitmapScalingMode.NearestNeighbor);
                    using (var g = tile.RenderOpen()) g.DrawImage(scaled, new Rect(0, 0, area.Width, area.Height));
                    var result = new RenderTargetBitmap(area.Width, area.Height, 96, 96, PixelFormats.Pbgra32);
                    result.Render(tile); dc.DrawImage(result, new Rect(area.X, area.Y, area.Width, area.Height)); break;
                case 4: dc.DrawRectangle(Ink, null, rect); break;
                case 6: dc.DrawRectangle(Paint.Ink("#204D6DFF"), new Pen(Brushes.DodgerBlue, 2) { DashStyle = DashStyles.Dash }, rect); break;
            }
        }
        private void AddText()
        {
            if (!textPoint.HasValue || string.IsNullOrWhiteSpace(words.Text)) { status.Text = "请选择文字工具，在图上点击并填写文字。"; return; }
            var at = textPoint.Value;
            var text = new FormattedText(words.Text, System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                new Typeface(Paint.Font, FontStyles.Normal, FontWeights.Bold, FontStretches.Normal), int.Parse((string)sizes.SelectedItem), Ink, 1);
            PaintImage(dc => dc.DrawText(text, at)); words.Clear();
        }
    }
}
