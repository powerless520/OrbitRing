using System;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;

namespace OrbitRing
{
    // This executable compiles the same CaptureUI as the app. No screen, user
    // preferences, clipboard, application window or translation service is used.
    internal static class OcrProbe
    {
        private const string Digits = "123456789";

        internal static int Run()
        {
            try {
                BitmapSource input;
                using (var bitmap = new Bitmap(740, 160))
                using (var font = new Font(FontFamily.GenericSansSerif, 96, FontStyle.Regular, GraphicsUnit.Pixel)) {
                    using (var context = Graphics.FromImage(bitmap)) {
                        context.Clear(Color.White);
                        context.DrawString(Digits, font, Brushes.Black, 32, 18);
                    }
                    input = CaptureUI.ImageOf(bitmap);
                }
                using (var stop = new CancellationTokenSource(TimeSpan.FromSeconds(20))) {
                    var test = Task.Run(() => Check(input, stop.Token));
                    if (Task.WhenAny(test, Task.Delay(25000)).GetAwaiter().GetResult() != test)
                        throw new TimeoutException("Windows OCR did not finish");
                    test.GetAwaiter().GetResult();
                }
                return 0;
            } catch (Exception error) {
                Console.Error.WriteLine("Windows OCR check failed: " + error.GetBaseException());
                return 1;
            }
        }

        private static async Task Check(BitmapSource input, CancellationToken token)
        {
            try {
                await CaptureUI.ReadText(input, new CancellationToken(true));
                throw new InvalidDataException("A cancelled request returned a result");
            } catch (OperationCanceledException) { }

            var engine = Type.GetType("Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime", true);
            int limit = checked((int)(uint)engine.GetProperty("MaxImageDimension").GetValue(null));
            int width = checked(limit + 1);
            int stride = checked(width * 4);
            var large = BitmapSource.Create(width, 1, 96, 96, System.Windows.Media.PixelFormats.Bgra32,
                null, new byte[stride], stride);
            large.Freeze();
            try {
                await CaptureUI.ReadText(large, token);
                throw new InvalidDataException("Oversized input accepted");
            } catch (InvalidOperationException ex) when (ex.Message.Contains(limit.ToString())) { }
            Console.WriteLine("Windows OCR cancellation and size checks passed");

            if (engine.GetMethod("TryCreateFromUserProfileLanguages").Invoke(null, null) == null) {
                Console.WriteLine("Windows OCR recognition skipped: no matching language pack");
                return;
            }
            var text = await CaptureUI.ReadText(input, token);
            if (string.Concat(text.Where(char.IsDigit)) != Digits)
                throw new InvalidDataException("Unexpected recognition result on the generated digits");
            Console.WriteLine("Windows OCR recognition passed on synthetic pixels");
        }
    }
}
