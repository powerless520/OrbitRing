using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Point = System.Drawing.Point;
using Rectangle = System.Drawing.Rectangle;

namespace OrbitRing
{
    // One passive surface per gesture. Place it immediately behind the wheel, never above it.
    internal sealed class WindowGuide : Window
    {
        private readonly TextBlock caption;
        private readonly Border outline;
        private readonly Border badge;
        private readonly Point? demo;
        private readonly IntPtr original;
        private readonly IntPtr wheel;
        private Sector shown;

        internal WindowGuide(ThemeSpec look, IntPtr original, Point? demo, IntPtr wheel)
        {
            this.original = original;
            this.demo = demo;
            this.wheel = wheel;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            ShowInTaskbar = ShowActivated = Focusable = IsHitTestVisible = false;
            Topmost = true;
            Width = Height = 1;
            SourceInitialized += (s, e) => Native.MakePassive(new WindowInteropHelper(this).Handle);

            var accent = Paint.Color(look.ColorText);
            caption = Studio.Label("", 13, Brushes.White, true);
            caption.FontFamily = Paint.Font;
            badge = new Border {
                Child = caption, Background = Paint.Ink("#F2202039"), CornerRadius = new CornerRadius(20),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top,
                Padding = new Thickness(16, 9, 16, 9)
            };
            outline = new Border {
                Margin = new Thickness(4), CornerRadius = new CornerRadius(14),
                BorderBrush = Paint.Ink("#CCFFFFFF"), BorderThickness = new Thickness(2),
                Child = new Border {
                    CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(3),
                    BorderBrush = new SolidColorBrush(accent),
                    Background = new SolidColorBrush(Color.FromArgb(38, accent.R, accent.G, accent.B))
                }
            };
            Content = new Grid { Children = { outline, badge } };
        }

        internal void Update(Sector item)
        {
            if (item?.kind != "window") item = null;
            if (item == shown) return;
            shown = item;
            if (item == null) { Hide(); return; }

            Rectangle frame = default;
            string op = item.placement;
            string notice = null;
            if (op == "minimize") notice = demo.HasValue ? "试用 · 最小化到任务栏" : "松开最小化到任务栏";
            else if (op == "toggleTopmost") notice = demo.HasValue ? "试用 · 置顶 / 取消置顶" :
                Native.IsTopmost(original) ? "松开取消置顶" : "松开置顶当前窗口";
            else {
                try {
                    frame = Native.PreviewTarget(original, ref op, item.toggleZoom, demo);
                    caption.Text = (demo.HasValue ? "试用 · " : "") + Sector.Placements[op] +
                        "    " + frame.Width + " × " + frame.Height + " px";
                } catch (InvalidOperationException error) { notice = error.Message; }
            }
            if (notice == null) {
                outline.Visibility = Visibility.Visible;
                badge.Margin = new Thickness(0, 18, 0, 0);
            } else {
                var cursor = demo ?? System.Windows.Forms.Cursor.Position;
                var area = System.Windows.Forms.Screen.FromPoint(cursor).WorkingArea;
                double scale = Native.Scale(cursor.X, cursor.Y);
                int width = Math.Min(area.Width, (int)(460 * scale));
                frame = new Rectangle(area.Left + (area.Width - width) / 2, area.Top + (int)(20 * scale),
                                      width, (int)(56 * scale));
                caption.Text = notice;
                outline.Visibility = Visibility.Collapsed;
                badge.Margin = new Thickness(0);
            }
            if (!IsVisible) Show();
            Native.PlaceGuide(new WindowInteropHelper(this).Handle, wheel, frame);
        }
    }
}
