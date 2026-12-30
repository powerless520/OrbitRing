using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal sealed class Snip : Window
    {
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr insert, int x, int y, int w, int h, uint flags);
        [DllImport("dwmapi.dll")] private static extern int DwmFlush();
        private static int activeWindows;
        public static bool Active => activeWindows > 0;
        private readonly string command;
        private readonly uint clipboardAtStart;
        private readonly CancellationToken session = DesktopTools.Session.Token;
        private CancellationTokenRegistration closeOnSuspend;
        private readonly Drawing.Rectangle bounds;
        private readonly Canvas layer = new Canvas();
        private readonly Border outline = new Border {
            BorderBrush = Brushes.White, BorderThickness = new Thickness(2), Background = Paint.Ink("#406B5DFB")
        };
        private Point? start;
        private bool done;

        public Snip(bool clipboard) : this(clipboard ? "copy" : "desktop") {}

        public Snip(string command)
        {
            this.command = command;
            CaptureUI.DismissPreview();
            if (command == "copy") clipboardAtStart = ScreenshotClipboard.GetClipboardSequenceNumber();
            var p = Forms.Cursor.Position;
            bounds = Forms.Screen.FromPoint(p).Bounds;
            var scale = Native.Scale(p.X, p.Y);
            WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize;
            AllowsTransparency = true; Background = Paint.Ink("#50131C32"); ShowInTaskbar = false; Topmost = true;
            Title = "Vekori · 选区截图"; Cursor = Cursors.Cross;
            Content = layer; Width = bounds.Width / scale; Height = bounds.Height / scale;
            var help = new Border {
                CornerRadius = new CornerRadius(12), Padding = new Thickness(18, 9, 18, 9), Background = Paint.Dark,
                Child = new TextBlock { Text = (command=="copy" ? "拖选区域后按 Ctrl+V 粘贴" : command=="desktop" ? "拖选区域保存到桌面" : WheelMenus.Tools[command]) + "    Esc 取消",
                    FontFamily = Paint.Font, FontSize = 14, Foreground = Brushes.White }
            };
            layer.Children.Add(help);
            Canvas.SetTop(help, 22); Canvas.SetLeft(help, Math.Max(0, Width/2 - 138));
            layer.Children.Add(outline);
            SourceInitialized += (s, e) => {
                activeWindows++;
                Closed += (sender, args) => { closeOnSuspend.Dispose(); activeWindows--; };
            };
            Loaded += (s, e) => {
                if (session.IsCancellationRequested) { Cancel(); return; }
                closeOnSuspend = session.Register(() => { done = true; Close(); });
                SetWindowPos(new WindowInteropHelper(this).Handle, new IntPtr(-1), bounds.Left, bounds.Top, bounds.Width, bounds.Height, 0);
                Activate(); Focus();
            };
            KeyDown += (s, e) => { if (e.Key == Key.Escape) Cancel(); };
            Deactivated += (s, e) => Cancel();
            MouseRightButtonDown += (s, e) => Cancel();
            MouseLeftButtonDown += (s, e) => { start = e.GetPosition(layer); CaptureMouse(); };
            MouseMove += (s, e) => {
                if (!start.HasValue || done) return;
                var rect = new Rect(start.Value, e.GetPosition(layer));
                Canvas.SetLeft(outline, rect.Left); Canvas.SetTop(outline, rect.Top);
                outline.Width = rect.Width; outline.Height = rect.Height;
            };
            MouseLeftButtonUp += Capture;
        }

        private void Cancel() { if (!done) { done = true; Close(); } }

        private async void Capture(object sender, MouseButtonEventArgs e)
        {
            if (done || !start.HasValue) return;
            done = true;
            var rect = new Rect(layer.PointToScreen(start.Value), layer.PointToScreen(e.GetPosition(layer)));
            var region = Drawing.Rectangle.Intersect(bounds, Drawing.Rectangle.FromLTRB(
                (int)rect.Left, (int)rect.Top, (int)rect.Right, (int)rect.Bottom));
            ReleaseMouseCapture();
            Hide();
            try {
                if (region.Width < 3 || region.Height < 3) return;
                var image = await Task.Run(() => CaptureRegion(region, session), session);
                if (session.IsCancellationRequested) return;
                CaptureUI.Finish(image, command, clipboardAtStart);
            } catch (Exception ex) {
                if (!session.IsCancellationRequested) MessageBox.Show("截图失败。 " + ex.Message, "Vekori");
            } finally { if (!session.IsCancellationRequested) Close(); }
        }

        private static async Task<BitmapSource> CaptureRegion(Drawing.Rectangle region, CancellationToken session)
        {
            // Wait for the compositor to remove the selection overlay, off the UI thread.
            if (DwmFlush() != 0) await Task.Delay(120, session).ConfigureAwait(false);
            session.ThrowIfCancellationRequested();
            using (var bitmap = new Drawing.Bitmap(region.Width, region.Height)) {
                using (var gfx = Drawing.Graphics.FromImage(bitmap)) {
                    session.ThrowIfCancellationRequested();
                    gfx.CopyFromScreen(region.Location, Drawing.Point.Empty, region.Size);
                }
                session.ThrowIfCancellationRequested();
                return CaptureUI.ImageOf(bitmap);
            }
        }
    }
}
