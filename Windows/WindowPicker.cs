using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;

namespace OrbitRing
{
    internal static class LayoutDiagram
    {
        internal static DrawingImage Icon(string op, Brush ink)
        {
            var drawing = new DrawingGroup();
            using (var dc = drawing.Open()) {
                var pen = new Pen(ink, 1.4);
                if (op == "toggleTopmost") {
                    dc.DrawGeometry(null, pen, Geometry.Parse("M5,2 H15 M7,2 V7 L4,10 H16 L13,7 V2 M10,10 V15"));
                } else if (op == "minimize") {
                    dc.DrawRoundedRectangle(null, pen, new Rect(1, 1, 18, 14), 2, 2);
                    dc.DrawLine(new Pen(ink, 2), new Point(5, 11), new Point(15, 11));
                } else if (op == "restore") {
                    dc.DrawRoundedRectangle(null, pen, new Rect(5, 1, 14, 10), 1.5, 1.5);
                    dc.DrawRoundedRectangle(null, pen, new Rect(1, 5, 14, 10), 1.5, 1.5);
                } else {
                    dc.DrawRoundedRectangle(null, pen, new Rect(1, 1, 18, 14), 2, 2);
                    if (op == "previousDisplay" || op == "nextDisplay") {
                        dc.DrawGeometry(null, pen, Geometry.Parse(op == "nextDisplay"
                            ? "M5,8 H15 M11,4 L15,8 L11,12" : "M15,8 H5 M9,4 L5,8 L9,12"));
                    } else {
                        var rect = WindowLayout.Tile(op, new System.Drawing.Rectangle(3, 3, 14, 10), new System.Drawing.Size(8, 6));
                        dc.DrawRoundedRectangle(ink, null, new Rect(rect.X, rect.Y, rect.Width, rect.Height), 1, 1);
                    }
                }
            }
            drawing.Freeze();
            return new DrawingImage(drawing);
        }
    }

    internal sealed partial class Studio
    {
        private Button NewProfileButton(bool primary = false)
        {
            var menu = new ContextMenu { Placement = PlacementMode.Bottom };
            var button = Button("＋ 新建", () => menu.IsOpen = true, primary);
            menu.PlacementTarget = button;
            foreach (string title in WheelMenus.Presets) {
                var entry = new MenuItem { Header = title };
                entry.Click += (s, e) => NewProfile(title);
                menu.Items.Add(entry);
            }
            return button;
        }

        private void NewWindowProfile() => NewProfile("窗口管理");

        private void NewProfile(string title)
        {
            var profile = WheelMenus.Preset(title, model.Active);
            profile.name = ProfileText.UniqueName(profile.name, model.profiles);
            model.profiles.Add(profile);
            model.current = model.profiles.Count - 1;
            page = Page.Editor;
            Reset();
            Note("已新建「" + profile.name + "」。点击「试用轮盘」预览，设为默认后可用触发键划选。");
        }

        private void WindowPicker(StackPanel panel, Sector item)
        {
            var tryLayout = Button("试用布局", () => TryLayout(item), false, 99, 6);
            tryLayout.ToolTip = "使用示例窗口预览位置，不移动真实窗口";
            panel.Children.Add(Gap(Line(Label("窗口布局", 13, Paint.Muted), Gap(tryLayout, 0, 163)), 10));
            Button Tile(string op)
            {
                var title = Sector.Placements[op];
                bool selectedLayout = item.placement == op;
                var button = Button("", () => {
                    if (item.placement == op) return;
                    RecordEdit();
                    item.placement = op;
                    item.toggleZoom = false;
                    Changed();
                    Render();
                }, width: 100, inset: 3);
                button.Height = 36;
                var ink = selectedLayout ? Paint.Accent : Paint.Dark;
                if (selectedLayout) {
                    button.Background = Paint.Ink("#F0ECFF");
                    button.BorderBrush = Paint.Accent;
                }
                var icon = new Image { Source = LayoutDiagram.Icon(op, ink), Width = 20, Height = 16 };
                button.Content = Line(icon, Gap(Label(title, 12, ink, selectedLayout), 0, 6));
                AutomationProperties.SetName(button, title);
                button.ToolTip = op == "restore" ? "还原到首次调整前的位置和大小" :
                    op == "toggleTopmost" ? "置顶当前窗口，再次使用取消置顶" :
                    op == "minimize" ? "将当前窗口最小化到任务栏" : title;
                return button;
            }

            var grid = new UniformGrid { Columns = 3, Width = 321, HorizontalAlignment = HorizontalAlignment.Left };
            foreach (var op in WindowLayout.Grid) grid.Children.Add(Gap(Tile(op), 6));
            foreach (var op in new[] { "previousDisplay", "center", "nextDisplay", "restore", "minimize", "toggleTopmost",
                "leftThird", "rightThird", "leftTwoThirds", "rightTwoThirds" }) grid.Children.Add(Gap(Tile(op), 6));
            panel.Children.Add(grid);
            if (item.placement == "maximize") {
                var toggle = new CheckBox { Content = "再次划选还原", IsChecked = item.toggleZoom,
                    VerticalAlignment = VerticalAlignment.Center };
                toggle.Click += (s, e) => { RecordEdit(); item.toggleZoom = toggle.IsChecked == true; Changed(); };
                panel.Children.Add(Gap(toggle, 10));
            }
        }

        private WindowGuide sampleGuide;

        private void TryLayout(Sector item)
        {
            sampleGuide?.Close();
            var guide = sampleGuide = new WindowGuide(model.look, IntPtr.Zero, System.Windows.Forms.Cursor.Position, IntPtr.Zero);
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            void End(object sender, EventArgs args) => guide.Close();
            timer.Tick += End;
            Deactivated += End;
            guide.Closed += (s, e) => {
                timer.Stop();
                Deactivated -= End;
                sampleGuide = null;
            };
            guide.Update(item);
            timer.Start();
        }
    }
}
