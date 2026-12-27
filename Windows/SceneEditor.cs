using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void NewScene(SceneRecipe source)
        {
            // The template stays pristine if the dialog is cancelled.
            try {
                var draft = new Scene { recipe = SceneRecipe.Parse(source.Export()) };
                draft.recipe.name = ImportDraft.SceneName(draft.recipe.name, model);
                EditScene(draft);
            } catch (InvalidDataException error) {
                MessageBox.Show(error.Message, "无法创建场景");
            }
        }

        private void EditScene(Scene draft)
        {
            modal = true;
            try {
                if (SceneWindow(draft).ShowDialog() != true) return;
                var old = model.scenes.FirstOrDefault(s => s.id == draft.id);
                if (old == null) model.scenes.Add(draft);
                else {
                    if (old.recipe.name != draft.recipe.name) history.Reset();
                    model.scenes[model.scenes.IndexOf(old)] = draft;
                    foreach (var item in model.profiles.SelectMany(p => p.All))
                        if (item.kind == "scene" && item.target == draft.id && item.name == old.recipe.name)
                            item.name = draft.recipe.name;
                }
                sceneID = draft.id;
                page = Page.Scenes;
                Changed(); Render();
                if (draft.shortcut > 0 && Hotkeys != null && !Hotkeys.Active(draft) && !model.paused)
                    Note("场景已保存，但快捷键被其他程序占用，请编辑更换。");
            } finally { modal = false; }
        }

        internal Window SceneWindow(Scene draft, ImportDraft import = null)
        {
            var recipe = draft.recipe;
            var steps = recipe.steps;
            var kindsForScene = import == null ? WorkflowDraft.Kinds.Concat(new[] { LocalScript.Reference }).ToArray()
                : WorkflowDraft.Kinds;
            var root = new DockPanel { Width = 990, Height = 662, Background = Paint.White };
            var dialog = new Window {
                Owner = this, Title = "场景预览与编辑", WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Width = Math.Min(1018, SystemParameters.WorkArea.Width - 20),
                Height = Math.Min(712, SystemParameters.WorkArea.Height - 20),
                FontFamily = Paint.Font, Content = new Viewbox { Child = root }
            };
            var top = new StackPanel { Margin = new Thickness(24, 18, 24, 12) };
            DockItem(root, top);
            top.Children.Add(Line(FixedLabel("场景名称", 698, 14, Paint.Dark, true), Label("全局快捷键", 14, Paint.Dark, true)));
            var name = Input(recipe.name, v => recipe.name = v, 676);
            name.MaxLength = 32;
            var shortcut = Choice(Enumerable.Range(0, 10).Select(Scene.ShortcutName), draft.shortcut,
                i => draft.shortcut = i, 238);
            top.Children.Add(Gap(Line(name, Gap(shortcut, 0, 22)), 8));
            var rows = new StackPanel();
            var scroller = Scroll(rows);
            var message = FixedLabel("失败策略按步骤保存。重试可能重复写入文件，请先确认操作可以重复。", 695, 12, Paint.Muted);
            var footer = new StackPanel { Margin = new Thickness(24, 10, 24, 17) };
            DockItem(root, footer, Dock.Bottom);
            var reuse = new CheckBox {
                Content = "优先切换到已打开的应用窗口（预填末步仍会新开）",
                IsChecked = draft.reuseApps, Margin = new Thickness(0, 0, 0, 9)
            };
            footer.Children.Add(reuse);
            var text = CodeBox(recipe.text, false);
            text.FontFamily = Paint.Font;
            text.Height = 70; text.MaxLength = 4000; text.AcceptsTab = false;
            int mode = draft.prefill ? 2 : draft.copyText ? 1 : 0;
            var hint = FixedLabel(SceneFlow.Description(draft.executionMode, draft.prefill), 438, 12, Paint.Muted);
            void UpdateHint() => hint.ToolTip = hint.Text = SceneFlow.Description(draft.executionMode, mode == 2);
            var execution = Choice(SceneFlow.Labels, (int)draft.executionMode, i => {
                draft.executionMode = (SceneMode)i;
                UpdateHint();
            }, 112);
            System.Windows.Automation.AutomationProperties.SetName(execution, "执行模式");
            top.Children.Add(Gap(Line(FixedLabel("执行模式", 80, 14, Paint.Dark, true), execution, Gap(hint, 0, 15)), 13));
            var delivery = Choice(new[] { "手动复制", "运行后复制到剪贴板", "预填末步应用的空白输入框" },
                mode, i => { mode = i; UpdateHint(); }, 254);
            footer.Children.Add(Line(FixedLabel("文本模板（可选）", 680, 13, Paint.Dark, true), delivery));
            footer.Children.Add(Gap(Body("预填仅支持最后启动的本机应用和单行文本，不会按回车。请勿填写密码或密钥。"), 4));
            footer.Children.Add(Gap(text, 8));
            void SaveDraft()
            {
                try {
                    recipe.name = recipe.name.Trim();
                    recipe.text = text.Text;
                    draft.copyText = mode == 1 && !string.IsNullOrWhiteSpace(recipe.text);
                    draft.prefill = mode == 2;
                    draft.reuseApps = reuse.IsChecked == true;
                    if (ImportDraft.SceneName(recipe.name, model, draft.id) != recipe.name)
                        throw new InvalidDataException("已有同名场景，请换个名称。");
                    if (draft.shortcut != 0 && model.scenes.Any(s => s.id != draft.id && s.shortcut == draft.shortcut))
                        throw new InvalidDataException("快捷键已绑定其他场景，请选择另一个。");
                    if (Hotkeys != null && !Hotkeys.Active(draft) && !Hotkeys.Available(draft.shortcut))
                        throw new InvalidDataException("快捷键已被其他程序占用，请选择另一个。");
                    foreach (var unused in draft.bindings.Keys.Except(recipe.Slots).ToList()) draft.bindings.Remove(unused);
                    draft.Validate();
                    var snapshot = model.Snapshot();
                    snapshot.scenes.RemoveAll(s => s.id == draft.id);
                    snapshot.scenes.Add(draft);
                    if (Json.Write(snapshot).Length > Settings.MaxBytes) throw new InvalidDataException("设置超过 8 MB，请减少场景内容。");
                    dialog.DialogResult = true;
                } catch (InvalidDataException e) { message.Text = e.Message; message.ToolTip = e.Message; }
            }
            var cancel = Button("取消", () => dialog.DialogResult = false);
            cancel.IsCancel = true;
            footer.Children.Add(Gap(Line(message, cancel,
                Gap(Button("保存场景", SaveDraft, true, 127), 0, 10)), 14));
            Action draw = null;
            var count = FixedLabel("", 666, 14, Paint.Dark, true);
            var add = Button("＋ 添加步骤", () => {
                if (steps.Count >= StepLimits.Count) return;
                steps.Add(WorkflowDraft.NewStep("browser"));
                draw(); scroller.ScrollToEnd();
            }, false, 136);
            top.Children.Add(Gap(Line(count, Tool("流程图", () => {
                EditGraph(dialog, steps); draw();
            }, import == null, 118), Gap(add, 0, 14)), 14));
            scroller.Margin = new Thickness(24, 0, 15, 0);
            root.Children.Add(scroller);
            string LastSlot() => recipe.LastEnabled?.IsApp == true ? recipe.LastEnabled.value : null;
            PluginStep moving = null;
            PluginStep reveal = null;
            string lastSlot = LastSlot();
            string lastApp = lastSlot != null && draft.bindings.TryGetValue(lastSlot, out var pathBefore) ? pathBefore : null;
            draw = () => {
                string slotNow = LastSlot();
                string appNow = slotNow != null && draft.bindings.TryGetValue(slotNow, out var pathNow) ? pathNow : null;
                if (mode == 2 && lastSlot != null && (slotNow != lastSlot || (lastApp != null && appNow != lastApp))) {
                    delivery.SelectedIndex = 0;
                    message.Text = "末步应用已更改，请重新选择是否预填。";
                }
                lastSlot = slotNow; lastApp = appNow;
                rows.Children.Clear();
                reuse.Visibility = recipe.Slots.Any() ? Visibility.Visible : Visibility.Collapsed;
                count.Text = "执行顺序    " + steps.Count + " / 32   ·   拖动序号排序" +
                    (steps.Any(s => s.disabled) ? "   ·   已停用 " + steps.Count(s => s.disabled) + " 步" : "") +
                    (recipe.HasScripts ? "   ·   脚本单独执行" : "");
                if (import != null) count.Text = import.Summary;
                EnableTool(add, steps.Count < StepLimits.Count);
                foreach (var step in steps) {
                    int index = steps.IndexOf(step);
                    void Move(int to)
                    {
                        steps.RemoveAt(index); steps.Insert(to, step); reveal = step; draw();
                    }
                    void Insert(PluginStep next)
                    {
                        if (steps.Count >= StepLimits.Count) return;
                        steps.Insert(index + 1, next); reveal = next; draw();
                    }
                    var kinds = Choice(kindsForScene.Select(k => k == "wait" ? "等待" : Sector.Titles[k]),
                        Array.IndexOf(kindsForScene, step.kind), i => {
                            var next = kindsForScene[i] == LocalScript.Reference
                                ? new PluginStep { kind = LocalScript.Reference, value = "" }
                                : WorkflowDraft.NewStep(kindsForScene[i], step.value);
                            if (next.kind == "application") {
                                int slot = 1;
                                while (recipe.Slots.Contains("app" + slot) || draft.bindings.ContainsKey("app" + slot)) slot++;
                                next.value = "app" + slot;
                            }
                            next.disabled = step.disabled;
                            next.node = step.node;
                            steps[index] = next; draw();
                        }, 121);
                    FrameworkElement value;
                    if (step.kind == LocalScript.Reference) {
                        var pick = ScriptPicker(step.value, id => step.value = id, 166);
                        value = Line(pick, Gap(Button("选文件", () => {
                            var file = PickScript(dialog);
                            if (file == null) return;
                            var added = EditScript(dialog, new LocalScript { path = file, name = Path.GetFileNameWithoutExtension(file) });
                            if (added != null) { step.value = added.id; draw(); }
                        }, false, 59, 4), 0, 5), Gap(Button("新建", () => {
                            var added = EditScript(dialog, new LocalScript());
                            if (added != null) { step.value = added.id; draw(); }
                        }, false, 49, 4), 0, 5));
                    } else if (step.kind == "application") {
                        draft.bindings.TryGetValue(step.value, out string bound);
                        var caption = FixedLabel(bound == null ? "待绑定 · " + step.value : Path.GetFileName(bound), 190);
                        caption.ToolTip = bound ?? step.value;
                        value = Line(caption, Button("选择应用", () => {
                            string path = PickSceneApp(dialog);
                            if (path == null) return;
                            var shared = steps.Where(item => item != step && item.IsApp && item.value == step.value).ToList();
                            if (shared.Count > 0) {
                                var answer = MessageBox.Show(dialog, "同时更改第 " +
                                    string.Join("、", shared.Select(item => steps.IndexOf(item) + 1)) +
                                    " 步？选「否」只改这一步。", "共用应用", MessageBoxButton.YesNoCancel);
                                if (answer == MessageBoxResult.Cancel) return;
                                if (answer == MessageBoxResult.No) {
                                    int n = 1;
                                    while (recipe.Slots.Contains("app" + n) || draft.bindings.ContainsKey("app" + n)) n++;
                                    step.value = "app" + n;
                                }
                            }
                            draft.bindings[step.value] = path; draw();
                        }, false, 93, 6));
                    } else value = WorkflowValue(step, () => { });
                    var handle = FixedLabel("⠿ " + (index + 1).ToString("00"), 45, 13, Paint.Accent, true);
                    handle.Cursor = Cursors.SizeAll;
                    handle.ToolTip = "拖动到目标行排序";
                    Point? down = null;
                    handle.MouseLeftButtonDown += (_, e) => { down = e.GetPosition(root); handle.CaptureMouse(); };
                    handle.MouseLeftButtonUp += (_, e) => { down = null; handle.ReleaseMouseCapture(); };
                    handle.MouseMove += (_, e) => {
                        if (down == null || e.LeftButton != MouseButtonState.Pressed ||
                            (e.GetPosition(root) - down.Value).Length < SystemParameters.MinimumVerticalDragDistance) return;
                        down = null; handle.ReleaseMouseCapture();
                        moving = step;
                        try { DragDrop.DoDragDrop(handle, new DataObject("OrbitRing.SceneStep", index), DragDropEffects.Move); }
                        finally { moving = null; }
                    };
                    var insert = Tool("插入", () => Insert(WorkflowDraft.NewStep("browser")), steps.Count < StepLimits.Count, 45);
                    insert.ToolTip = "在本步之后插入，可再选择动作类型";
                    var copyStep = Tool("复制", () => Insert(step.Copy()), steps.Count < StepLimits.Count, 45);
                    var toggle = Tool(step.disabled ? "启用" : "停用", () => { step.disabled = !step.disabled; draw(); }, true, 45);
                    toggle.ToolTip = "停用后跳过检查和执行，保留步骤设置";
                    kinds.Opacity = value.Opacity = step.disabled ? .55 : 1;
                    var row = Line(handle,
                        kinds, Gap(new Border { Child = value, Width = 295 }, 0, 13),
                        Gap(FailurePicker(step, index), 0, 6),
                        Gap(Tool("↑", () => Move(index - 1), index > 0), 0, 6),
                        Gap(Tool("↓", () => Move(index + 1), index + 1 < steps.Count), 0, 5),
                        Gap(insert, 0, 5), Gap(copyStep, 0, 5), Gap(toggle, 0, 5),
                        Gap(Tool("×", () => { steps.RemoveAt(index); draw(); }, steps.Count > 1), 0, 5));
                    if (import == null) {
                        var test = Tool("试", () => {
                            if (step.kind == LocalScript.Reference) { RunScript(step.value, dialog); return; }
                            var copy = new WorkflowDraft { Bindings = draft.bindings };
                            copy.Current.steps = steps;
                            copy.Current.name = recipe.name;
                            TestWorkflow(dialog, copy, index);
                        });
                        EnableTool(test, !step.disabled);
                        test.ToolTip = "单步试运行，不复制或预填文本";
                        row.Children.Add(Gap(test, 0, 6));
                    }
                    var box = Card(row, step.disabled ? "#EEEEF1" : "#F6F6FC", 10);
                    box.AllowDrop = true;
                    var normal = box.Background;
                    box.PreviewDragOver += (_, e) => {
                        if (moving == null) return;
                        e.Handled = true; e.Effects = DragDropEffects.Move;
                        box.Background = Paint.Ink("#E8E3FF");
                        ScrollSteps(scroller, e);
                    };
                    box.DragLeave += (_, __) => box.Background = normal;
                    box.PreviewDrop += (_, e) => {
                        if (moving == null) return;
                        e.Handled = true; box.Background = normal;
                        if (moving == step || !steps.Remove(moving)) return;
                        steps.Insert(index, moving); reveal = moving; draw();
                    };
                    if (reveal == step) { reveal = null; box.Loaded += (_, __) => box.BringIntoView(); }
                    rows.Children.Add(Gap(box, 6));
                }
            };
            draw();
            return dialog;
        }

        private static void ScrollSteps(ScrollViewer scroll, DragEventArgs e)
        {
            double y = e.GetPosition(scroll).Y;
            if (y < 32) scroll.LineUp();
            else if (y > scroll.ActualHeight - 32) scroll.LineDown();
        }
    }
}
