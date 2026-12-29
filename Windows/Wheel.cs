using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal static class Paint
    {
        public static Color Color(string value) => (Color)ColorConverter.ConvertFromString(value);
        public static SolidColorBrush Ink(string value)
        {
            var brush = new SolidColorBrush(Color(value)); brush.Freeze(); return brush;
        }
        public static readonly Brush Accent = Ink("#6849EB"), Dark = Ink("#202039"), Muted = Ink("#696A85");
        public static readonly Brush Light = Ink("#E4E2FF"), White = Brushes.White;
        public static readonly FontFamily Font = new FontFamily("Segoe UI, Microsoft YaHei UI");
        public static readonly Dictionary<string, string> Symbols = new Dictionary<string, string> {
            {"eyedropper","\uE790"}, {"swatchpalette","\uE81E"}, {"list.clipboard","\uE77F"},
            {"camera.viewfinder","\uE722"}, {"folder","\uE838"}, {"terminal","\uE756"},
            {"globe","\uE774"}, {"doc.on.clipboard","\uE77F"}, {"tray.and.arrow.down","\uE896"},
            {"app","\uE71D"}, {"star","\uE734"}, {"house","\uE80F"}, {"trash","\uE74D"},
            {"magnifyingglass","\uE721"}, {"music.note","\uE8D6"}, {"gearshape","\uE713"}
        };
        public static string Glyph(Sector item)
        {
            if (item.kind == "unassigned") return "\uE7BA";
            if (item.symbol != null && Symbols.ContainsKey(item.symbol)) return Symbols[item.symbol];
            switch (item.kind) {
                case "search":
                    switch (item.searchScope) {
                        case "apps": return "\uE71D";
                        case "actions": return "\uE945";
                        case "files": return "\uE838";
                        case "favorites": return "\uE734";
                        case "clips": return "\uE77F";
                        default: return "\uE721";
                    }
                case "color": case "colorHex": case "colorRGB": case "colorHSL": return "\uE790";
                case "recentColors": return "\uE81E";
                case "clipboard": return "\uE77F";
                case "shortcut": return "\uE765";
                case "utility":
                    if (item.symbol == "text.up") return "\uE74A";
                    if (item.symbol == "text.down") return "\uE74B";
                    if (item.symbol == "json") return "\uE943";
                    if (item.symbol == "clock") return "\uE823";
                    return item.target == "clips" ? "\uE77F" :
                    item.target == "favorites" ? "\uE734" : item.target == "color" ? "\uE790" : "\uE713";
                case "screenshot": return "\uE74E";
                case "captureClipboard": return "\uE722";
                case "folder": return "\uE838";
                case "terminal": return "\uE756";
                case "browser": case "website": return "\uE774";
                case "application": return "\uE71D";
                case "window": return "\uE8A7";
                case "scene": return "\uE768";
                case LocalScript.Reference: return "\uE756";
                case "plugin": return "\uE945";
                case "trash": return "\uE74D";
                case "group": return "\uE712";
                default: return "\uE7BA";
            }
        }
    }

    internal sealed class Dial : FrameworkElement
    {
        public List<Sector> Items;
        private string lastTarget, sessionHint;
        public bool Live;
        internal string ProjectName;
        public int Selected = -1, Branch = -1, Leaf = -1;
        public bool Editor, Continuous, Cancelled;
        public string Trigger;
        public double Diameter;
        public ThemeSpec Look;
        public Action<int> Pick;
        public Action<int, int> Exchange;
        private int source = -1, destination = -1;
        private Point pressed;
        private bool dragging;

        public Dial(List<Sector> items, double size, bool editor, string trigger, ThemeSpec look)
        {
            Items = items; Diameter = size; Editor = editor; Trigger = trigger; Look = look;
            Width = Height = size * (editor ? 1.12 : WheelMotion.SpanFactor(items.Any(a => a.kind == "group")));
            SnapsToDevicePixels = true;
            if (editor) {
                Cursor = Cursors.Hand;
                Focusable = true;
                MouseLeftButtonDown += (s, e) => {
                    pressed = e.GetPosition(this);
                    int hit = HitSector(pressed);
                    if (hit < 0) return;
                    Focus();
                    if (!CaptureMouse()) return;
                    source = hit;
                    e.Handled = true;
                };
                MouseMove += (s, e) => {
                    if (source < 0 || Exchange == null) return;
                    if (e.LeftButton != MouseButtonState.Pressed) { CancelDrag(); return; }
                    TrackDrag(e.GetPosition(this));
                };
                MouseLeftButtonUp += (s, e) => {
                    if (source < 0) return;
                    var point = e.GetPosition(this);
                    if (Exchange != null) TrackDrag(point);
                    int from = source, to = HitSector(point);
                    bool swap = dragging;
                    CancelDrag();
                    e.Handled = true;
                    if (swap) {
                        if (to >= 0 && from != to) Exchange(from, to);
                    } else if (from == to) Pick?.Invoke(from);
                };
                MouseRightButtonDown += (s, e) => CancelDrag();
                LostMouseCapture += (s, e) => CancelDrag();
            }
        }

        private int HitSector(Point point)
        {
            double x = point.X - ActualWidth / 2, y = point.Y - ActualHeight / 2;
            return WheelMotion.EditorHit(x, y, Diameter, Items.Count);
        }

        private void TrackDrag(Point point)
        {
            if (!dragging && Math.Abs(point.X - pressed.X) < SystemParameters.MinimumHorizontalDragDistance &&
                Math.Abs(point.Y - pressed.Y) < SystemParameters.MinimumVerticalDragDistance) return;
            int hit = HitSector(point);
            if (dragging && destination == hit) return;
            dragging = true;
            destination = hit;
            InvalidateVisual();
        }

        internal void CancelDrag()
        {
            if (source < 0) return;
            source = destination = -1;
            dragging = false;
            if (IsMouseCaptured) ReleaseMouseCapture();
            InvalidateVisual();
        }

        public void Update(Aim aim, bool cancelled=false)
        {
            if (Selected == aim.Index && Branch == aim.Branch && Leaf == aim.Child && Cancelled==cancelled) return;
            Cancelled=cancelled;
            Selected = aim.Index; Branch = aim.Branch; Leaf = aim.Child;
            InvalidateVisual();
        }

        private static Point At(double a, double r) => new Point(Math.Cos(a) * r, Math.Sin(a) * r);
        private static Geometry Slice(double angle, int count, double inner, double outer, double gap)
        {
            double half = Math.PI / count;
            double left = angle - half, right = angle + half;
            double a = left + gap / outer, b = right - gap / outer;
            double c = right - gap / inner, d = left + gap / inner;
            double corner = Math.Min(8, inner * .11);
            var path = new StreamGeometry();
            using (var p = path.Open()) {
                p.BeginFigure(At(a, outer - corner), true, true);
                p.QuadraticBezierTo(At(a, outer), At(a + corner / outer, outer), true, true);
                p.ArcTo(At(b - corner / outer, outer), new Size(outer, outer), 0, false, SweepDirection.Clockwise, true, true);
                p.QuadraticBezierTo(At(b, outer), At(b, outer - corner), true, true);
                p.LineTo(At(c, inner + corner), true, false);
                p.QuadraticBezierTo(At(c, inner), At(c - corner / inner, inner), true, true);
                p.ArcTo(At(d + corner / inner, inner), new Size(inner, inner), 0, false, SweepDirection.Counterclockwise, true, true);
                p.QuadraticBezierTo(At(d, inner), At(d, inner + corner), true, true);
            }
            path.Freeze(); return path;
        }

        private void Text(DrawingContext dc, string label, Point point, double size, Brush color,
                          double width, bool icon = false)
        {
            var family = icon ? new FontFamily("Segoe MDL2 Assets") : Paint.Font;
            var face = new Typeface(family, FontStyles.Normal, icon ? FontWeights.Normal : FontWeights.SemiBold, FontStretches.Normal);
            var text = new FormattedText(label, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
                face, size, color, VisualTreeHelper.GetDpi(this).PixelsPerDip) {
                    TextAlignment = TextAlignment.Center, MaxTextWidth = width, MaxLineCount = 1,
                    Trimming = TextTrimming.CharacterEllipsis
                };
            dc.DrawText(text, new Point(point.X - width/2, point.Y - text.Height/2));
        }

        private void Sectors(DrawingContext dc, List<Sector> entries, int selected, bool outer, double phase, DialStyle style)
        {
            double s = Diameter;
            for (int i = 0; i < entries.Count; ++i) {
                bool hot = i == selected;
                int slots = outer ? WheelMenus.Slots : entries.Count;
                double a = Math.PI * 2 * (outer ? WheelMenus.Slot(i, entries.Count) : i) / slots - Math.PI / 2 + phase;
                double inner = s * (outer ? .51 : .17);
                double radius = s * ((outer ? .79 : .50) - (hot ? 0 : .015));
                var shape = Slice(a, slots, inner, radius, s * .005);
                style.Draw(dc, shape, hot, a);
                if (dragging && i == destination && i != source)
                    dc.DrawGeometry(null, new Pen(Paint.Accent, 4), shape);
                Point center = At(a, s * (outer ? .64 : hot ? .339 : .327));
                var entry = entries[i];
                if (s <= 88) continue;
                var icon = s < 210 ? center : new Point(center.X, center.Y - s * .027);
                double iconSize = s * (s < 210 ? .098 : outer ? .059 : .070);
                var ink = style.Foreground(hot, true);
                bool minimizeGroup = entry.kind == "group" && entry.symbol == "minus.rectangle" &&
                    entry.Primary?.placement == "minimize";
                var artwork = SectorIcons.Resolve(entry, this);
                if (artwork != null) {
                    dc.DrawImage(artwork, new Rect(icon.X - iconSize / 2, icon.Y - iconSize / 2, iconSize, iconSize));
                } else if (minimizeGroup || (entry.kind == "window" && string.IsNullOrEmpty(entry.symbol))) {
                    dc.DrawImage(LayoutDiagram.Icon(minimizeGroup ? "minimize" : entry.placement, ink), new Rect(icon.X - iconSize * .5,
                        icon.Y - iconSize * .4, iconSize, iconSize * .8));
                } else Text(dc, Paint.Glyph(entry), icon, iconSize, ink, s * .15, true);
                if (s < 210) continue;
                Text(dc, entries[i].Label, new Point(center.X, center.Y + s * .055),
                     Math.Max(10, s * .037), style.Foreground(hot), s * (entries.Count > 6 && !outer ? .18 : .22));
                if (entries[i].kind == "group") dc.DrawEllipse(style.Foreground(hot), null, At(a, s * .45), 2.4, 2.4);
            }
        }

        protected override void OnRender(DrawingContext dc)
        {
            base.OnRender(dc);
            if (Items == null || Items.Count < 3) return;
            double s = Diameter;
            dc.PushTransform(new TranslateTransform(ActualWidth / 2, ActualHeight / 2));
            var style = new DialStyle(Look);
            if (Editor && !style.Graphite && s > 210) {
                var tick = new Pen(style.Tick, 1);
                for (int i = 0; i < 120; ++i) {
                    double a = Math.PI * i / 60;
                    dc.DrawLine(tick, At(a, s * .538), At(a, s * (i % 5 == 0 ? .515 : .528)));
                }
            }
            Sectors(dc, Items, dragging ? source : Selected, false, 0, style);
            if (Branch >= 0 && Branch < Items.Count && Items[Branch].children != null)
                Sectors(dc, Items[Branch].children, Leaf, true, Math.PI * 2 * Branch / Items.Count, style);
            var target = Selected >= 0 && Selected < Items.Count ? Items[Selected] : null;
            int children = target?.children?.Count ?? 0;
            style.Hub(dc, s * .151, Items.Count, Selected, Leaf, children);
            if (Leaf >= 0 && Leaf < children) target = target.children[Leaf];
            string center = Editor ? Trigger : Cancelled || target == null ? "取消" : target.kind == "unassigned" ? "待配置" :
                target.kind == "group" ? (target.Primary?.Label ?? (Branch < 0 ? (Continuous ? "转弯或停留" : "停留展开") : "滑向外圈")) : Trigger;
            var session = target?.Primary ?? target;
            var key = Live && !Cancelled && session?.kind == "layoutRef" ? session.target : null;
            if (key != lastTarget) {
                lastTarget = key;
                sessionHint = ProjectWindows.Hint(key);
            }
            if (sessionHint != null) center = sessionHint;
            if (dragging) center = destination < 0 ? "取消" : destination == source ? "拖动交换" : "松开交换";
            if (ProjectName != null && s > 88) {
                Text(dc, ProjectName, new Point(0, -s * .026), s * .044, style.Text, s * .25);
                Text(dc, Cancelled || target == null ? "项目轮盘" : target.Label,
                    new Point(0, s * .029), s * .033, style.Text, s * .245);
            } else if (s > 88) Text(dc, center, new Point(), s * (dragging ? .043 : Editor ? (Trigger.Length > 6 ? .029 : .053) : .036), style.Text, s * .265);
            dc.Pop();
        }
    }

    internal sealed class Overlay : Window
    {
        private readonly Aim aim;
        private readonly Dial dial;
        private readonly bool preview, bounded, shifted;
        private readonly int boundaryDegrees;
        internal double PreviewMargin { get; private set; }
        private readonly double scale;
        private readonly System.Drawing.Rectangle screen;
        private System.Drawing.Point? previous;
        private readonly CuePlayer audio;
        private readonly int startX, startY;
        private readonly DispatcherTimer timer;
        private readonly Action<Sector> finish;
        private bool closed;
        private long? switching;
        private Point anchor;
        private int crossing = -1;
        private bool cancel;
        private Sector direct;
        private readonly IntPtr original;
        private readonly ThemeSpec guideLook;
        private WindowGuide guide;
        private readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();

        public Overlay(List<Sector> items, Settings settings, bool preview, CuePlayer audio, Action<Sector> finish, System.Drawing.Point? flick = null, IntPtr original = default, string projectName = null)
        {
            boundaryDegrees = settings.boundaryDegrees;
            this.preview = preview; this.finish = finish; this.audio = audio;
            this.original = original;
            if (preview || !settings.tools.noWindowPreview) guideLook = settings.look;
            Closed += (s, e) => guide?.Close();
            // Keep rendering, hit testing and the selected action on the same layout.
            bool multi = Forms.Screen.AllScreens.Length > 1;
            if (projectName == null) items = WheelMenus.Present(items, settings.tools, multi);
            if (projectName == null && !preview && original != IntPtr.Zero) {
                DesktopTools.Context(items, settings, original, multi);
                bool restore = Native.CanRestore(original), pinned = Native.IsTopmost(original);
                foreach (var item in items.Concat(items.Where(i => i.children != null).SelectMany(i => i.children))) {
                    if (item.kind != "window") continue;
                    if (pinned && item.placement == "toggleTopmost") item.name = "取消置顶";
                    if (restore && item.placement == "maximize" && item.toggleZoom) {
                        item.placement = "restore";
                        item.name = "";
                    }
                }
            }
            aim = new Aim(settings: settings, fixedItems: items);
            int size = settings.size;
            var point = flick ?? Forms.Cursor.Position;
            startX = point.X; startY = point.Y;
            var display = Forms.Screen.FromPoint(point);
            screen = display.Bounds;
            var work = display.WorkingArea;
            scale = Native.Scale(point.X, point.Y);
            double factor = WheelMotion.SpanFactor(items.Any(a => a.kind == "group"));
            double room = Math.Min(Math.Min(point.X - work.Left, work.Right - point.X),
                                   Math.Min(point.Y - work.Top, work.Bottom - point.Y)) / scale;
            double diameter = WheelMotion.Fit(size, factor, work.Width / scale, work.Height / scale, room);
            dial = new Dial(items, diameter, false, preview ? "点击体验" : "松开执行", settings.look) { Live = !preview, ProjectName = projectName };
            WindowStyle = WindowStyle.None; AllowsTransparency = true;
            ResizeMode = ResizeMode.NoResize; ShowInTaskbar = false; ShowActivated = preview;
            Background = preview ? Paint.Ink("#01000000") : Brushes.Transparent;
            Topmost = true; Content = dial; Width = dial.Width; Height = dial.Height;
            int px = (int)Math.Ceiling(Width * scale);
            int x = Math.Min(work.Right - px, Math.Max(work.Left, point.X - px/2));
            int y = Math.Min(work.Bottom - px, Math.Max(work.Top, point.Y - px/2));
            shifted = Math.Abs(x + px/2 - startX) > 1 || Math.Abs(y + px/2 - startY) > 1;
            bounded = preview || shifted;
            dial.Continuous = RustCore.Enabled && settings.continuous && !shifted;
            SourceInitialized += (s, e) => {
                var handle = new WindowInteropHelper(this).Handle;
                if (!preview) Native.MakePassive(handle);
                Native.PlaceOverlay(handle, x, y, px);
            };
            Loaded += (s, e) => {
                if (closed) return;
                Native.PlaceOverlay(new WindowInteropHelper(this).Handle, x, y, px);
                if (!flick.HasValue) DialStyle.Animate(dial, settings.look, !preview);
                audio.Play(SoundSlot.Open);
                if (flick.HasValue) Track();
            };
            if (preview) {
                // WPF delivers pointer events to the interactive preview. Only dwell needs a timer.
                timer = new DispatcherTimer();
                timer.Tick += (s, e) => { timer.Stop(); Track(); };
                MouseMove += (s, e) => Track();
                MouseLeave += (s, e) => Track();
                MouseLeftButtonUp += (s, e) => Complete(true);
                MouseRightButtonDown += (s, e) => Complete(false);
                MouseWheel += (s, e) => Complete(false);
                PreviewKeyDown += (s, e) => { if (e.Key == Key.Escape) Complete(false); };
                Deactivated += (s, e) => Complete(false);
            }
        }

        private void ScheduleDwell(long now)
        {
            if (timer == null) return;
            timer.Stop();
            var next = switching ?? aim.OpenAt;
            if (!next.HasValue) return;
            timer.Interval = TimeSpan.FromMilliseconds(Math.Max(1, next.Value - now));
            timer.Start();
        }

        internal void Track(bool releasing = false) => TrackAt(Forms.Cursor.Position, releasing);

        internal void TrackAt(System.Drawing.Point p, bool releasing = false)
        {
            if (closed || !IsLoaded) return;
            long now = clock.ElapsedMilliseconds;
            if (previous == p && (!switching.HasValue || now < switching.Value) && (!aim.OpenAt.HasValue || now < aim.OpenAt.Value)) {
                if (timer != null && !timer.IsEnabled && aim.OpenAt.HasValue) ScheduleDwell(now);
                return;
            }
            previous = p;
            long? deadline = aim.OpenAt;
            // The window stays fixed while the inner dial animates.
            var local = PointFromScreen(new Point(p.X, p.Y));
            double dx = (local.X - dial.ActualWidth/2) / dial.Diameter;
            double dy = (local.Y - dial.ActualHeight/2) / dial.Diameter;
            double travel = Math.Sqrt(Math.Pow(p.X-startX, 2) + Math.Pow(p.Y-startY, 2));
            double radius = Math.Sqrt(dx*dx+dy*dy);
            int branch = aim.Branch, leaf = aim.Child;
            int root = Aim.Direction(dx,dy,dial.Items.Count);
            if (branch >= 0 && radius > .17 && radius < .49 && root != branch &&
                WheelMenus.Hit(dx,dy,branch,dial.Items.Count,dial.Items[branch].children.Count,-1) >= 0) {
                if (crossing != root || (anchor-local).Length > 4) {
                    switching = now+180; anchor = local; crossing = root;
                }
                if (releasing || now < switching) {
                    cancel = true; aim.Child = -1; dial.Update(aim,true); guide?.Update(null); ScheduleDwell(now); return;
                }
            }
            crossing = -1; switching = null; cancel = false; direct = null;
            aim.Track(dial.Items, dx, dy, screen.Contains(p) ? travel / scale : 0, bounded,
                      now, dial.Diameter, shifted);
            if (aim.Branch >= 0 && radius >= .49) {
                int parent = aim.Branch;
                aim.Child = radius < .51 ? -1 : WheelMenus.Hit(dx,dy,parent,dial.Items.Count,
                    dial.Items[parent].children.Count, parent == branch ? leaf : -1);
                cancel = aim.Child < 0;
            } else if (aim.Index < 0 && !bounded && radius > .5 && screen.Contains(p) && travel/scale >= 10) {
                direct = dial.Items[root].Primary;
            }
            if (deadline != aim.OpenAt) ScheduleDwell(now);
            if (releasing && !preview) return;
            bool entered = aim.Index != dial.Selected || (aim.Child >= 0 && aim.Child != dial.Leaf);
            if (!releasing && aim.Index >= 0 && entered &&
                (aim.Selected(dial.Items) != null || (aim.Child < 0 && dial.Items[aim.Index].kind == "group")))
                audio.Play(SoundSlot.Hover);
            dial.Update(aim,cancel);
            if (guideLook != null && !releasing) {
                var choice = cancel ? null : direct ?? aim.Selected(dial.Items);
                if (guide == null && choice?.kind == "window")
                    guide = new WindowGuide(guideLook, original, preview ? new System.Drawing.Point(startX, startY) :
                        (System.Drawing.Point?)null, new WindowInteropHelper(this).Handle);
                guide?.Update(choice);
            }
        }

        public void Complete(bool commit)
        {
            if (closed) return;
            if (commit) {
                Track(true);
                if (preview && !cancel && aim.Index >= 0 && aim.Child < 0 && dial.Items[aim.Index].kind == "group" && dial.Items[aim.Index].Primary == null) return;
            }
            closed = true;
            timer?.Stop();
            var choice = commit && !cancel ? (direct ?? aim.Selected(dial.Items)) : null;
            if (choice != null && (preview || boundaryDegrees > 0) && aim.Child < 0 && previous.HasValue) {
                var point = PointFromScreen(new Point(previous.Value.X, previous.Value.Y));
                var margin = GesturePractice.Margin(point.X - dial.ActualWidth/2, point.Y - dial.ActualHeight/2, dial.Items.Count);
                if (preview) PreviewMargin = margin;
                else if (GesturePractice.Blocks(boundaryDegrees, margin)) choice = null;
            }
            Close();
            audio.Play(choice == null ? SoundSlot.Cancel : SoundSlot.Confirm);
            finish(choice);
        }
    }
}
