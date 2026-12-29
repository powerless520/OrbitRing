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
        private readonly Canvas canvas = new Canvas { Background = Brushes.White, Focusable = true };
        private readonly Image picture = new Image();
        private readonly Image overlay = new Image();
        private readonly ComboBox tool = Picker(new[] { "箭头", "矩形", "画笔", "马赛克", "实色遮挡", "文字", "裁剪" });
        private readonly ComboBox colors = Picker(new[] { "红色", "黑色", "白色", "蓝色", "黄色" });
        private readonly ComboBox sizes = Picker(new[] { "24", "16", "32", "48", "64" });
        private readonly TextBox words = new TextBox { Width = 184, Padding = new Thickness(5), Margin = new Thickness(3), MaxLength = 320,
            AcceptsReturn = true, MaxLines = 3, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            ToolTip = "选择文字，在图上点击定位。回车添加，Shift + 回车换行" };
        private readonly TextBlock status = new TextBlock { Margin = new Thickness(6), VerticalAlignment = VerticalAlignment.Center };
        // Drawings are frozen and shared by history snapshots. Selection handles never enter the output.
        private sealed class Sheet
        {
            internal BitmapSource Background;
            internal List<Drawing> Marks = new List<Drawing>();
            internal HashSet<int> Mosaics = new HashSet<int>();
            internal Sheet Copy() => new Sheet { Background = Background, Marks = new List<Drawing>(Marks),
                Mosaics = new HashSet<int>(Mosaics) };
        }
        private readonly List<Sheet> undo = new List<Sheet>(), redo = new List<Sheet>();
        private Sheet sheet;
        private int selected = -1;
        private bool editing, resizing;
        private BitmapSource image => sheet.Marks.Count == 0 ? sheet.Background : Render();
        private Rect Bounds => new Rect(0, 0, canvas.Width, canvas.Height);
        private double Grip => Math.Max(3, canvas.Width / Math.Max(1, ActualWidth) * 7);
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
            Display(new Sheet { Background = source });
            tool.SelectionChanged += (s, e) => { selected = -1; textPoint = null; Cancel(); };
            words.PreviewKeyDown += (s, e) => {
                if (e.Key == Key.Enter && !Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)) { e.Handled = true; if (!e.IsRepeat) Guard(AddText); }
            };
            canvas.MouseLeftButtonDown += (s, e) =>
            {
                var p = e.GetPosition(canvas);
                canvas.Focus(); textPoint = null;
                // With a masking tool, drag over an unrelated mark to cover it. Tap first to edit it.
                int previous = selected;
                editing = tool.SelectedIndex != 6 && SelectMark(p) &&
                    (selected == previous || (tool.SelectedIndex != 3 && tool.SelectedIndex != 4));
                if (!editing) {
                    selected = -1;
                    overlay.Source = null;
                    if (tool.SelectedIndex == 5) { textPoint = p; words.Focus(); status.Text = "回车添加，Shift + 回车换行"; return; }
                }
                start = p; points.Clear(); points.Add(p); canvas.CaptureMouse();
            };
            canvas.MouseMove += (s, e) =>
            {
                if (!start.HasValue || !canvas.IsMouseCaptured) return;
                var p = e.GetPosition(canvas);
                if (editing) { Preview(TransformMark(p)); return; }
                if (tool.SelectedIndex == 2) points.Add(p);
                var drawing = new DrawingGroup();
                using (var dc = drawing.Open())
                {
                    dc.DrawRectangle(Brushes.Transparent, null, Bounds);
                    dc.PushClip(new RectangleGeometry(Bounds)); Draw(dc, p); dc.Pop();
                }
                overlay.Source = new DrawingImage(drawing);
            };
            canvas.MouseLeftButtonUp += (s, e) =>
            {
                if (!start.HasValue) return;
                var p = e.GetPosition(canvas);
                Guard(() =>
                {
                    if ((p - start.Value).Length < 2) {
                        if (tool.SelectedIndex != 6) SelectMark(p);
                        return;
                    }
                    if (editing) {
                        Commit(Edited(TransformMark(p)));
                    }
                    else if (tool.SelectedIndex == 6)
                    {
                        var area = Region(p);
                        if (area.Width > 0 && area.Height > 0) Crop(area);
                    }
                    else if (tool.SelectedIndex == 3) {
                        var area = Region(p);
                        if (area.Width > 0 && area.Height > 0) {
                            var next = sheet.Copy();
                            var box = new Rect(area.X, area.Y, area.Width, area.Height);
                            next.Marks.Add(Mosaic(sheet, sheet.Marks.Count, box));
                            selected = next.Marks.Count - 1;
                            next.Mosaics.Add(selected);
                            Commit(next);
                        }
                    }
                    else PaintImage(dc => Draw(dc, p));
                });
                Cancel();
            };
            canvas.LostMouseCapture += (s, e) => ResetPreview();
            PreviewKeyDown += (s, e) =>
            {
                if (e.Key == Key.Escape) { if (start.HasValue) Cancel(); else if (selected >= 0) { selected = -1; Cancel(); } else Close(); return; }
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
        private void Cancel() { canvas.ReleaseMouseCapture(); ResetPreview(); }

        private void ResetPreview()
        {
            start = null; editing = false;
            Preview(selected >= 0 ? sheet.Marks[selected] : null);
        }

        private bool SelectMark(Point p)
        {
            resizing = selected >= 0 && (sheet.Marks[selected].Bounds.BottomRight - p).Length <= Grip * 2;
            if (!resizing) selected = sheet.Marks.FindLastIndex(d => {
                var bounds = d.Bounds;
                bounds.Inflate(Grip, Grip);
                if (!bounds.Contains(p)) return false;
                // A hollow rectangle or diagonal arrow should not intercept clicks on empty space.
                var group = (DrawingGroup)d;
                var map = group.Transform?.Value ?? Matrix.Identity;
                if (!map.HasInverse) return false;
                map.Invert();
                var local = map.Transform(p);
                foreach (var part in group.Children) {
                    if (!(part is GeometryDrawing shape) || shape.Brush != null) return true;
                    var hit = new Pen(Brushes.Black, shape.Pen.Thickness + 2 * Grip * map.M11);
                    if (shape.Geometry.StrokeContains(hit, local)) return true;
                }
                return false;
            });
            return selected >= 0;
        }

        private Drawing TransformMark(Point p)
        {
            var mark = sheet.Marks[selected];
            var box = mark.Bounds;
            var delta = p - start.Value;
            var map = Matrix.Identity;
            if (resizing) {
                var diagonal = box.BottomRight - box.TopLeft;
                double factor = 1 + Vector.Multiply(delta, diagonal) / Math.Max(1, diagonal.LengthSquared);
                double limit = Math.Min((canvas.Width - box.Left) / box.Width, (canvas.Height - box.Top) / box.Height);
                factor = Math.Max(0.05, Math.Min(limit, factor));
                map.ScaleAt(factor, factor, box.Left, box.Top);
            } else {
                map.Translate(Math.Max(Math.Min(0, -box.Left), Math.Min(delta.X, Math.Max(0, canvas.Width - box.Right))),
                    Math.Max(Math.Min(0, -box.Top), Math.Min(delta.Y, Math.Max(0, canvas.Height - box.Bottom))));
            }
            return Transformed(mark, map);
        }

        private static Drawing Transformed(Drawing mark, Matrix map)
        {
            var original = (DrawingGroup)mark;
            var moved = new DrawingGroup {
                Children = original.Children,
                Transform = new MatrixTransform(Matrix.Multiply(original.Transform?.Value ?? Matrix.Identity, map))
            };
            moved.Freeze();
            return moved;
        }

        private void Crop(Int32Rect area)
        {
            var next = new Sheet { Background = new WriteableBitmap(new CroppedBitmap(sheet.Background, area)) };
            var bounds = new Rect(area.X, area.Y, area.Width, area.Height);
            var offset = Matrix.Identity;
            offset.Translate(-area.X, -area.Y);
            for (int i = 0; i < sheet.Marks.Count; i++) {
                var visible = Rect.Intersect(bounds, sheet.Marks[i].Bounds);
                if (visible.IsEmpty || visible.Width <= 0 || visible.Height <= 0) continue;
                if (sheet.Mosaics.Contains(i)) {
                    visible.Offset(-area.X, -area.Y);
                    next.Mosaics.Add(next.Marks.Count);
                    next.Marks.Add(Mosaic(next, next.Marks.Count, visible));
                } else next.Marks.Add(Transformed(sheet.Marks[i], offset));
            }
            selected = -1;
            Commit(next);
        }

        // Sample only earlier layers at the new location. Never move old pixels along with the mask.
        private static Drawing Mosaic(Sheet source, int index, Rect box)
        {
            int w = Math.Max(1, (int)box.Width / 14), h = Math.Max(1, (int)box.Height / 14);
            var tile = new DrawingVisual();
            using (var dc = tile.RenderOpen()) {
                dc.PushTransform(new ScaleTransform(w / box.Width, h / box.Height));
                dc.PushTransform(new TranslateTransform(-box.X, -box.Y));
                dc.DrawImage(source.Background, new Rect(0, 0, source.Background.PixelWidth, source.Background.PixelHeight));
                for (int i = 0; i < index; i++)
                    if (source.Marks[i].Bounds.IntersectsWith(box)) dc.DrawDrawing(source.Marks[i]);
                dc.Pop(); dc.Pop();
            }
            var pixels = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
            pixels.Render(tile); pixels.Freeze();
            var result = new DrawingGroup();
            RenderOptions.SetBitmapScalingMode(result, BitmapScalingMode.NearestNeighbor);
            using (var dc = result.Open()) dc.DrawImage(pixels, box);
            result.Freeze();
            return result;
        }

        private Sheet Edited(Drawing replacement)
        {
            var next = sheet.Copy();
            next.Marks[selected] = replacement;
            for (int i = selected; i < next.Marks.Count; ++i)
                if (next.Mosaics.Contains(i))
                    next.Marks[i] = Mosaic(next, i, next.Marks[i].Bounds);
            return next;
        }

        private void Compose(DrawingContext dc, Sheet source)
        {
            dc.PushClip(new RectangleGeometry(Bounds));
            dc.DrawImage(source.Background, Bounds);
            foreach (var mark in source.Marks) dc.DrawDrawing(mark);
            dc.Pop();
        }

        private void Preview(Drawing active)
        {
            var drawing = new DrawingGroup();
            var source = active != null && selected >= 0 && active != sheet.Marks[selected] ? Edited(active) : sheet;
            using (var dc = drawing.Open()) Compose(dc, source);
            picture.Source = new DrawingImage(drawing);
            if (active == null) { overlay.Source = null; return; }
            var handles = new DrawingGroup();
            using (var dc = handles.Open()) {
                dc.DrawRectangle(Brushes.Transparent, null, Bounds);
                dc.PushClip(new RectangleGeometry(Bounds));
                dc.DrawRectangle(null, new Pen(Brushes.DodgerBlue, Grip / 4) { DashStyle = DashStyles.Dash }, active.Bounds);
                dc.DrawEllipse(Brushes.DodgerBlue, new Pen(Brushes.White, Grip / 4), active.Bounds.BottomRight, Grip, Grip);
                dc.Pop();
            }
            overlay.Source = new DrawingImage(handles);
        }

        private BitmapSource Render()
        {
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen()) Compose(dc, sheet);
            var result = new RenderTargetBitmap((int)canvas.Width, (int)canvas.Height, 96, 96, PixelFormats.Pbgra32);
            result.Render(visual); result.Freeze(); return result;
        }

        private void Display(Sheet value)
        {
            sheet = value; textPoint = null;
            canvas.Width = picture.Width = overlay.Width = value.Background.PixelWidth;
            canvas.Height = picture.Height = overlay.Height = value.Background.PixelHeight;
            status.Text = selected < 0 ? "敏感内容请用实色遮挡，点已有标注可调整" : "拖动标注移动，拖右下角缩放";
            ResetPreview();
        }
        private void Commit(Sheet next)
        {
            redo.Clear(); undo.Add(sheet);
            long bytes = 0;
            BitmapSource last = null;
            for (int i = undo.Count - 1; i >= 0; i--) {
                var bitmap = undo[i].Background;
                if (bitmap != last) bytes += 4L * bitmap.PixelWidth * bitmap.PixelHeight;
                last = bitmap;
                if (i < undo.Count - 1 && (bytes > 160L * 1024 * 1024 || undo.Count - i > 25)) { undo.RemoveRange(0, i + 1); break; }
            }
            Display(next);
        }
        private void Restore(List<Sheet> from, List<Sheet> to)
        {
            if (from.Count == 0) return;
            selected = -1; to.Add(sheet); Display(from[from.Count - 1]); from.RemoveAt(from.Count - 1);
        }
        private void PaintImage(Action<DrawingContext> draw)
        {
            var drawing = new DrawingGroup();
            using (var dc = drawing.Open()) draw(dc);
            if (drawing.Bounds.IsEmpty) return;
            drawing.Freeze();
            var next = sheet.Copy();
            next.Marks.Add(drawing);
            selected = next.Marks.Count - 1;
            Commit(next);
        }
        private Int32Rect Region(Point end)
        {
            var r = Rect.Intersect(new Rect(start.Value, end), Bounds);
            if (r.IsEmpty) return Int32Rect.Empty;
            int x = (int)r.Left, y = (int)r.Top;
            return new Int32Rect(x, y, (int)Math.Ceiling(r.Right) - x, (int)Math.Ceiling(r.Bottom) - y);
        }
        private void Draw(DrawingContext dc, Point p)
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
                case 3: dc.DrawRectangle(Paint.Ink("#60909090"), pen, rect); break;
                case 4: dc.DrawRectangle(Ink, null, rect); break;
                case 6: dc.DrawRectangle(Paint.Ink("#204D6DFF"), new Pen(Brushes.DodgerBlue, 2) { DashStyle = DashStyles.Dash }, rect); break;
            }
        }
        internal static void CheckEditing()
        {
            var source = new WriteableBitmap(500, 180, 96, 96, PixelFormats.Pbgra32, null);
            var window = new MarkupWindow(source);
            try {
                window.textPoint = new Point(24, 24);
                window.words.Text = "ABC\nDEF";
                window.AddText();
                var box = window.sheet.Marks[0].Bounds;
                window.start = box.TopLeft;
                var moved = window.TransformMark(box.TopLeft + new Vector(20, 0));
                window.resizing = true;
                window.start = box.BottomRight;
                var scaled = window.TransformMark(box.BottomRight + (box.BottomRight - box.TopLeft));
                if (Math.Abs(moved.Bounds.X - box.X - 20) > .01 || Math.Abs(scaled.Bounds.Width - 2 * box.Width) > .01)
                    throw new InvalidOperationException("Markup transform failed");
                window.Restore(window.undo, window.redo);
                if (window.image != source) throw new InvalidOperationException("Markup undo failed");
                window.Restore(window.redo, window.undo);
                if (window.image == source) throw new InvalidOperationException("Markup redo failed");
                window.Crop(new Int32Rect(10, 10, 440, 160));
                if (window.sheet.Marks.Count != 1 || Math.Abs(window.sheet.Marks[0].Bounds.Left - box.Left + 10) > .01)
                    throw new InvalidOperationException("Crop lost editable text");
                window.PaintImage(dc => dc.DrawRectangle(Brushes.Red, null, new Rect(240, 20, 80, 80)));
                var mask = window.sheet.Copy();
                mask.Mosaics.Add(mask.Marks.Count);
                mask.Marks.Add(Mosaic(mask, mask.Marks.Count, new Rect(140, 30, 56, 56)));
                window.selected = mask.Marks.Count - 1;
                window.Commit(mask);
                window.resizing = false;
                window.start = new Point(140, 30);
                window.Commit(window.Edited(window.TransformMark(new Point(250, 30))));
                var movedMask = (DrawingGroup)window.sheet.Marks[window.selected];
                var pixel = new byte[4];
                ((BitmapSource)((ImageDrawing)movedMask.Children[0]).ImageSource).CopyPixels(new Int32Rect(1, 1, 1, 1), pixel, 4, 0);
                if (pixel[2] != 255 || pixel[3] != 255) throw new InvalidOperationException("Moved mosaic kept stale pixels");
            } finally { window.Close(); }
        }

        private void AddText()
        {
            if (!textPoint.HasValue || string.IsNullOrWhiteSpace(words.Text)) { status.Text = "请选择文字工具，在图上点击并填写文字。"; return; }
            var at = textPoint.Value;
            var text = new FormattedText(words.Text, System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight,
                new Typeface(Paint.Font, FontStyles.Normal, FontWeights.Bold, FontStretches.Normal), int.Parse((string)sizes.SelectedItem), Ink, 1);
            PaintImage(dc => dc.DrawText(text, at)); words.Clear(); canvas.Focus();
        }
    }
}
