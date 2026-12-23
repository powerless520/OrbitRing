using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void EditPlugin(Plugin original)
        {
            modal = true;
            try { WorkflowWindow(original).ShowDialog(); }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "无法编辑插件"); }
            finally { modal = false; }
        }

        private static Button Tool(string text, Action click, bool enabled = true, double width = 32)
        {
            var item = Button(text, click, false, width, 1);
            item.IsEnabled = enabled;
            if (!enabled) item.Opacity = .35;
            return item;
        }

        private static void DockItem(DockPanel parent, FrameworkElement element, Dock side = Dock.Top)
        {
            DockPanel.SetDock(element, side);
            parent.Children.Add(element);
        }

        internal Window WorkflowWindow(Plugin original)
        {
            var draft = new WorkflowDraft(original);
            var root = new DockPanel { Background = Paint.White, Width = 910, Height = 548 };
            var dialog = new Window {
                Owner = this, Title = "OrbitRing · 工作流编辑器", FontFamily = Paint.Font,
                Width = Math.Min(934, SystemParameters.WorkArea.Width - 16),
                Height = Math.Min(596, SystemParameters.WorkArea.Height - 16),
                ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Content = new Viewbox { Child = root }
            };
            TextBox source = null;
            Action draw = null;
            double offset = 0;
            bool saved = false;
            var baseline = draft.File.EditableSource();
            string lastSource = null;
            dialog.Closing += (s, e) => {
                if (saved || (source == null || source.Text == lastSource) &&
                    draft.Problem() == null && draft.File.EditableSource() == baseline) return;
                if (MessageBox.Show(dialog, "关闭后将丢弃尚未保存的修改。", "放弃编辑？",
                    MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes)
                    e.Cancel = true;
            };

            draw = () => {
                root.Children.Clear();
                var head = new DockPanel { Margin = new Thickness(23, 12, 23, 12) };
                var mode = Button(source == null ? "编辑 JSON" : "返回表单", () => {
                    try {
                        if (source == null) {
                            lastSource = draft.File.EditableSource();
                            source = CodeBox(lastSource, false);
                            source.Height = 405;
                        } else {
                            draft.LoadSource(Encoding.UTF8.GetBytes(source.Text));
                            source = null;
                        }
                        draw();
                    } catch (Exception ex) { MessageBox.Show(dialog, ex.Message, "请检查插件"); }
                });
                DockItem(head, mode, Dock.Right);
                if (source != null)
                    DockItem(head, Button("放弃源码修改", () => {
                        if (MessageBox.Show(dialog, "恢复到进入 JSON 模式前的表单？", "放弃源码修改",
                            MessageBoxButton.YesNo) == MessageBoxResult.Yes) { source = null; draw(); }
                    }), Dock.Right);
                head.Children.Add(Line(Label("工作流编辑器", 19, Paint.Dark, true),
                    Gap(Label("修订 " + draft.File.revision, 12, Paint.Muted), 0, 14)));
                DockItem(root, head);

                var foot = new DockPanel { Margin = new Thickness(21, 12, 21, 12) };
                var trial = Button("逐步试运行", () => Trial(dialog, draft));
                var review = Button("预览步骤", () => {
                    try {
                        var candidate = source == null ? Plugin.Parse(draft.File.Export()) :
                            Plugin.Parse(Encoding.UTF8.GetBytes(source.Text));
                        if (Review(candidate, dialog)) { saved = true; dialog.Close(); }
                    } catch (Exception ex) { MessageBox.Show(dialog, ex.Message, "请检查插件"); }
                }, true);
                DockItem(foot, Gap(review, 0, 9), Dock.Right);
                if (source == null) DockItem(foot, trial, Dock.Right);
                var status = Label("检查全部动作和网址后再安装。", 12, Paint.Muted);
                foot.Children.Add(status);
                DockItem(root, foot, Dock.Bottom);
                if (source != null) {
                    root.Children.Add(new Border { Child = source, Padding = new Thickness(22, 0, 22, 0) });
                    return;
                }
                var command = draft.Current;
                var steps = command.steps;
                var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
                Action repaint = () => { offset = scroll.VerticalOffset; draw(); };
                Action validate = () => {
                    string problem = draft.Problem();
                    int total = steps.Where(step => step.kind == "wait").Sum(step =>
                        int.TryParse(step.value, out int ms) && ms > 0 && ms <= 3000 ? ms : 0);
                    status.Text = problem ?? (steps.Count + " 个步骤    ·    等待 " + total + " / 5000 毫秒    ·    拖动左侧序号排序");
                    status.Foreground = problem == null ? Paint.Muted : Paint.Ink("#BB364D");
                    trial.IsEnabled = review.IsEnabled = mode.IsEnabled = problem == null;
                    trial.Opacity = review.Opacity = mode.Opacity = problem == null ? 1 : .42;
                };
                var area = new DockPanel();
                root.Children.Add(area);
                var side = new DockPanel { Width = 232, Background = Paint.Ink("#F6F6FC") };
                DockItem(area, side, Dock.Left);
                var info = new StackPanel { Margin = new Thickness(17, 18, 16, 8) };
                info.Children.Add(Label("插件名称", 12, Paint.Muted, true));
                var name = Input(draft.File.name, v => { draft.File.name = v; validate(); }, 198);
                name.MaxLength = 48;
                info.Children.Add(Gap(name, 7));
                info.Children.Add(Gap(Label("动作    " + draft.File.commands.Count + " / 12", 12, Paint.Muted, true), 22));
                DockItem(side, info);
                var addCommand = Button("＋ 添加动作", () => { draft.AddCommand(); offset = 0; draw(); }, false, 198);
                addCommand.IsEnabled = draft.File.commands.Count < 12;
                addCommand.Margin = new Thickness(17, 9, 17, 16);
                DockItem(side, addCommand, Dock.Bottom);
                var commands = new StackPanel { Margin = new Thickness(16, 0, 0, 0) };
                var list = new ScrollViewer { Content = commands, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
                side.Children.Add(list);
                TextBlock selectedTitle = null;
                foreach (var item in draft.File.commands) {
                    bool selectedItem = item == command;
                    var choice = Button("", () => {
                        draft.Select(draft.File.commands.IndexOf(item)); offset = 0; draw();
                    }, false, 198);
                    choice.Height = 43;
                    var title = Label(item.name, 13, selectedItem ? Paint.Accent : Paint.Dark, true);
                    title.Width = 135;
                    choice.Content = Line(title, Label(item.steps.Count + " 步", 11, Paint.Muted));
                    if (selectedItem) {
                        selectedTitle = title; choice.Background = Paint.Ink("#E8E4FF");
                        choice.BorderBrush = Paint.Ink("#D2C9FF");
                        choice.Loaded += (s, e) => choice.BringIntoView();
                    }
                    commands.Children.Add(Gap(choice, 5));
                }

                var right = new DockPanel { Margin = new Thickness(22, 17, 16, 0) };
                area.Children.Add(right);
                var action = Input(command.name, v => { selectedTitle.Text = command.name = v; validate(); }, 264);
                action.MaxLength = 48;
                var remove = Button("删除动作", () => {
                    if (MessageBox.Show(dialog, "从草稿删除「" + command.name + "」和全部步骤？", "删除动作",
                        MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes) {
                        draft.RemoveCommand(); offset = 0; draw();
                    }
                });
                remove.IsEnabled = draft.File.commands.Count > 1;
                if (!remove.IsEnabled) remove.Opacity = .4;
                DockItem(right, Line(Label("动作名称", 13, Paint.Dark, true), Gap(action, 0, 12), Gap(remove, 0, 191)));
                var add = Button("＋ 添加步骤", () => { draft.AddStep("folder"); offset = 10000; draw(); });
                add.IsEnabled = steps.Count < 8;
                if (!add.IsEnabled) add.Opacity = .4;
                var bar = new DockPanel { Margin = new Thickness(0, 17, 18, 4) };
                DockItem(bar, add, Dock.Right);
                bar.Children.Add(Label("执行顺序    " + steps.Count + " / 8", 13, Paint.Dark, true));
                DockItem(right, bar);
                var rows = new StackPanel();
                scroll.Content = rows;
                right.Children.Add(scroll);
                int moving = -1;
                foreach (var step in steps) {
                    int index = steps.IndexOf(step);
                    var handle = Label("⠿  " + (index + 1).ToString("00"), 13, Paint.Accent, true);
                    handle.Cursor = Cursors.SizeAll;
                    handle.Width = 49;
                    handle.ToolTip = "拖到目标行重新排序";
                    Point? origin = null;
                    handle.MouseLeftButtonDown += (s, e) => { origin = e.GetPosition(root); handle.CaptureMouse(); };
                    handle.MouseLeftButtonUp += (s, e) => { origin = null; handle.ReleaseMouseCapture(); };
                    handle.MouseMove += (s, e) => {
                        if (origin == null || e.LeftButton != MouseButtonState.Pressed ||
                            (e.GetPosition(root) - origin.Value).Length < SystemParameters.MinimumVerticalDragDistance) return;
                        origin = null;
                        handle.ReleaseMouseCapture();
                        moving = index;
                        try { DragDrop.DoDragDrop(handle, new DataObject("OrbitRing.Step", index), DragDropEffects.Move); }
                        finally { moving = -1; }
                    };
                    var kinds = Choice(WorkflowDraft.Kinds.Select(k => k == "wait" ? "等待" : Sector.Titles[k]),
                        Array.IndexOf(WorkflowDraft.Kinds, step.kind), k => {
                            steps[index] = WorkflowDraft.NewStep(WorkflowDraft.Kinds[k], step.value); repaint();
                        }, 123);
                    var parameter = new Border { Width = 274, Child = WorkflowValue(step, validate) };
                    var back = Tool("↑", () => { draft.Move(index, index - 1); repaint(); }, index > 0);
                    var next = Tool("↓", () => { draft.Move(index, index + 1); repaint(); }, index + 1 < steps.Count);
                    var delete = Tool("×", () => { draft.RemoveStep(index); repaint(); }, steps.Count > 1);
                    back.ToolTip = "上移"; next.ToolTip = "下移"; delete.ToolTip = "删除步骤";
                    var box = new Border {
                        Width = 612, Padding = new Thickness(13, 11, 9, 11), CornerRadius = new CornerRadius(10),
                        HorizontalAlignment = HorizontalAlignment.Left, AllowDrop = true, Background = Paint.Ink("#F6F6FC"),
                        Child = Line(handle, kinds, Gap(parameter, 0, 11), Gap(back, 0, 10), Gap(next, 0, 5), Gap(delete, 0, 5))
                    };
                    box.PreviewDragOver += (s, e) => {
                        if (moving < 0) return;
                        e.Handled = true; e.Effects = DragDropEffects.Move;
                        box.Background = Paint.Ink("#E8E3FF");
                    };
                    box.DragLeave += (s, e) => box.Background = Paint.Ink("#F6F6FC");
                    box.PreviewDrop += (s, e) => {
                        if (moving < 0) return;
                        e.Handled = true;
                        box.Background = Paint.Ink("#F6F6FC");
                        if (draft.Move(moving, index)) repaint();
                    };
                    rows.Children.Add(Gap(box, 9));
                }
                scroll.ScrollToVerticalOffset(offset);
                validate();
            };
            draw();
            return dialog;
        }

        private static FrameworkElement WorkflowValue(PluginStep step, Action validate)
        {
            if (step.kind == "terminal" || step.kind == "folder")
                return Choice(new[] { "主目录", "桌面", "文档", "下载" }, Array.IndexOf(WorkflowDraft.Folders, step.value),
                    i => { step.value = WorkflowDraft.Folders[i]; validate(); }, 274);
            if (step.kind == "browser") return Label("跟随系统默认浏览器", 13, Paint.Muted);
            var edit = Input(step.value, v => { step.value = v; validate(); }, step.kind == "website" ? 274 : 177);
            edit.MaxLength = step.kind == "website" ? 2048 : step.kind == "wait" ? 4 : 32;
            edit.ToolTip = step.kind == "application" ? "代号仅用小写字母、数字、短横线和下划线，安装后选择本机应用" :
                step.kind == "wait" ? "1–3000 毫秒" : "完整的 HTTPS 网址";
            if (step.kind == "website") return edit;
            return Line(edit, Gap(Label(step.kind == "wait" ? "毫秒" : "应用代号", 12, Paint.Muted), 0, 10));
        }
    }
}
