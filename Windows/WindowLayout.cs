using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;

namespace OrbitRing
{
    // All rectangles are in virtual desktop pixels, including negative monitor origins.
    internal static class WindowLayout
    {
        internal static readonly string[] Grid = {
            "topLeft", "top", "topRight", "left", "maximize", "right", "bottomLeft", "bottom", "bottomRight"
        };

        // WPF layout units, not virtual desktop pixels. Keep the editor controls at
        // their design size until the viewport is too small to fit both columns.
        internal static (double Width, double Height) StudioCanvas(double width, double height)
        {
            double scale = Math.Max(.01, Math.Min(1, Math.Min(width / 980, height / 650)));
            return (Math.Max(980, width / scale), Math.Max(650, height / scale));
        }

        internal const int StudioMinWidth = 420, StudioMinHeight = 300;

        internal static Rectangle FitStudioTarget(Rectangle target, Rectangle area, double scale)
        {
            int w = Math.Max(target.Width, (int)Math.Ceiling(StudioMinWidth * scale));
            int h = Math.Max(target.Height, (int)Math.Ceiling(StudioMinHeight * scale));
            if (w == target.Width && h == target.Height) return target;
            return new Rectangle(Math.Max(area.Left, Math.Min(target.Left, area.Right - w)),
                                 Math.Max(area.Top, Math.Min(target.Top, area.Bottom - h)), w, h);
        }

        internal static Profile Preset()
        {
            Sector Tile(string key) => new Sector("window") { placement = key };
            var minimize = Tile("minimize");
            var more = new Sector("group", "最小化") {
                symbol = "minus.rectangle", primaryId = minimize.id,
                children = new List<Sector> { minimize, Tile("previousDisplay"), Tile("center"),
                    Tile("restore"), Tile("nextDisplay"), Tile("toggleTopmost") }
            };
            var zoom = Tile("maximize");
            zoom.toggleZoom = true;
            return new Profile("窗口管理", new List<Sector> {
                zoom, Tile("topRight"), Tile("right"), Tile("bottomRight"),
                more, Tile("bottomLeft"), Tile("left"), Tile("topLeft")
            });
        }

        internal static Rectangle Tile(string op, Rectangle area, Size size)
        {
            if (op == "center") {
                int width = Math.Min(area.Width, size.Width), height = Math.Min(area.Height, size.Height);
                return new Rectangle(area.Left + (area.Width - width) / 2, area.Top + (area.Height - height) / 2, width, height);
            }
            if (op == "leftThird" || op == "rightThird" || op == "leftTwoThirds" || op == "rightTwoThirds") {
                bool left = op == "leftThird" || op == "leftTwoThirds";
                int units = op == "leftThird" || op == "rightTwoThirds" ? 1 : 2;
                int edge = area.Left + (int)Math.Round(area.Width * units / 3.0);
                return Rectangle.FromLTRB(left ? area.Left : edge, area.Top, left ? edge : area.Right, area.Bottom);
            }
            int i = Array.IndexOf(Grid, op);
            if (i < 0) throw new InvalidOperationException("请重新选择窗口布局。");
            int x = area.Left + area.Width / 2, y = area.Top + area.Height / 2;
            return Rectangle.FromLTRB(i % 3 == 2 ? x : area.Left, i / 3 == 2 ? y : area.Top,
                i % 3 == 0 ? x : area.Right, i / 3 == 0 ? y : area.Bottom);
        }

        internal static Rectangle Destination(string op, Rectangle before, Rectangle? original, Rectangle[] areas, int source)
        {
            var area = areas[source];
            if (op == "restore") {
                if (!original.HasValue) throw new InvalidOperationException("此窗口没有还原记录。");
                var saved = original.Value;
                var title = new Rectangle(saved.Left, saved.Top, saved.Width, Math.Min(24, saved.Height));
                if (areas.Any(a => {
                    var part = Rectangle.Intersect(a, title);
                    return part.Width >= Math.Min(90, title.Width) && part.Height >= Math.Min(12, title.Height);
                })) return saved;
                return Tile("center", area, saved.Size);
            }
            if (op != "nextDisplay" && op != "previousDisplay") return Tile(op, area, before.Size);
            if (areas.Length < 2) throw new InvalidOperationException("请连接另一台扩展显示器。");
            int index = (source + areas.Length + (op == "nextDisplay" ? 1 : -1)) % areas.Length;
            var next = areas[index];
            double sx = next.Width / (double)area.Width, sy = next.Height / (double)area.Height;
            int w = Math.Max(1, Math.Min(next.Width, (int)Math.Round(before.Width * sx)));
            int h = Math.Max(1, Math.Min(next.Height, (int)Math.Round(before.Height * sy)));
            return new Rectangle(next.Left + Math.Max(0, Math.Min(next.Width - w, (int)Math.Round((before.Left - area.Left) * sx))),
                next.Top + Math.Max(0, Math.Min(next.Height - h, (int)Math.Round((before.Top - area.Top) * sy))), w, h);
        }
    }
}
