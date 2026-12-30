using System;
using System.Collections.Generic;
using System.Linq;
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
        [DllImport("user32.dll")] private static extern bool GetCursorInfo(ref CursorInfo info);
        [StructLayout(LayoutKind.Sequential)]
        private struct CursorInfo { public int size, flags; public IntPtr handle; public Drawing.Point position; }

        private sealed class Session
        {
            internal readonly CancellationToken Token = DesktopTools.Session.Token;
            internal CancellationTokenRegistration CloseOnSuspend;
            internal string Command;
            internal uint ClipboardVersion;
            internal readonly List<Snip> Windows = new List<Snip>();
            internal void Deactivated(object sender, EventArgs e) => Close();
            internal void Close()
            {
                if (current != this) return;
                current = null;
                CloseOnSuspend.Dispose();
                Application.Current.Deactivated -= Deactivated;
                foreach (var window in Windows) {
                    window.frame = null;
                    window.Background = Brushes.Black;
                    if (!window.closed) window.Close();
                }
                Windows.Clear();
            }
        }

        private static Session current;
        public static bool Active => current != null;
        private readonly Session session;
        private BitmapSource frame;
        private readonly Canvas layer = new Canvas { Background = Brushes.Transparent };
        private readonly Border outline = new Border {
            BorderBrush = Brushes.White, BorderThickness = new Thickness(1), Visibility = Visibility.Hidden
        };
        private readonly PathGeometry shade = new PathGeometry { FillRule = FillRule.EvenOdd };
        private Point? start;
        private bool closed;

        internal static async void Begin(string command)
        {
            if (Active || DesktopTools.Session.Suspended) return;
            var capture = current = new Session { Command = command, ClipboardVersion = ScreenshotClipboard.GetClipboardSequenceNumber() };
            var token = capture.Token;
            capture.CloseOnSuspend = token.Register(capture.Close);
            try {
                CaptureUI.DismissPreview();
                var options = DesktopTools.Options;
                var delay = options.captureDelay;
                var single = options.captureSingle;
                var cursor = options.captureCursor;
                var clock = System.Diagnostics.Stopwatch.StartNew();
                while (clock.ElapsedMilliseconds < delay * 1000) {
                    await Task.Delay(50, token);
                    token.ThrowIfCancellationRequested();
                    if (Native.Pressed(0x1B)) { capture.Close(); return; }
                }
                var focus = Forms.Screen.FromPoint(Forms.Cursor.Position).Bounds;
                var screens = single ? new[] { focus } : Forms.Screen.AllScreens.Select(s => s.Bounds).Distinct().ToArray();
                // Capture every display before showing any of the selection windows.
                var frames = await Task.Run(async () => {
                    if (DwmFlush() != 0) await Task.Delay(120, token).ConfigureAwait(false);
                    return screens.Select(bounds => CaptureScreen(bounds, cursor, token)).ToArray();
                }, token);
                token.ThrowIfCancellationRequested();
                if (Native.Pressed(0x1B) || !screens.All(b => Forms.Screen.AllScreens.Any(s => s.Bounds == b))) {
                    capture.Close(); return;
                }
                for (int i = 0; i < screens.Length; i++)
                    capture.Windows.Add(new Snip(capture, screens[i], frames[i]));
                foreach (var window in capture.Windows) window.Show();
                var primary = capture.Windows[Math.Max(0, Array.IndexOf(screens, focus))];
                primary.Activate();
                primary.Focus();
                Application.Current.Deactivated += capture.Deactivated;
            } catch (Exception ex) {
                capture.Close();
                if (!token.IsCancellationRequested) MessageBox.Show("无法冻结屏幕。 " + ex.Message, "Vekori");
            }
        }

        private static BitmapSource CaptureScreen(Drawing.Rectangle bounds, bool includeCursor, CancellationToken token)
        {
            using (var bitmap = new Drawing.Bitmap(bounds.Width, bounds.Height, Drawing.Imaging.PixelFormat.Format32bppRgb)) {
                using (var gfx = Drawing.Graphics.FromImage(bitmap)) {
                    token.ThrowIfCancellationRequested();
                    gfx.CopyFromScreen(bounds.Location, Drawing.Point.Empty, bounds.Size);
                    var info = new CursorInfo { size = Marshal.SizeOf(typeof(CursorInfo)) };
                    if (includeCursor && GetCursorInfo(ref info) && info.flags == 1 && bounds.Contains(info.position)) {
                        using (var cursor = new Forms.Cursor(info.handle)) {
                            var pos = new Drawing.Point(info.position.X - bounds.Left - cursor.HotSpot.X,
                                                        info.position.Y - bounds.Top - cursor.HotSpot.Y);
                            cursor.Draw(gfx, new Drawing.Rectangle(pos, cursor.Size));
                        }
                    }
                }
                token.ThrowIfCancellationRequested();
                return CaptureUI.ImageOf(bitmap);
            }
        }

        private Snip(Session session, Drawing.Rectangle bounds, BitmapSource image)
        {
            this.session = session;
            frame = image;
            var scale = Native.Scale(bounds.Left, bounds.Top);
            WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize;
            ShowActivated = false; ShowInTaskbar = false; Topmost = true;
            Title = "Vekori · 冻结截图"; Cursor = Cursors.Cross;
            Background = new ImageBrush(frame) { Stretch = Stretch.Fill };
            Content = layer; Width = bounds.Width / scale; Height = bounds.Height / scale;
            layer.Children.Add(new System.Windows.Shapes.Path { Data = shade, Fill = Paint.Ink("#52000000") });
            layer.Children.Add(outline);
            SizeChanged += (s, e) => DrawSelection(Rect.Empty);
            Loaded += (s, e) => {
                // WPF can resize an HWND during its first per-monitor DPI transition.
                SetWindowPos(new WindowInteropHelper(this).Handle, new IntPtr(-1),
                    bounds.Left, bounds.Top, bounds.Width, bounds.Height, 0x10);
                DrawSelection(Rect.Empty);
            };
            SourceInitialized += (s, e) => {
                var handle = new WindowInteropHelper(this).Handle;
                HwndSource.FromHwnd(handle).AddHook(WindowMessage);
                if (!SetWindowPos(handle, new IntPtr(-1), bounds.Left, bounds.Top, bounds.Width, bounds.Height, 0x10))
                    throw new InvalidOperationException("无法定位截图窗口");
            };
            Closed += (s, e) => { closed = true; session.Close(); };
            PreviewKeyDown += (s, e) => { if (e.Key == Key.Escape) session.Close(); };
            MouseRightButtonDown += (s, e) => session.Close();
            MouseLeftButtonDown += (s, e) => { start = e.GetPosition(layer); CaptureMouse(); };
            MouseMove += (s, e) => {
                if (start.HasValue) DrawSelection(new Rect(start.Value, e.GetPosition(layer)));
            };
            MouseLeftButtonUp += Capture;
        }

        private IntPtr WindowMessage(IntPtr hwnd, int msg, IntPtr w, IntPtr l, ref bool handled)
        {
            if (msg == 0x007E) Dispatcher.BeginInvoke(new Action(session.Close)); // WM_DISPLAYCHANGE
            return IntPtr.Zero;
        }

        private void DrawSelection(Rect selection)
        {
            shade.Clear();
            shade.AddGeometry(new RectangleGeometry(new Rect(0, 0, ActualWidth, ActualHeight)));
            if (selection.IsEmpty) return;
            shade.AddGeometry(new RectangleGeometry(selection));
            Canvas.SetLeft(outline, selection.Left); Canvas.SetTop(outline, selection.Top);
            outline.Width = selection.Width; outline.Height = selection.Height;
            outline.Visibility = Visibility.Visible;
        }

        internal static BitmapSource Crop(BitmapSource source, Int32Rect rect)
        {
            // CroppedBitmap retains its Source. Only the selected pixels may reach history or OCR.
            var stride = checked(rect.Width * 4);
            var data = new byte[checked(stride * rect.Height)];
            source.CopyPixels(rect, data, stride, 0);
            var image = BitmapSource.Create(rect.Width, rect.Height, 96, 96, PixelFormats.Bgra32, null, data, stride);
            image.Freeze();
            return image;
        }

        private async void Capture(object sender, MouseButtonEventArgs e)
        {
            if (!start.HasValue || current != session) return;
            var box = new Rect(start.Value, e.GetPosition(layer));
            var image = frame;
            var region = CaptureGeometry.Region(box.Left, box.Top, box.Right, box.Bottom,
                layer.ActualWidth, layer.ActualHeight, image.PixelWidth, image.PixelHeight);
            ReleaseMouseCapture();
            session.Close();
            if (region == null) return;
            try {
                var rect = new Int32Rect(region[0], region[1], region[2], region[3]);
                var result = await Task.Run(() => Crop(image, rect), session.Token);
                image = null;
                if (session.Token.IsCancellationRequested) return;
                CaptureUI.Finish(result, session.Command, session.ClipboardVersion);
            } catch (Exception ex) {
                if (!session.Token.IsCancellationRequested) MessageBox.Show("截图失败。 " + ex.Message, "Vekori");
            }
        }
    }
}
