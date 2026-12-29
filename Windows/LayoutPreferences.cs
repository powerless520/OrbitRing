using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void LayoutChoice(StackPanel panel, Sector item)
        {
            var options = DesktopLayouts.Commands.ToList();
            panel.Children.Add(Gap(Choice(options.Select(s => s.name), options.FindIndex(s => s.target == item.target), index => {
                RecordEdit();
                if (item.name == "" || options.Any(s => s.target == item.target && s.name == item.name))
                    item.name = options[index].name;
                item.target = options[index].target;
                Changed();
                Render();
            }, 314), 10));
            panel.Children.Add(Gap(Body("在偏好设置 → 窗口管理中创建和编辑。"), 8));
        }

        private void LayoutPreferences(StackPanel panel)
        {
            panel.Children.Add(Gap(Label("组合布局", 16, Paint.Dark, true), 12));
            panel.Children.Add(Gap(Body("保存应用的位置，绑定「组合布局」分区或搜索布局名称。可用标题区分同一应用的多个窗口。"), 8));
            foreach (var group in DesktopLayouts.Groups) {
                var label = Label(group.name + (group.workspace != null ? " · 工作区" : "") + (group.automatic ? " · 启动时定位" : ""), 14, Paint.Dark, true);
                label.Width = group.workspace == null ? 230 : 146;
                label.ToolTip = string.Join("、", group.slots.Select(s => s.Name));
                var actions = Line(label);
                if (group.workspace != null) {
                    var menu = new ContextMenu();
                    void Add(string title, Action action) {
                        var item = new MenuItem { Header = title };
                        item.Click += (_, e) => DesktopTools.Guard(action);
                        menu.Items.Add(item);
                    }
                    foreach (var command in ProjectCommand.All.Where(c => !c.Fill))
                        Add("绑定" + command.Role + "窗口…", () => ProjectWindows.Bind(this, group, command));
                    menu.Items.Add(new Separator());
                    foreach (var command in ProjectCommand.All) Add(command.Title, () => DesktopLayouts.Run(command.Target(group.id)));
                    menu.Items.Add(new Separator());
                    Add("解除本次绑定", () => { ProjectWindows.Forget(group.id); Note("已解除本次绑定。"); });
                    var button = Button("项目窗口", () => menu.IsOpen = true);
                    menu.PlacementTarget = button;
                    menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
                    actions.Children.Add(Gap(button, 0, 5));
                }
                panel.Children.Add(Gap(Line(actions, Button("应用", () => DesktopLayouts.Run(group.id)),
                    Gap(Button("编辑", () => EditLayout(group.Copy())), 0, 6),
                    Gap(Button("删除", () => DesktopTools.Guard(() => {
                        if (!Confirm("删除「" + group.name + "」？已绑定的分区需重新选择。")) return;
                        DesktopLayouts.Save(group, true);
                        Render();
                    })), 0, 6)), 10));
            }
            panel.Children.Add(Gap(Line(Button("＋ 新建布局", () => EditLayout(new LayoutGroup()), true),
                Gap(Button("还原整组窗口", () => DesktopLayouts.Run("undo")), 0, 8),
                Gap(Button("停止", DesktopLayouts.Cancel), 0, 8)), 12));
        }

        private void EditLayout(LayoutGroup group)
        {
            var body = new StackPanel { Margin = new Thickness(24, 16, 24, 24) };
            var dialog = new Window {
                Title = "组合布局", Owner = this, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Width = Math.Min(710, SystemParameters.WorkArea.Width), Height = Math.Min(620, SystemParameters.WorkArea.Height),
                Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                    HorizontalScrollBarVisibility = ScrollBarVisibility.Auto }
            };
            var links = new System.Collections.Generic.List<LayoutWorkspace> { null };
            var labels = new System.Collections.Generic.List<string> { "不关联" };
            foreach (var plugin in model.plugins.Where(p => p.enabled && !string.IsNullOrEmpty(p.project))) {
                var draft = new WorkflowDraft(plugin.manifest, plugin);
                for (int i = 0; i < draft.File.commands.Count; i++) {
                    draft.Select(i);
                    var link = LayoutWorkspace.From(draft);
                    if (link == null) continue;
                    links.Add(link);
                    labels.Add(draft.Current.name);
                }
            }
            void Draw() {
                body.Children.Clear();
                body.Children.Add(Label("布局名称", 14, Paint.Dark, true));
                var name = Input(group.name, s => group.name = s, 395);
                name.MaxLength = 32;
                body.Children.Add(Gap(name, 8));
                int selected = group.workspace == null ? 0 : links.FindIndex(group.workspace.Same);
                body.Children.Add(Gap(Line(Label("工作区完成后应用", 13), Gap(Choice(labels, selected, i => {
                    var old = group.workspace;
                    group.workspace = links[i];
                    if (group.workspace != null) foreach (var item in group.slots) {
                        if (LocalApp.Comparer.Equals(item.path, group.workspace.editor) &&
                            (string.IsNullOrEmpty(item.titleRule) || item.titleRule == old?.ProjectName))
                            item.titleRule = group.workspace.ProjectName;
                    }
                    Draw();
                }, 395), 0, 10)), 12));
                if (group.workspace != null) body.Children.Add(Gap(Body((selected < 0 ? "工作区已变更或停用 · " : "") +
                    group.workspace.directory), 6));
                body.Children.Add(Gap(Body("在插件管理中启用项目工作区后可关联。联动只等待窗口，不重复启动应用。标题填完整名称或独立片段，例如 demo-b。留空时须只有一个普通窗口。"), 8));
                var screens = Forms.Screen.AllScreens;
                var ids = new[] { "" }.Concat(screens.Select(s => s.DeviceName)).ToList();
                var titles = new[] { "所在屏幕" }.Concat(screens.Select((s,i) =>
                    (i+1) + " · " + s.Bounds.Width + "×" + s.Bounds.Height + (s.Primary ? " 主屏" : ""))).ToArray();
                foreach (var slot in group.slots) {
                    var app = Label(slot.Name, 14, Paint.Dark, true);
                    app.Width = 136;
                    app.ToolTip = slot.path;
                    var monitor = Choice(titles, ids.IndexOf(slot.screen), i => slot.screen = ids[i], 170);
                    var placement = Choice(LayoutSlot.Tiles.Select(t => Sector.Placements[t]).Concat(new[] { "自定义比例" }),
                        slot.placement == null ? LayoutSlot.Tiles.Length : Array.IndexOf(LayoutSlot.Tiles, slot.placement),
                        i => { slot.recordedEdges = null; slot.placement = LayoutSlot.Tiles.ElementAtOrDefault(i); Draw(); }, 144);
                    body.Children.Add(Gap(Line(app, monitor, Gap(placement, 0, 8),
                        Gap(Button("移除", () => { group.slots.Remove(slot); Draw(); }), 0, 8)), 14));
                    var title = Input(slot.titleRule ?? "", s => slot.titleRule = s.Length == 0 ? null : s, 347);
                    title.MaxLength = 256;
                    body.Children.Add(Gap(Line(Label("窗口标题（可选）", 13), Gap(title, 0, 10),
                        Gap(Button("检查匹配", () => DesktopTools.Guard(() =>
                            MessageBox.Show(dialog, Native.InspectLayoutSlot(slot), "窗口匹配"))), 0, 8)), 6));
                    if (ids.IndexOf(slot.screen) < 0) body.Children.Add(Body("显示器未连接，请重新选择。"));
                    if (slot.placement == null) {
                        StackPanel Percent(string title, int value, Action<int> update) =>
                            Line(Label(title, 12), Gap(Input(value.ToString(), s => { slot.recordedEdges = null; update(int.TryParse(s, out int n) ? n : -1); }, 62), 0, 6));
                        body.Children.Add(Gap(Line(Percent("左 %", slot.x, v => slot.x = v),
                            Gap(Percent("上 %", slot.y, v => slot.y = v), 0, 14),
                            Gap(Percent("宽 %", slot.width, v => slot.width = v), 0, 14),
                            Gap(Percent("高 %", slot.height, v => slot.height = v), 0, 14)), 8));
                    }
                }
                body.Children.Add(Gap(Line(Button("＋ 添加应用…", () => {
                    var picker = new OpenFileDialog { Filter = "应用程序|*.exe", Multiselect = true };
                    if (picker.ShowDialog(dialog) != true) return;
                    foreach (var path in picker.FileNames) {
                        if (group.slots.Count >= 8 || group.slots.Any(s => LocalApp.Comparer.Equals(path, s.path)) ||
                            LocalApp.Comparer.Equals(path, typeof(Studio).Assembly.Location)) {
                            MessageBox.Show(dialog, "最多选择 8 个不同的外部应用。"); continue;
                        }
                        string rule = LocalApp.Comparer.Equals(path, group.workspace?.editor) ? group.workspace.ProjectName : null;
                        group.slots.Add(new LayoutSlot { path = path, titleRule = rule, placement = group.slots.Count == 0 ? "left" : "right" });
                    }
                    Draw();
                }), Gap(Button("读取这些窗口的当前位置", () => DesktopTools.Guard(() => {
                    group = DesktopLayouts.Capture(group);
                    Draw();
                })), 0, 8)), 15));
                void Option(string text, bool value, Action<bool> set) {
                    var toggle = new CheckBox { Content = text, IsChecked = value };
                    toggle.Click += (_, e) => set(toggle.IsChecked == true);
                    body.Children.Add(Gap(toggle, 12));
                }
                Option("应用布局时打开尚未运行的应用", group.launch, v => group.launch = v);
                Option("应用单独启动时也自动定位（只启用这一套）", group.automatic, v => group.automatic = v);
                body.Children.Add(Gap(Line(Label("等待时间（2–60 秒）", 13),
                    Input(group.timeout.ToString(), s => group.timeout = int.TryParse(s, out var n) ? n : 0, 65)), 12));
                body.Children.Add(Gap(Body("布局只在本机保存。停止或超时不会关闭已打开的应用。"), 8));
                body.Children.Add(Gap(Line(Button("保存布局", () => DesktopTools.Guard(() => {
                    DesktopLayouts.Save(group); dialog.DialogResult = true;
                }), true), Gap(Button("取消", dialog.Close), 0, 10)), 14));
            }
            Draw();
            if (dialog.ShowDialog() == true) Render();
        }
    }
}
