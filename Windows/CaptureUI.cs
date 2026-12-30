using System;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using static OrbitRing.DesktopTools;

namespace OrbitRing
{
    internal static class CaptureUI
    {
        internal static BitmapSource ImageOf(System.Drawing.Bitmap bitmap)
        {
            // Copy the pixels while locked. A decoded PNG frame can still access its
            // thread-bound decoder for metadata, even after the frame is frozen.
            var bounds = new System.Drawing.Rectangle(0, 0, bitmap.Width, bitmap.Height);
            var data = bitmap.LockBits(bounds, ImageLockMode.ReadOnly, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
            try
            {
                var result = BitmapSource.Create(data.Width, data.Height, 96, 96, PixelFormats.Bgra32, null,
                    data.Scan0, checked(data.Stride * data.Height), data.Stride);
                result.Freeze(); return result;
            }
            finally { bitmap.UnlockBits(data); }
        }
        internal static void Write(BitmapSource image, Stream stream)
        {
            var png = new PngBitmapEncoder(); png.Frames.Add(BitmapFrame.Create(image)); png.Save(stream);
        }
        internal static void SaveImage(BitmapSource image, bool desktop = false)
        {
            string file = "Vekori-" + DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + ".png";
            if (desktop) file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), file);
            else
            {
                var picker = new Microsoft.Win32.SaveFileDialog { Filter = "PNG 图片|*.png", FileName = file, DefaultExt = ".png" };
                if (picker.ShowDialog() != true) return;
                file = picker.FileName;
            }
            using (var output = File.Open(file, desktop ? FileMode.CreateNew : FileMode.Create, FileAccess.Write)) Write(image, output);
        }
        internal static void Finish(BitmapSource image, string action, uint clipboardAtStart)
        {
            if (Session.Suspended) return;
            switch (action)
            {
                case "pin": Pin(image); return;
                case "ocr": case "translate": Recognize(image, action == "translate"); return;
                case "edit": Edit(image); return;
                case "saveAs": SaveImage(image); return;
                case "desktop": SaveImage(image, true); break;
                case "copy":
                    var result = ScreenshotClipboard.TryCopy(clipboardAtStart,
                        ScreenshotClipboard.GetClipboardSequenceNumber(), () => Clipboard.SetImage(image));
                    if (result != ScreenshotClipboard.Result.Copied) {
                        Preview(image, result == ScreenshotClipboard.Result.Changed ? "已保留新剪贴板内容" : "未能自动复制", true);
                        return;
                    }
                    break;
                default: throw new ArgumentException("未知截图操作。", nameof(action));
            }
            RememberShot(image);
            Preview(image, action == "copy" ? "已复制" : "已存桌面");
        }
        private static Window last;
        internal static void DismissPreview() => last?.Close();
        private static void Preview(BitmapSource image, string status, bool manualCopy = false)
        {
            DismissPreview();
            var w = Panel("截图", 345, 244); last = w;
            w.WindowStyle = WindowStyle.None; w.Topmost = true; w.ShowInTaskbar = false; w.ShowActivated = false;
            w.ResizeMode = ResizeMode.NoResize;
            var box = new DockPanel { Margin = new Thickness(10) };
            w.Content = box;
            var top = new DockPanel();
            var close = Btn("×", w.Close); DockPanel.SetDock(close, Dock.Right); top.Children.Add(close);
            if (manualCopy) {
                var copy = Btn("复制图片", () => { Clipboard.SetImage(image); RememberShot(image); w.Close(); });
                DockPanel.SetDock(copy, Dock.Right);
                top.Children.Add(copy);
            } else {
                status += "    " + image.PixelWidth + " × " + image.PixelHeight;
            }
            top.Children.Add(new TextBlock { Text = status, VerticalAlignment = VerticalAlignment.Center });
            DockPanel.SetDock(top, Dock.Top); box.Children.Add(top);
            var buttons = new WrapPanel();
            buttons.Children.Add(Btn("标注", () => { w.Close(); Edit(image); }));
            buttons.Children.Add(Btn("贴图", () => { w.Close(); Pin(image); }));
            buttons.Children.Add(Btn("识字", () => { w.Close(); Recognize(image, false); }));
            buttons.Children.Add(Btn("另存为", () => { w.Close(); SaveImage(image); }));
            DockPanel.SetDock(buttons, Dock.Bottom); box.Children.Add(buttons);
            var view = new Image { Source = image, Cursor = Cursors.Hand };
            view.MouseLeftButtonUp += (s, e) => { w.Close(); Edit(image); }; box.Children.Add(view);
            // A failed copy may leave this as the only copy of the screenshot.
            // Keep just one preview, until explicitly dismissed, replaced or locked.
            DispatcherTimer timer = null;
            if (!manualCopy) {
                timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(DesktopTools.Options.previewSeconds) };
                timer.Tick += (s, e) => w.Close();
                w.MouseEnter += (s, e) => timer.Stop();
                w.MouseLeave += (s, e) => { if (w.IsVisible) timer.Start(); };
            }
            w.Closed += (s, e) => { timer?.Stop(); if (last == w) last = null; };
            var p = Forms.Cursor.Position;
            var area = Forms.Screen.FromPoint(p).WorkingArea;
            var dpi = Native.Scale(p.X, p.Y);
            w.WindowStartupLocation = WindowStartupLocation.Manual;
            w.Loaded += (s, e) => Native.PlaceOverlay(new System.Windows.Interop.WindowInteropHelper(w).Handle,
                area.Right - (int)(361 * dpi), area.Bottom - (int)(260 * dpi), (int)(345 * dpi), (int)(244 * dpi));
            w.Show(); timer?.Start();
        }
        internal static void Pin(BitmapSource image)
        {
            var w = Panel("贴图", 440, 300); w.WindowStyle = WindowStyle.None; w.Topmost = true;
            w.ResizeMode = ResizeMode.NoResize; w.ShowInTaskbar = false; w.Background = Paint.Dark;
            var grid = new Grid(); w.Content = grid;
            var view = new Image { Source = image }; grid.Children.Add(view);
            double factor = Math.Min(1, Math.Min(600.0 / image.PixelWidth, 500.0 / image.PixelHeight));
            void Zoom(double delta)
            {
                factor = Math.Max(80.0 / Math.Max(image.PixelWidth, image.PixelHeight), Math.Min(8, factor * delta));
                w.Width = Math.Max(210, image.PixelWidth * factor); w.Height = Math.Max(75, image.PixelHeight * factor);
            }
            Zoom(1);
            var controls = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Background = Paint.White };
            controls.Children.Add(Btn("−", () => Zoom(.85))); controls.Children.Add(Btn("+", () => Zoom(1.18)));
            controls.Children.Add(Btn("复制", () => Clipboard.SetImage(image))); controls.Children.Add(Btn("×", w.Close)); grid.Children.Add(controls);
            w.MouseLeave += (s, e) => controls.Visibility = Visibility.Collapsed;
            w.MouseEnter += (s, e) => controls.Visibility = Visibility.Visible;
            view.MouseLeftButtonDown += (s, e) => { if (e.ClickCount == 2) w.Close(); else w.DragMove(); };
            w.MouseWheel += (s, e) => Zoom(e.Delta > 0 ? 1.12 : 1 / 1.12);
            view.IsManipulationEnabled = true;
            view.ManipulationDelta += (s, e) => { Zoom(e.DeltaManipulation.Scale.X); e.Handled = true; };
            w.Show();
        }
        internal static void Edit(BitmapSource image) => new MarkupWindow(image).Show();
        internal static async void Recognize(BitmapSource image, bool translate)
        {
            var w = Panel(translate ? "截图翻译" : "截图识字", 580, 380);
            await ShowReader(w, image, translate, ReadText);
        }

        private static async Task<string> StartReading(BitmapSource image, CancellationToken token,
            Func<BitmapSource, CancellationToken, Task<string>> read)
        {
            // Freeze on the owner thread. A failed snapshot is also returned as
            // a faulted task so the newly opened reader can display the error.
            var source = image.IsFrozen ? image : (BitmapSource)image.GetAsFrozen();
            return await Task.Run(() => read(source, token), token).ConfigureAwait(false);
        }

        private static async Task ShowReader(Window w, BitmapSource image, bool translate,
            Func<BitmapSource, CancellationToken, Task<string>> read)
        {
            var session = Session.Token;
            if (session.IsCancellationRequested) return;
            var dock = new DockPanel { Margin = new Thickness(15) }; w.Content = dock;
            var text = new TextBox
            {
                Text = "正在本机识别文字… 按 Esc 可取消，不会改动剪贴板。",
                IsReadOnly = true,
                AcceptsReturn = true,
                TextWrapping = TextWrapping.Wrap,
                Padding = new Thickness(9),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto
            };
            var bar = new WrapPanel { Visibility = Visibility.Collapsed };
            bar.Children.Add(Btn("复制并关闭", () => { Clipboard.SetText(text.Text); w.Close(); }));
            bar.Children.Add(Btn("网页翻译…", () =>
            {
                if (text.Text.Length > 1800) throw new InvalidOperationException("请先将文本缩短至 1800 字内。");
                if (MessageBox.Show(w, "把当前文本发送到 Google 翻译？请先移除敏感内容。", "网页翻译", MessageBoxButton.YesNo,
                    MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes)
                    Open("https://translate.google.com/?sl=auto&tl=zh-CN&text=" + Uri.EscapeDataString(text.Text) + "&op=translate");
            }));
            if (translate) bar.Children.Add(new TextBlock { Text = "校对后点击网页翻译", VerticalAlignment = VerticalAlignment.Center });
            var cancel = Btn("取消识别", w.Close);
            cancel.HorizontalAlignment = HorizontalAlignment.Right;
            DockPanel.SetDock(bar, Dock.Bottom); dock.Children.Add(bar);
            DockPanel.SetDock(cancel, Dock.Bottom); dock.Children.Add(cancel);
            dock.Children.Add(text);
            // Only a pending reader belongs to this session. Preserve text
            // the user may already be editing after recognition has finished.
            using (var stop = new CancellationTokenSource())
            using (session.Register(() => { if (w.IsVisible) w.Close(); })) {
                var token = stop.Token;
                void Closed(object sender, EventArgs args) => stop.Cancel();
                w.Closed += Closed;
                try {
                    var recognition = StartReading(image, token, read);
                    w.Show();
                    var result = await recognition;
                    if (session.IsCancellationRequested || token.IsCancellationRequested || !w.IsVisible) return;
                    text.Text = string.IsNullOrWhiteSpace(result) ? "未识别到文字，请重新框选。" : result;
                    text.IsReadOnly = false;
                    bar.IsEnabled = !string.IsNullOrWhiteSpace(result);
                } catch (Exception ex) {
                    if (session.IsCancellationRequested || token.IsCancellationRequested || !w.IsVisible) return;
                    text.Text = "无法识别。\n" + ex.GetBaseException().Message;
                    bar.IsEnabled = false;
                } finally {
                    w.Closed -= Closed;
                }
            }
            dock.Children.Remove(cancel);
            bar.Visibility = Visibility.Visible;
        }

        // Exercise the real window in --self-test without desktop pixels, OCR
        // language packs, a clipboard write, or a translation request.
        internal static async Task CheckReaderLifecycle()
        {
            var input = BitmapSource.Create(1, 1, 96, 96, PixelFormats.Bgra32, null, new byte[4], 4);
            input.Freeze();
            var mutable = new WriteableBitmap(input);
            var complete = Panel("识字自检", 580, 380);
            int reads = 0;
            try {
                await ShowReader(complete, mutable, false, (image, token) => {
                    Interlocked.Increment(ref reads);
                    if (!image.IsFrozen || OcrPixels(image).Length != 4 || token.IsCancellationRequested)
                        throw new InvalidDataException("Reader did not receive a frozen image");
                    return Task.FromResult("test result");
                });
                var body = (DockPanel)complete.Content;
                var field = body.Children.OfType<TextBox>().Single();
                if (reads != 1 || mutable.IsFrozen || field.Text != "test result" || field.IsReadOnly ||
                    !body.Children.OfType<WrapPanel>().Single().IsVisible || body.Children.OfType<Button>().Any())
                    throw new InvalidOperationException("Expected one editable result from a snapshot");
                field.Text = "unsaved edit";
                await CheckInterruptedReader(input, false);
                await CheckInterruptedReader(input, true);
                if (!complete.IsVisible || field.Text != "unsaved edit")
                    throw new InvalidOperationException("Interrupting a pending scan discarded a separate edit");
            } finally { complete.Close(); }
        }

        private static async Task CheckInterruptedReader(BitmapSource input, bool suspend)
        {
            var started = new TaskCompletionSource<CancellationToken>(TaskCreationOptions.RunContinuationsAsynchronously);
            var pending = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
            var window = Panel("识字自检", 580, 380);
            var reader = ShowReader(window, input, true, (image, token) => {
                started.SetResult(token);
                return pending.Task;
            });
            if (await Task.WhenAny(started.Task, reader, Task.Delay(5000)) != started.Task) {
                window.Close();
                pending.TrySetCanceled();
                throw new InvalidOperationException("Reader did not start");
            }
            var dock = (DockPanel)window.Content;
            if (suspend) {
                // Local notifications only. No real screen lock or power transition.
                UpdateSession(true, false);
                UpdateSession(true, true);
                UpdateSession(false, true);
                if (!Session.Suspended || window.IsVisible)
                    throw new InvalidOperationException("The first wake resumed the reader too soon");
                UpdateSession(false, false);
            } else {
                dock.Children.OfType<Button>().Single().RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            }
            pending.SetResult("late result");
            await reader;
            if (!(await started.Task).IsCancellationRequested || Session.Suspended || window.IsVisible ||
                dock.Children.OfType<TextBox>().Single().Text == "late result")
                throw new InvalidOperationException("Closing the reader must discard the pending result");
        }

        internal static byte[] OcrPixels(BitmapSource image)
        {
            if (image.Format != PixelFormats.Bgra32)
                image = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
            int stride = checked(image.PixelWidth * 4);
            var pixels = new byte[checked(stride * image.PixelHeight)];
            image.CopyPixels(pixels, stride, 0);
            return pixels;
        }

        // Use the system WinRT projection at runtime; builds don't require the Windows UWP SDK.
        internal static async Task<string> ReadText(BitmapSource image, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            var runtime = Assembly.Load("System.Runtime.WindowsRuntime, Version=4.0.0.0, Culture=neutral, PublicKeyToken=b77a5c561934e089");
            Type Win(string type) => Type.GetType("Windows." + type + ", Windows.Foundation, ContentType=WindowsRuntime", true);
            var asTask = runtime.GetType("System.WindowsRuntimeSystemExtensions").GetMethods().Single(m => m.Name == "AsTask" &&
                m.IsGenericMethodDefinition && m.GetGenericArguments().Length == 1 && m.GetParameters().Length == 2 &&
                m.GetParameters()[1].ParameterType == typeof(CancellationToken) &&
                m.GetParameters()[0].ParameterType.Name == "IAsyncOperation" + (char)96 + "1");
            async Task<object> Wait(object operation, Type result)
            {
                var job = (Task)asTask.MakeGenericMethod(result).Invoke(null, new object[] { operation, token });
                await job.ConfigureAwait(false);
                return job.GetType().GetProperty("Result").GetValue(job);
            }
            var engine = Win("Media.Ocr.OcrEngine");
            int width = image.PixelWidth, height = image.PixelHeight;
            var limit = (uint)engine.GetProperty("MaxImageDimension").GetValue(null);
            if (width > limit || height > limit)
                throw new InvalidOperationException($"选区过大，请将宽度和高度缩小到 {limit} 像素以内。");
            var ocr = engine.GetMethod("TryCreateFromUserProfileLanguages").Invoke(null, null);
            if (ocr == null) throw new InvalidOperationException("请在 Windows 语言包中安装文字识别组件。");

            token.ThrowIfCancellationRequested();
            var extension = runtime.GetType("System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions");
            var buffer = extension.GetMethod("AsBuffer", new[] { typeof(byte[]) }).Invoke(null, new object[] { OcrPixels(image) });
            token.ThrowIfCancellationRequested();
            var software = Win("Graphics.Imaging.SoftwareBitmap");
            var fromBuffer = software.GetMethods().Single(m => m.Name == "CreateCopyFromBuffer" && m.GetParameters().Length == 5);
            var format = Enum.Parse(Win("Graphics.Imaging.BitmapPixelFormat"), "Bgra8");
            var alpha = Enum.Parse(Win("Graphics.Imaging.BitmapAlphaMode"), "Ignore");
            using (var pixels = (IDisposable)fromBuffer.Invoke(null, new object[] { buffer, format, width, height, alpha }))
            {
                token.ThrowIfCancellationRequested();
                var output = Win("Media.Ocr.OcrResult");
                var result = await Wait(engine.GetMethod("RecognizeAsync").Invoke(ocr, new object[] { pixels }), output);
                token.ThrowIfCancellationRequested();
                return (string)output.GetProperty("Text").GetValue(result);
            }
        }
    }
}
