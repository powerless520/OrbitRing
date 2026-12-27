using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void CreateWorkspace()
        {
            modal = true;
            try {
                using (var folder = new System.Windows.Forms.FolderBrowserDialog {
                    Description = "第 1 步 · 选择项目目录，接下来选择 VS Code 或 Cursor"
                }) {
                    if (folder.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                    string app = PickSceneApp(this);
                    if (app == null) return;
                    if (!WorkflowDraft.SupportsProject(app)) {
                        MessageBox.Show(this, "请选择 VS Code 或 Cursor。其他应用可在新建插件中设置为仅启动。");
                        return;
                    }
                    var draft = WorkflowDraft.Workspace(folder.SelectedPath, app);
                    WorkflowWindow(null, draft).ShowDialog();
                }
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "无法创建工作区"); }
            finally { modal = false; }
        }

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

        private static string BaseKind(string kind)
        {
            switch (kind) {
                case "projectApp": return "application";
                case "projectFolder": return "folder";
                case "projectTerminal": return "terminal";
                case "scriptFile": return "script";
                default: return kind;
            }
        }

        private static string WorkflowTitle(string kind) => kind == "wait" ? "等待" :
            BaseKind(kind) == "script" ? "运行脚本" : Sector.Titles[BaseKind(kind)];

        internal Window WorkflowWindow(Plugin original, WorkflowDraft workspaceDraft = null)
        {
            var draft = workspaceDraft ?? (original != null && original == model.workflowDraft?.manifest
                ? WorkflowDraft.Resume(model.workflowDraft)
                : new WorkflowDraft(original, model.plugins.FirstOrDefault(p => p.manifest == original)));
            int selectedStep = 0;
            Border selectedBox = null;
            PluginStep removed = null;
            int removedIndex = 0;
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
            var baseline = workspaceDraft == null ? draft.Fingerprint : null;
            string lastSource = null;
            dialog.Closing += (s, e) => {
                if (saved || (source == null || source.Text == lastSource) &&
                    draft.Fingerprint == baseline) return;
                if (MessageBox.Show(dialog, "关闭后将丢弃尚未保存的修改。", "放弃编辑？",
                    MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes)
                    e.Cancel = true;
            };

            Action<int> locate = i => { selectedStep = i; draw(); };
            Action reset = () => { removed = null; selectedStep = 0; offset = 0; draw(); };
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
                            source = null; reset(); return;
                        }
                        draw();
                    } catch (Exception ex) { MessageBox.Show(dialog, ex.Message, "请检查插件"); }
                });
                DockItem(head, mode, Dock.Right);
                if (source == null) DockItem(head, Gap(Button("流程图", () => {
                    EditGraph(dialog, draft.Current.steps); draw();
                }), 0, 8), Dock.Right);
                if (source != null)
                    DockItem(head, Button("放弃源码修改", () => {
                        if (MessageBox.Show(dialog, "恢复到进入 JSON 模式前的表单？", "放弃源码修改",
                            MessageBoxButton.YesNo) == MessageBoxResult.Yes) { source = null; draw(); }
                    }), Dock.Right);
                if (source == null) {
                    DockItem(head, Gap(Button("运行全部", () => TestWorkflow(dialog, draft, edit: locate), true), 0, 8), Dock.Right);
                    DockItem(head, Button("检查", () => TestWorkflow(dialog, draft, check: true, edit: locate)), Dock.Right);
                    mode.Margin = new Thickness(8, 0, 0, 0);
                }
                head.Children.Add(Line(Label("工作流编辑器", 19, Paint.Dark, true),
                    Gap(Label("修订 " + draft.File.revision, 12, Paint.Muted), 0, 14)));
                DockItem(root, head);

                var foot = new DockPanel { Margin = new Thickness(21, 12, 21, 12) };
                var trial = Button("逐步试运行", () => Trial(dialog, draft));
                var review = Button("预览步骤", () => {
                    try {
                        if (source != null) {
                            draft.LoadSource(Encoding.UTF8.GetBytes(source.Text));
                            source = null; reset();
                        }
                        if (Review(draft.File, dialog, draft)) { saved = true; dialog.Close(); }
                    } catch (Exception ex) { MessageBox.Show(dialog, ex.Message, "请检查插件"); }
                }, true);
                DockItem(foot, Gap(review, 0, 9), Dock.Right);
                if (source == null) DockItem(foot, trial, Dock.Right);
                var status = FixedLabel("检查全部动作和网址后再安装。", 485, 12, Paint.Muted);
                var saveDraft = Button("保存草稿", () => {
                    try {
                        var previous = model.workflowDraft;
                        if (previous != null && previous.manifest.id != draft.File.id &&
                            MessageBox.Show(dialog, "替换本机草稿「" + previous.manifest.name + "」？", "保存草稿",
                                MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
                        var snapshot = model.Snapshot();
                        snapshot.workflowDraft = draft.SaveCopy();
                        if (Json.Write(snapshot).Length > Settings.MaxBytes) throw new InvalidDataException("设置超过 8 MB。");
                        model.workflowDraft = snapshot.workflowDraft;
                        Changed(); Render();
                        baseline = draft.Fingerprint;
                        status.Text = "已保存到本机，可从插件页继续编辑。";
                    } catch (Exception ex) { MessageBox.Show(dialog, ex.Message, "无法保存草稿"); }
                });
                if (source == null) {
                    trial.Margin = new Thickness(9, 0, 0, 0);
                    DockItem(foot, saveDraft, Dock.Right);
                }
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
                var step = steps[selectedStep];
                var types = WorkflowDraft.EditorKinds;
                var commands = draft.File.commands;
                var name = Input(draft.File.name, v => draft.File.name = v, 156);
                var action = Input(command.name, v => command.name = v, 151);
                name.MaxLength = action.MaxLength = 48;
                var picker = Choice(commands.Select(c => c.name), commands.IndexOf(command),
                    i => { if (commands[i] != command) { draft.Select(i); reset(); } }, 136);
                var top = Line(Label("插件", 13, Paint.Muted), Gap(name, 0, 9),
                    Gap(Label("动作", 13, Paint.Muted), 0, 22), Gap(picker, 0, 9),
                    Gap(Label("名称", 13, Paint.Muted), 0, 16), Gap(action, 0, 9),
                    Gap(Tool("＋ 新动作", () => { draft.AddCommand(); reset(); }, commands.Count < 12, 96), 0, 17),
                    Gap(Tool("删除动作", () => {
                        if (MessageBox.Show(dialog, "删除「" + command.name + "」和全部步骤？", "删除动作",
                            MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes) {
                            draft.RemoveCommand(); reset();
                        }
                    }, commands.Count > 1, 91), 0, 8));
                top.Margin = new Thickness(23, 2, 0, 14);
                DockItem(root, top);
                var area = new DockPanel();
                root.Children.Add(area);
                var side = new DockPanel { Width = 301, Background = Paint.Ink("#F6F6FC") };
                DockItem(area, side, Dock.Left);
                var addMenu = new ContextMenu();
                foreach (string kind in types) {
                    var option = new MenuItem { Header = WorkflowTitle(kind) };
                    option.Click += (_, __) => {
                        draft.AddStep(kind); selectedStep = steps.Count - 1;
                        if (kind == "application") ChooseWorkflowApp(dialog, draft, steps.Last());
                        offset = 10000; draw();
                    };
                    addMenu.Items.Add(option);
                }
                var add = Tool("＋ 添加步骤", () => addMenu.IsOpen = true, steps.Count < StepLimits.Count, 104);
                addMenu.PlacementTarget = add;
                addMenu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
                DockItem(side, Gap(Line(FixedLabel("执行顺序    " + steps.Count + " / 32", 158, 14, Paint.Dark, true), add), 12, 20));
                if (removed != null && steps.Count < StepLimits.Count)
                    DockItem(side, Gap(Button("撤销删除", () => {
                        selectedStep = Math.Min(removedIndex, steps.Count);
                        steps.Insert(selectedStep, removed); removed = null; repaint();
                    }), 5, 20), Dock.Bottom);
                var rows = new StackPanel { Margin = new Thickness(14, 0, 0, 10) };
                scroll.Content = rows; side.Children.Add(scroll);
                TextBlock summary = null;
                Action validate = () => {
                    string problem = draft.Problem();
                    int total = steps.Where(item => !item.disabled && item.kind == "wait").Sum(item =>
                        int.TryParse(item.value, out int ms) && ms > 0 && ms <= StepLimits.Delay ? ms : 0);
                    status.Text = problem ?? ("等待 " + total + " / 120000 毫秒    ·    " +
                        (draft.File.LocalOnly ? "含本机步骤，无法导出或编辑 JSON" : "拖动左侧序号排序，安装后需启用"));
                    status.ToolTip = status.Text;
                    status.Foreground = problem == null ? Paint.Muted : Paint.Ink("#BB364D");
                    EnableTool(saveDraft, problem == null);
                    EnableTool(review, problem == null);
                    EnableTool(mode, problem == null && !draft.File.LocalOnly);
                    if (summary != null) summary.ToolTip = summary.Text = WorkflowTarget(draft, step);
                };
                name.TextChanged += (_, __) => validate();
                action.TextChanged += (_, __) => {
                    ((string[])picker.ItemsSource)[commands.IndexOf(command)] = command.name;
                    picker.Items.Refresh();
                    picker.SelectedIndex = commands.IndexOf(command);
                    validate();
                };
                int moving = -1;
                foreach (var item in steps) {
                    int index = steps.IndexOf(item);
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
                    bool active = index == selectedStep;
                    var background = Paint.Ink(active ? "#E8E3FF" : "#FFFFFF");
                    var target = FixedLabel(WorkflowTarget(draft, item), 183, 12, Paint.Muted);
                    target.ToolTip = target.Text;
                    if (active) summary = target;
                    var detail = new StackPanel();
                    detail.Children.Add(Label((item.disabled ? "已停用 · " : "") + WorkflowTitle(item.kind), 14,
                        item.disabled ? Paint.Muted : active ? Paint.Accent : Paint.Dark, true));
                    detail.Children.Add(Gap(target, 3));
                    var box = new Border {
                        Width = 261, Padding = new Thickness(12, 9, 7, 9), CornerRadius = new CornerRadius(10),
                        HorizontalAlignment = HorizontalAlignment.Left, AllowDrop = true, Background = background,
                        Cursor = Cursors.Hand, Child = Line(handle, detail), Focusable = true
                    };
                    box.MouseLeftButtonDown += (_, e) => {
                        if (e.OriginalSource == handle) return;
                        if (!active) { selectedStep = index; repaint(); }
                        selectedBox?.Focus();
                    };
                    box.KeyDown += (_, e) => {
                        if (e.Key != Key.Up && e.Key != Key.Down) return;
                        e.Handled = true;
                        int to = index + (e.Key == Key.Up ? -1 : 1);
                        if (to < 0 || to >= steps.Count) return;
                        if (Keyboard.Modifiers == ModifierKeys.Control) draft.Move(index, to);
                        selectedStep = to; repaint();
                        selectedBox?.Focus();
                    };
                    if (active) selectedBox = box;
                    if (active) box.Loaded += (_, __) => box.BringIntoView();
                    box.PreviewDragOver += (s, e) => {
                        if (moving < 0) return;
                        e.Handled = true; e.Effects = DragDropEffects.Move;
                        box.Background = Paint.Ink("#E8E3FF");
                        ScrollSteps(scroll, e);
                    };
                    box.DragLeave += (s, e) => box.Background = background;
                    box.PreviewDrop += (s, e) => {
                        if (moving < 0) return;
                        e.Handled = true;
                        box.Background = background;
                        if (draft.Move(moving, index)) { selectedStep = index; repaint(); }
                    };
                    rows.Children.Add(Gap(box, 9));
                }
                scroll.ScrollToVerticalOffset(offset);
                var right = new DockPanel { Margin = new Thickness(24, 12, 18, 5) };
                area.Children.Add(right);
                var kindPicker = Choice(types.Select(WorkflowTitle), Array.IndexOf(types, BaseKind(step.kind)), i => {
                    if (step.IsScript && step.value.Length > 0 && MessageBox.Show(dialog, "放弃这一步的脚本？", "更换类型",
                        MessageBoxButton.YesNo) != MessageBoxResult.Yes) { repaint(); return; }
                    steps[selectedStep] = draft.Create(types[i], step.value);
                    steps[selectedStep].disabled = step.disabled;
                    steps[selectedStep].node = step.node;
                    if (types[i] == "application") ChooseWorkflowApp(dialog, draft, steps[selectedStep]);
                    repaint();
                }, 136);
                Action<int> move = i => { if (draft.Move(selectedStep, i)) { selectedStep = i; repaint(); } };
                var controls = Line(FixedLabel("第 " + (selectedStep + 1) + " 步", 62, 14, Paint.Dark, true), kindPicker,
                    Gap(Tool("↑", () => move(selectedStep - 1), selectedStep > 0), 0, 19),
                    Gap(Tool("↓", () => move(selectedStep + 1), selectedStep + 1 < steps.Count), 0, 6),
                    Gap(Tool("删除", () => {
                        removed = step; removedIndex = selectedStep;
                        draft.RemoveStep(selectedStep); selectedStep = Math.Min(selectedStep, steps.Count - 1); repaint();
                    }, steps.Count > 1, 60), 0, 6),
                    Gap(Tool("单步试运行", () => TestWorkflow(dialog, draft, selectedStep), !step.disabled, 98), 0, 57));
                DockItem(right, controls);
                void Insert(PluginStep next)
                {
                    if (steps.Count >= StepLimits.Count) return;
                    steps.Insert(++selectedStep, next);
                    repaint();
                }
                DockItem(right, Gap(Line(Tool("在下方插入", () => Insert(draft.Create("browser")),
                    steps.Count < StepLimits.Count, 94), Gap(Tool("复制步骤", () => Insert(step.Copy()),
                    steps.Count < StepLimits.Count, 82), 0, 6), Gap(Tool(step.disabled ? "启用步骤" : "停用步骤",
                    () => { step.disabled = !step.disabled; repaint(); }, true, 82), 0, 6),
                    Gap(Tool("从本步试运行", () => Trial(dialog, draft, selectedStep), !step.disabled, 110), 0, 6),
                    Gap(FailurePicker(step, selectedStep, validate), 0, 10)), 8));
                var inspector = new StackPanel();
                right.Children.Add(new ScrollViewer { Content = inspector, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
                WorkflowInspector(dialog, inspector, draft, step, validate, repaint);
                validate();
            };
            draw();
            return dialog;
        }

        private static string WorkflowTarget(WorkflowDraft draft, PluginStep step)
        {
            if (step.IsApp) return draft.Bindings.TryGetValue(step.value, out string path) ?
                (File.Exists(path) ? Path.GetFileName(path) : "应用已失效") + (step.UsesProject ? " · " + (draft.Project ?? "待选目录") : "") :
                "待选择本机应用";
            if (step.UsesProject) return draft.Project ?? "待选择项目目录";
            if (step.IsScript) return step.kind == "scriptFile" ? step.value :
                string.IsNullOrWhiteSpace(step.value) ? "待填写脚本" : (step.options?.python == true ? "Python" : "PowerShell") + " · 内联";
            return step.Summary;
        }

        private static void ChooseWorkflowApp(Window dialog, WorkflowDraft draft, PluginStep step, string path = null)
        {
            path = path ?? PickSceneApp(dialog);
            if (path == null) return;
            string canonical = LocalApp.Canonical(path);
            if (canonical == null || !File.Exists(canonical)) { MessageBox.Show(dialog, "请选择本机 .exe 文件。"); return; }
            var shared = draft.File.commands.SelectMany(c => c.steps.Where(s => s != step && s.IsApp && s.value == step.value)
                .Select(s => c.name + " · 第 " + (c.steps.IndexOf(s) + 1) + " 步")).ToArray();
            if (shared.Length > 0) {
                var result = MessageBox.Show(dialog, "同时更改以下步骤？选「否」只改这一步。\n" +
                    string.Join("\n", shared), "应用共用", MessageBoxButton.YesNoCancel);
                if (result == MessageBoxResult.Cancel) return;
                if (result == MessageBoxResult.No) step.value = draft.Create("application").value;
            }
            draft.Bindings[step.value] = canonical;
        }

        private void WorkflowInspector(Window dialog, StackPanel panel, WorkflowDraft draft, PluginStep step,
            Action validate, Action repaint)
        {
            string kind = BaseKind(step.kind);
            Action selectProject = () => {
                using (var picker = new System.Windows.Forms.FolderBrowserDialog {
                    Description = "选择工作流的共享项目目录", SelectedPath = draft.Project ?? ""
                }) {
                    if (picker.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                    var affected = draft.File.commands.SelectMany(c => c.steps.Where(s => s.UsesProject || s.IsScript)
                        .Select(s => c.name + " · 第 " + (c.steps.IndexOf(s) + 1) + " 步")).ToArray();
                    if (affected.Length > 1 && MessageBox.Show(dialog, "以下步骤将使用 " + picker.SelectedPath +
                        "\n" + string.Join("\n", affected), "更改项目目录", MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
                    draft.Project = picker.SelectedPath; repaint();
                }
            };
            void Target(string label, string value, string button, Action choose, bool showIcon = false) {
                bool app = showIcon && File.Exists(value);
                var path = FixedLabel(value, app ? 365 : 403, 13, Paint.Dark, true);
                path.ToolTip = value;
                panel.Children.Add(Gap(Label(label, 12, Paint.Muted), 18));
                var row = Line(path, Button(button, choose));
                if (app) {
                    row.Children.Insert(0, WorkflowIcon(value));
                    path.Margin = new Thickness(10, 0, 0, 0);
                }
                panel.Children.Add(Gap(row, 6));
            }
            if (step.IsApp) {
                draft.Bindings.TryGetValue(step.value, out string app);
                Target("本机应用    ·    可拖入 .exe 文件", app ?? "尚未选择",
                    app == null ? "选择应用" : "更换应用", () => { ChooseWorkflowApp(dialog, draft, step); repaint(); }, true);
                panel.Background = Brushes.Transparent;
                panel.AllowDrop = true;
                panel.Drop += (_, e) => {
                    if (e.Data.GetData(DataFormats.FileDrop) is string[] files && files.Length == 1) {
                        ChooseWorkflowApp(dialog, draft, step, files[0]); repaint();
                    }
                };
                panel.Children.Add(Gap(Choice(new[] { "仅启动应用", "用此应用打开项目" }, step.UsesProject ? 1 : 0,
                    i => { step.kind = i == 0 ? "application" : "projectApp"; repaint(); }, 222), 12));
                if (step.UsesProject && !WorkflowDraft.SupportsProject(app))
                    panel.Children.Add(Gap(Label("打开项目仅支持 VS Code 和 Cursor，请更换应用或改为仅启动。", 12, Paint.Ink("#BB364D")), 8));
                var slot = Input(step.value, v => { step.value = v; validate(); }, 200);
                slot.MaxLength = 32;
                panel.Children.Add(Gap(new Expander { Header = "高级 · 共享应用代号",
                    Content = Gap(Line(slot, Gap(Label("相同代号共用绑定", 12, Paint.Muted), 0, 8)), 6) }, 12));
            } else if (kind == "terminal" || kind == "folder") {
                panel.Children.Add(Gap(Label(kind == "terminal" ? "工作目录    ·    只打开终端，不输入命令" : "目标目录", 13, Paint.Muted), 23));
                panel.Children.Add(Gap(Choice(WorkflowDraft.FolderNames.Concat(new[] { "项目目录…" }),
                    step.UsesProject ? 4 : Array.IndexOf(WorkflowDraft.Folders, step.value), i => {
                        step.kind = i == 4 ? (kind == "terminal" ? "projectTerminal" : "projectFolder") : kind;
                        step.value = i == 4 ? "" : WorkflowDraft.Folders[i];
                        repaint();
                        if (i == 4 && draft.Project == null) selectProject();
                    }, 274), 10));
            } else if (step.IsScript) {
                if (step.options == null) step.options = new ScriptOptions();
                panel.Children.Add(Gap(ScriptControls(dialog, step.options, () => step.kind == "scriptFile", repaint), 10));
                panel.Children.Add(Gap(Line(Label("超时（秒）", 12, Paint.Muted),
                    Gap(TimeoutInput(step.timeoutSeconds, v => { step.timeoutSeconds = v; validate(); }), 0, 6),
                    Gap(Button(step.kind == "script" ? "选择文件" : "更换文件", () => {
                        var picker = new OpenFileDialog { Filter = "PowerShell 或 Python|*.ps1;*.py" };
                        if (picker.ShowDialog(dialog) != true) return;
                        if (step.kind == "script" && step.value.Length > 0 &&
                            MessageBox.Show(dialog, "用文件替换当前代码？", "更换脚本", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                        step.kind = "scriptFile"; step.value = picker.FileName;
                        step.options.python = step.value.EndsWith(".py", StringComparison.OrdinalIgnoreCase);
                        if (!step.options.python) step.options.interpreter = "";
                        repaint();
                    }), 0, 14)), 12));
                if (step.kind == "scriptFile") Target("脚本文件", step.value, "改为编写", () => {
                    step.kind = "script"; step.value = ""; repaint();
                });
                else {
                    var code = CodeBox(step.value, false);
                    code.Height = 122; code.Width = 516; code.MaxLength = 16384;
                    code.HorizontalAlignment = HorizontalAlignment.Left;
                    code.TextChanged += (_, __) => { step.value = code.Text; validate(); };
                    panel.Children.Add(Gap(code, 8));
                }
            } else {
                panel.Children.Add(Gap(Label(kind == "website" ? "HTTPS 网址" :
                    kind == "wait" ? "等待时长    ·    1–30000 毫秒，不能作为最后一步" : "浏览器", 13, Paint.Muted), 22));
                panel.Children.Add(Gap(WorkflowValue(step, validate), 10));
            }
            if (step.UsesProject || step.IsScript)
                Target("共享项目目录", draft.Project ?? (step.IsScript ? "使用用户主目录" : "尚未选择"), "选择目录", selectProject);
        }

        private static FrameworkElement WorkflowValue(PluginStep step, Action validate)
        {
            if (step.kind == "terminal" || step.kind == "folder")
                return Choice(WorkflowDraft.FolderNames, Array.IndexOf(WorkflowDraft.Folders, step.value),
                    i => { step.value = WorkflowDraft.Folders[i]; validate(); }, 274);
            if (step.kind == "browser") return Label("跟随系统默认浏览器", 13, Paint.Muted);
            var edit = Input(step.value, v => { step.value = v; validate(); }, step.kind == "website" ? 274 : 177);
            edit.MaxLength = step.kind == "website" ? 2048 : 5;
            edit.ToolTip = step.kind == "wait" ? "1–30000 毫秒" : "完整的 HTTPS 网址";
            if (step.kind == "website") return edit;
            return Line(edit, Gap(Label("毫秒", 12, Paint.Muted), 0, 10));
        }
    }
}
