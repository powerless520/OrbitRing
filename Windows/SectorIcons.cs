using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace OrbitRing
{
    internal static class SectorIcons
    {
        private static readonly string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OrbitRing", "icons");
        private static readonly Dictionary<string, BitmapSource> Cache = new Dictionary<string, BitmapSource>(StringComparer.OrdinalIgnoreCase);
        private static readonly Dictionary<string, Task<BitmapSource>> Pending = new Dictionary<string, Task<BitmapSource>>();

        internal static string Import(string path)
        {
            var image = Read(path);
            if (image == null) throw new InvalidDataException("无法读取图标。");
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            var id = Guid.NewGuid().ToString("N");
            Directory.CreateDirectory(Folder);
            using (var output = new FileStream(Path.Combine(Folder, id + ".png"), FileMode.CreateNew))
                encoder.Save(output);
            return id;
        }

        private static BitmapSource Read(string path)
        {
            if (string.Equals(Path.GetExtension(path), ".exe", StringComparison.OrdinalIgnoreCase)) {
                using (var icon = System.Drawing.Icon.ExtractAssociatedIcon(path)) {
                    if (icon == null) return null;
                    var bitmap = Imaging.CreateBitmapSourceFromHIcon(icon.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    bitmap.Freeze(); return bitmap;
                }
            }
            using (var stream = File.OpenRead(path)) {
                if (stream.Length > 8 * 1024 * 1024) throw new InvalidDataException("图标不能超过 8 MB。");
                var frame = BitmapFrame.Create(stream, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                int w = frame.PixelWidth, h = frame.PixelHeight;
                if (Math.Max(w, h) > 4096) throw new InvalidDataException("图片边长不能超过 4096 像素。");
                var visual = new DrawingVisual();
                double scale = 96.0 / Math.Max(w, h);
                using (var dc = visual.RenderOpen())
                    dc.DrawImage(frame, new Rect((96 - w * scale) / 2, (96 - h * scale) / 2, w * scale, h * scale));
                var result = new RenderTargetBitmap(96, 96, 96, 96, PixelFormats.Pbgra32);
                result.Render(visual); result.Freeze(); return result;
            }
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct StockIcon
        {
            internal uint size;
            internal IntPtr handle;
            internal int index, resource;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] internal string path;
        }
        [DllImport("shell32.dll")] private static extern int SHGetStockIconInfo(int id, uint flags, ref StockIcon info);
        [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr icon);

        private static BitmapSource Stock(int id)
        {
            var info = new StockIcon { size = (uint)Marshal.SizeOf(typeof(StockIcon)) };
            if (SHGetStockIconInfo(id, 0x100, ref info) != 0) return null;
            try {
                var bitmap = Imaging.CreateBitmapSourceFromHIcon(info.handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                bitmap.Freeze(); return bitmap;
            } finally { DestroyIcon(info.handle); }
        }

        private static BitmapSource Load(string kind, string path)
        {
            try {
                switch (kind) {
                    case "custom": return Read(Path.Combine(Folder, path + ".png"));
                    case "folder": return Stock(3);
                    case "trash": return Stock(31);
                    case "shortcut": path = Path.Combine(Environment.SystemDirectory, "osk.exe"); break;
                    case "captureClipboard": case "screenshot": path = Path.Combine(Environment.SystemDirectory, "SnippingTool.exe"); break;
                    case "browser": case "website": path = path ?? Native.SystemBrowser(); break;
                    case "terminal": if (string.IsNullOrEmpty(path)) path = Terminal.Choices().FirstOrDefault(); break;
                }
                return LocalApp.Canonical(path) == null ? null : Read(path);
            } catch (Exception) { return null; } // Missing source or unsupported shell icon uses the glyph.
        }

        internal static BitmapSource Resolve(Sector item, FrameworkElement owner)
        {
            string kind, path;
            if (item.iconMode == "custom" && Guid.TryParseExact(item.customIconId, "N", out var id)) {
                kind = "custom"; path = id.ToString("N");
            } else if (item.iconMode == "native" || (item.iconMode == null && string.IsNullOrEmpty(item.symbol) &&
                (item.kind == "application" || (item.UsesBrowser && item.browserID != null)))) {
                var action = item.Primary ?? item;
                kind = action.kind;
                path = kind == "application" ? action.target : kind == "terminal" ?
                    action.terminalOverride ?? DesktopTools.terminalPath : action.browserID;
            } else return null;
            var key = kind + "|" + path;
            if (Cache.TryGetValue(key, out var bitmap)) return bitmap;
            if (!Pending.TryGetValue(key, out var task))
                Pending[key] = task = Task.Run(() => Load(kind, path));
            Refresh(key, task, owner);
            return null;
        }

        private static async void Refresh(string key, Task<BitmapSource> task, FrameworkElement owner)
        {
            var bitmap = await task;
            if (Cache.Count >= 256) Cache.Clear();
            Cache[key] = bitmap;
            Pending.Remove(key);
            if (bitmap != null) owner.InvalidateVisual();
        }
    }
}
