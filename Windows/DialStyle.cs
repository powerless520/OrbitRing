using System;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace OrbitRing
{
    internal sealed class DialStyle
    {
        private readonly ThemeSpec spec;
        private readonly Color accent, light, glow;
        private readonly bool bright;
        public bool Neon => spec.theme == "neon";
        public bool Glass => spec.theme == "glass";
        public bool Graphite => spec.theme == "graphite";
        public Brush Text => Glass ? Paint.Dark : Paint.White;
        public Brush AccentText => bright ? Paint.Dark : Paint.White;
        public Brush Tick => Neon ? Brush(Alpha(glow, .58)) : Paint.Ink("#889F9AC7");

        private static Color RGB(int value) => Color.FromRgb((byte)(value >> 16), (byte)(value >> 8), (byte)value);
        private static Color Alpha(Color c, double value) => Color.FromArgb((byte)Math.Round(Math.Max(0, Math.Min(1, value))*255), c.R, c.G, c.B);
        private static Color Mix(Color a, Color b, double k) => Color.FromRgb(
            (byte)(a.R*(1-k) + b.R*k), (byte)(a.G*(1-k) + b.G*k), (byte)(a.B*(1-k) + b.B*k));
        private static SolidColorBrush Brush(Color c) { var brush = new SolidColorBrush(c); brush.Freeze(); return brush; }

        public DialStyle(ThemeSpec look)
        {
            spec = look;
            accent = RGB(spec.ColorValue);
            light = RGB(spec.LightValue);
            glow = Mix(light, Colors.White, .36);
            bright = spec.customRGB.HasValue && .2126*accent.ScR + .7152*accent.ScG + .0722*accent.ScB > .25;
        }

        public static Brush Backdrop(string theme)
        {
            switch (theme) {
                case "glass":
                    return new LinearGradientBrush(new GradientStopCollection {
                        new GradientStop(Paint.Color("#CDE5FF"), 0),
                        new GradientStop(Paint.Color("#91DDE8"), .32),
                        new GradientStop(Paint.Color("#C5BEFA"), .65),
                        new GradientStop(Paint.Color("#FBE2E1"), 1)
                    }, 28);
                case "neon":
                    return new RadialGradientBrush(new GradientStopCollection {
                        new GradientStop(Paint.Color("#3A235E"), 0),
                        new GradientStop(Paint.Color("#111229"), .66),
                        new GradientStop(Paint.Color("#080A17"), 1)
                    });
                case "graphite": return new LinearGradientBrush(Paint.Color("#3A3B40"), Paint.Color("#18191C"), 90);
                default: return new RadialGradientBrush(Paint.Color("#E2DEFE"), Paint.Color("#F7F7FE"));
            }
        }

        public Brush Foreground(bool selected, bool icon = false)
        {
            if (selected) {
                if (Graphite) return icon && !bright ? Brush(accent) : Paint.Ink("#101114");
                return bright && !Neon ? Paint.Dark : Paint.White;
            }
            if (icon && Neon) return Brush(glow);
            return icon && !Graphite && !Glass ? Paint.Light : Text;
        }

        public void Draw(DrawingContext dc, Geometry path, bool selected, double angle)
        {
            Color from, to, edge;
            double width = 1;
            if (Neon) {
                from = selected ? Mix(accent, Paint.Color("#14142A"), bright ? .46 : .06) : Paint.Color("#18182D");
                to = selected ? Paint.Color("#1C1839") : Paint.Color("#090B1B");
                edge = Alpha(glow, selected ? 1 : .52);
                if (selected) {
                    for (int spread = 16; spread >= 4; spread -= 3)
                        dc.DrawGeometry(null, new Pen(Brush(Alpha(light, .065)), spread), path);
                    width = 2;
                }
            } else if (Graphite) {
                from = to = selected ? Paint.Color("#F7F7FA") : Paint.Color("#212224");
                edge = selected ? light : Paint.Color("#20FFFFFF");
                width = selected ? 2 : 1;
            } else if (Glass) {
                double alpha = SystemParameters.HighContrast ? 1 : spec.frostPercent / 100.0;
                from = selected ? light : Alpha(Colors.White, alpha + .22);
                to = selected ? accent : Alpha(Paint.Color("#DFEBFF"), alpha);
                edge = Paint.Color("#DBFFFFFF");
                width = 1.25;
            } else {
                from = selected ? light : Paint.Color("#3D3D55");
                to = selected ? accent : Paint.Color("#232338");
                edge = Paint.Color(selected ? "#A3FFFFFF" : "#36FFFFFF");
            }
            var outer = new Point(.5 + .5 * Math.Cos(angle), .5 + .5 * Math.Sin(angle));
            var inner = new Point(1 - outer.X, 1 - outer.Y);
            dc.DrawGeometry(new LinearGradientBrush(from, to, outer, inner), new Pen(Brush(edge), width), path);
            if (Glass) {
                var sheen = new LinearGradientBrush(new GradientStopCollection {
                    new GradientStop(Paint.Color("#4DFFFFFF"), 0), new GradientStop(Colors.Transparent, .5),
                    new GradientStop(Paint.Color("#1AFFFFFF"), 1)
                }, 58);
                dc.DrawGeometry(sheen, null, path);
            }
        }

        public void Hub(DrawingContext context, double radius, int count, int selected, int child, int childCount)
        {
            var surface = Graphite ? Paint.Ink("#101113") : Neon ? Paint.Ink("#0D0D21") :
                Glass ? Paint.Ink("#DFECF4FF") : Paint.Ink("#29293E");
            context.DrawEllipse(surface, null, new Point(), radius, radius);
            var edge = Glass ? Paint.White : Neon ? Brush(Alpha(glow,.7)) : Paint.Ink("#555673");
            context.DrawEllipse(null, new Pen(edge, 1), new Point(), radius - 4, radius - 4);
            if (selected < 0) return;
            bool outer = child >= 0 && child < childCount;
            double a = Aim.Bearing(selected, count, -1, 0);
            if (outer) a += WheelMenus.Slot(child,childCount)*2*Math.PI/WheelMenus.Slots;
            double delta = Math.PI * .73 / (outer ? WheelMenus.Slots : count), r = radius-4;
            var arc = new StreamGeometry();
            using (var p = arc.Open()) {
                p.BeginFigure(new Point(r*Math.Cos(a-delta),r*Math.Sin(a-delta)), false, false);
                p.ArcTo(new Point(r*Math.Cos(a+delta),r*Math.Sin(a+delta)), new Size(r,r), 0,
                        false, SweepDirection.Clockwise, true, false);
            }
            context.DrawGeometry(null, new Pen(Brush(Neon ? glow : light), 2.5), arc);
        }

        public static void Animate(FrameworkElement element, ThemeSpec look, bool live = false)
        {
            if (look.motion == "off" || !SystemParameters.ClientAreaAnimation || SystemParameters.HighContrast) return;
            var duration = new Duration(TimeSpan.FromMilliseconds(look.durationMS));
            var ease = new QuadraticEase { EasingMode = EasingMode.EaseOut };
            element.RenderTransformOrigin = new Point(.5,.5);
            element.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(live ? .45 : .15, 1, duration) { EasingFunction = ease, FillBehavior = FillBehavior.Stop });
            if (look.motion == "fade") return;
            var group = new TransformGroup();
            var scale = new ScaleTransform(1,1);
            group.Children.Add(scale);
            var rotation = new RotateTransform(0);
            group.Children.Add(rotation);
            element.RenderTransform = group;
            IEasingFunction bounce = ease;
            if (look.motion == "pop") bounce = new BackEase { Amplitude = .75, EasingMode = EasingMode.EaseOut };
            var zoom = new DoubleAnimation(live ? .91 : .81, 1, duration) { EasingFunction = bounce, FillBehavior = FillBehavior.Stop };
            scale.BeginAnimation(ScaleTransform.ScaleXProperty, zoom);
            scale.BeginAnimation(ScaleTransform.ScaleYProperty, zoom);
            if (look.motion == "spin")
                rotation.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(live ? -8 : -17, 0, duration) { EasingFunction = ease, FillBehavior = FillBehavior.Stop });
        }
    }
}
