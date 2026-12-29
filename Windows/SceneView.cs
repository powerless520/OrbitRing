using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private string sceneID;
        private string runningScene;
        private SceneCheck lastCheck;
        private bool checking;
        internal bool SceneRunning => runningScene != null;
        internal Func<Sector, IntPtr, string, bool, bool, CancellationToken, Task<bool>> DispatchSceneStep = SceneLaunch.Open;
        internal Func<Window, string, string, MessageBoxButton, MessageBoxResult> ShowTemplatePreview = MessageBox.Show;
        internal SceneHotkeys Hotkeys { get; set; }
        internal bool SceneBlocked => modal || previewing || !IsEnabled;
        internal Action<string> WriteClipboardText = Clipboard.SetText;
        internal Func<string, CancellationToken, Task<Process>> StartPrefillApp = Native.LaunchForPrefill;
        internal void ShowScenes()
        {
            if (SceneRunning) sceneID = runningScene;
            page = Page.Scenes;
            Render();
        }

        private static Border Card(UIElement child, string color = "#F6F6FC", int padding = 16) =>
            new Border { Child = child, Background = Paint.Ink(color), Padding = new Thickness(padding),
                CornerRadius = new CornerRadius(12) };

        private static TextBlock FixedLabel(string text, int width, int size = 13, Brush color = null, bool strong = false)
        {
            var label = Label(text, size, color ?? Paint.Dark, strong);
            label.Width = width;
            label.ToolTip = text;
            return label;
        }

        private static ScrollViewer Scroll(UIElement child) => new ScrollViewer {
            Content = child, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };

        private static Grid Split(int width)
        {
            var grid = new Grid();
            Grid.SetColumnSpan(grid, 2);
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(width) });
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            return grid;
        }

        private void CopyValue(string text, string success)
        {
            try { WriteClipboardText(text); Note(success); }
            catch (System.Runtime.InteropServices.ExternalException) { Note("剪贴板正在使用，请稍后再试。"); }
        }

        private void SceneChoice(StackPanel right, Sector item)
        {
            int index = model.scenes.FindIndex(s => s.id == item.target);
            var choose = Choice(new[] { "选择已保存的场景" }.Concat(model.scenes.Select(s => s.recipe.name)), index + 1, i => {
                if (i == 0) { Render(); return; }
                var chosen = model.scenes[i - 1];
                RecordEdit();
                if (item.name == "" || (index >= 0 && item.name == model.scenes[index].recipe.name)) item.name = chosen.recipe.name;
                item.target = chosen.id;
                Changed(); Render();
            }, 226);
            right.Children.Add(Gap(Line(choose, Gap(Button("管理", () => { sceneID = item.target; ShowScenes(); }), 0, 8)), 12));
        }

        private void RenderScenes()
        {
            var grid = Split(265);
            workspace.Children.Add(grid);
            var left = new DockPanel { Margin = new Thickness(22, 22, 18, 18) };
            grid.Children.Add(new Border { Background = Paint.Ink("#F6F6FC"), Child = left });
            DockItem(left, Line(FixedLabel("我的场景", 126, 19, Paint.Dark, true),
                Button("＋ 新建", () => NewScene(new SceneRecipe {
                    name = "新场景", steps = { WorkflowDraft.NewStep("browser") } }), true, 94)));
            var current = model.scenes.FirstOrDefault(s => s.id == sceneID);
            var list = new StackPanel();
            var templates = Button("从模板开始", () => { sceneID = null; Render(); }, current == null, 210);
            list.Children.Add(Gap(templates, 18));
            foreach (var scene in model.scenes) {
                var item = Button("", () => { sceneID = scene.id; Render(); }, false, 210, 9);
                item.Height = 54;
                var details = new StackPanel();
                details.Children.Add(FixedLabel(scene.recipe.name, 185, 14, scene == current ? Paint.Accent : Paint.Dark, true));
                details.Children.Add(Gap(Label(SceneFlow.Labels[(int)scene.executionMode] + " · " + scene.recipe.steps.Count + " 步" +
                    (scene.shortcut == 0 ? "" : "    ·    " + Scene.ShortcutName(scene.shortcut)), 11, Paint.Muted), 2));
                item.Content = details;
                if (scene == current) {
                    item.Background = Paint.Ink("#EAE5FF");
                    item.Loaded += (s, e) => item.BringIntoView();
                }
                list.Children.Add(Gap(item, 8));
            }
            DockItem(left, Gap(Line(Button("粘贴并预览", PasteImport, false, 102),
                Gap(Button("导入文件", Import, false, 100), 0, 8)), 8), Dock.Bottom);
            if (SceneRunning && runningScene != current?.id) {
                var active = model.scenes.FirstOrDefault(s => s.id == runningScene);
                var stop = Button("停止场景", StopPlugin, true, 210);
                stop.ToolTip = "停止「" + active?.recipe.name + "」的后续步骤";
                DockItem(left, Gap(stop, 8), Dock.Bottom);
            }
            if (imports.CanUndo && runningScene == null)
                DockItem(left, Gap(Button("撤销上次导入", UndoImport, false, 210), 8), Dock.Bottom);
            left.Children.Add(Scroll(list));
            var panel = new StackPanel { Margin = new Thickness(28, 23, 28, 18) };
            var main = Scroll(panel);
            Grid.SetColumn(main, 1); grid.Children.Add(main);
            if (current == null) {
                panel.Children.Add(Label("从一个日常场景开始", 23, Paint.Dark, true));
                panel.Children.Add(Gap(Body("选择模板，按习惯调整步骤。保存后可绑定轮盘，也可设置独立快捷键。", 13), 6));
                int n = 0;
                foreach (var recipe in SceneRecipe.Templates().Concat(SceneTools.Examples())) {
                    var summary = new StackPanel();
                    summary.Children.Add(FixedLabel(recipe.name, 438, 15, Paint.Dark, true));
                    summary.Children.Add(Gap(FixedLabel(string.Join(" → ", recipe.steps.Select(s => s.Summary)), 438, 12, Paint.Muted), 4));
                    void Review() {
                        string steps = string.Join("\n", recipe.steps.Select((step, index) => (index + 1) + ". " + step.Summary));
                        if (ShowTemplatePreview(this, steps + "\n\n" + SceneTools.Guidance(recipe) + "\n\n继续编辑副本？",
                            recipe.name, MessageBoxButton.OKCancel) == MessageBoxResult.OK) NewScene(recipe);
                    }
                    panel.Children.Add(Gap(Card(Line(FixedLabel((++n).ToString("00"), 42, 16, Paint.Accent, true), summary,
                        Button("预览模板", Review, false, 108))), 12));
                }
                Note(SceneRunning ? "场景运行中。停止只会取消后续步骤，已打开的项目会保留。"
                    : "预览和保存都不会启动应用。场景只会在你主动运行时执行。");
                return;
            }
            var r = current.recipe;
            bool running = runningScene == current.id;
            var report = lastCheck?.SceneId == current.id ? lastCheck : null;
            int missing = r.steps.Where(s => !s.disabled && s.IsApp).Select(s => s.value).Distinct()
                .Count(slot => !current.bindings.TryGetValue(slot, out string file) || !File.Exists(file));
            if (missing > 0 && report?.Issues.Count == 0) report = null;
            var run = running ? Button("停止场景", StopPlugin, true)
                : Button("运行场景", () => RunScene(current.id, IntPtr.Zero), true);
            var check = Button("检查场景", () => RunScene(current.id, IntPtr.Zero, true));
            check.ToolTip = "只检查本机配置，不打开应用、访问网站、复制或预填文本。";
            var edit = Button("编辑", () => EditScene(current.Snapshot()));
            var remove = Button("删除", () => DeleteScene(current));
            EnableTool(run, running || (missing == 0 && runningScene == null));
            EnableTool(check, !SceneRunning);
            EnableTool(edit, !running);
            EnableTool(remove, !running);
            panel.Children.Add(Line(FixedLabel(r.name, 247, 21, Paint.Dark, true),
                run, Gap(check, 0, 7), Gap(edit, 0, 7), Gap(remove, 0, 7)));
            string key = Scene.ShortcutName(current.shortcut);
            if (current.shortcut > 0 && Hotkeys != null && !Hotkeys.Active(current))
                key += model.paused ? "（已暂停）" : "（被占用，请编辑更换）";
            panel.Children.Add(Gap(Body("快捷键  " + key + "     ·     " + r.steps.Count + " 个步骤     ·     " +
                SceneFlow.Labels[(int)current.executionMode] + "执行", 13), 8));
            if (current.executionMode != SceneMode.Serial)
                panel.Children.Add(Gap(Body(SceneFlow.Description(current.executionMode, current.prefill)), 4));
            if (r.HasScripts)
                panel.Children.Add(Gap(Body("仅本机使用。运行前统一确认脚本，每个脚本单独执行，失败时按该步骤的设置处理。"), 4));
            if (r.Slots.Any()) {
                string behavior = current.reuseApps ? "优先切换到已打开的应用窗口" : "每次请求启动应用";
                panel.Children.Add(Gap(Body(behavior + (current.prefill ? "，预填末步会新开。" : "。")), 4));
            }
            if (report != null) {
                bool ok = report.Issues.Count == 0;
                string message = report.Summary;
                if (ok && r.steps.Any(s => s.kind == "website")) message += "网址仅检查格式，未联网。";
                panel.Children.Add(Gap(Card(Body(message, 13), ok ? "#E5F6EE" : "#FFF1DD", 12), 10));
            } else if (missing > 0)
                panel.Children.Add(Gap(Body("还需选择 " + missing + " 个本机应用。选好后即可运行或绑定分区。", 13), 9));
            int index = 0;
            foreach (var step in r.steps) {
                string summary = step.Summary;
                var row = Line(FixedLabel((++index).ToString("00"), 42, 14, Paint.Accent, true));
                if (step.disabled) {
                    row.Children.Add(FixedLabel("已停用   /   " + summary, 530, 13, Paint.Muted));
                } else if (step.kind == LocalScript.Reference) {
                    var script = model.scripts.Find(s => s.id == step.value);
                    row.Children.Add(FixedLabel("运行脚本   /   " + (script == null ? "待绑定" : script.name +
                        (script.enabled ? "" : "（已停用）")), 440));
                    row.Children.Add(Button("脚本管理", () => ShowScripts(step.value)));
                } else if (step.kind == "application") {
                    bool ready = current.bindings.TryGetValue(step.value, out var path) && File.Exists(path);
                    row.Children.Add(FixedLabel(summary + "   /   " + (ready ? path : path == null ? "待绑定" : "原应用已找不到"), 440));
                    var choose = Button(ready ? "更换应用" : "选择应用", () => BindSceneApp(current, step.value));
                    EnableTool(choose, !running);
                    row.Children.Add(choose);
                } else row.Children.Add(FixedLabel(summary, 538, 13));
                if (step.CustomFailure && !step.disabled)
                    panel.Children.Add(Gap(Label("第 " + index + " 步   ·   " + step.FailureLabel, 12, Paint.Accent), 10));
                if (step.after != null) panel.Children.Add(Gap(Body("依赖  ·  " + StepGraph.Caption(step, r.steps)), 5));
                if (report != null && report.Issues.TryGetValue(index, out string issue)) {
                    var details = new StackPanel();
                    details.Children.Add(row);
                    var help = Line(FixedLabel(issue, 440, 13, Paint.Ink("#97420C")));
                    if (issue == SceneLaunch.MissingDirectory)
                        help.Children.Add(Button("编辑目录", () => EditScene(current.Snapshot())));
                    else if (step.kind == "terminal") help.Children.Add(Button("终端设置", ShowPreferences));
                    details.Children.Add(Gap(help, 5, 42));
                    panel.Children.Add(Gap(Card(details, "#FFF6E9", 13), 9));
                } else panel.Children.Add(Gap(Card(row, "#F6F6FC", 13), 9));
            }
            if (!string.IsNullOrWhiteSpace(r.text)) {
                var snippet = new StackPanel();
                snippet.Children.Add(Line(FixedLabel(current.prefill ? "预填末步应用的空白输入框" :
                    current.copyText ? "运行完成后自动复制" : "文本模板  ·  仅手动复制", 480, 14, Paint.Dark, true),
                    Button("复制文本", () => CopyValue(r.text, "文本已复制。请确认输入框后按 Ctrl + V。"))));
                var content = Body(r.text, 13);
                content.MaxHeight = 84; content.ToolTip = "点击编辑可查看全文";
                snippet.Children.Add(Gap(content, 5));
                panel.Children.Add(Gap(Card(snippet, "#F2EFFF"), 12));
            }
            var assign = Button("绑定当前分区", () => AssignScene(current), true);
            EnableTool(assign, missing == 0 && !running);
            var actions = Line(assign);
            if (!r.LocalOnly) {
                actions.Children.Add(Gap(Button("复制场景 JSON", () => {
                    if (Confirm("复制内容包含全部网址和文本模板。请先确认没有私人信息。"))
                        CopyValue(r.Export(), "场景已复制，不含本机应用路径或快捷键。");
                }), 0, 8));
                actions.Children.Add(Gap(Button("复制导入链接", () => CopyImportLink(() => ImportLink.ForScene(r))), 0, 8));
            } else actions.Children.Add(Gap(Label("含本机步骤或自定义失败策略，仅本机使用", 12, Paint.Muted), 0, 12));
            actions.Children.Add(Gap(Button("AI 助手", ShowAssistant), 0, 8));
            panel.Children.Add(Gap(actions, 16));
            panel.Children.Add(Gap(Body("当前分区  ·  " + model.Active.name + "  /  " +
                (group == null ? "" : group.Label + "  /  ") + Items[selected].Label), 8));
            Note(running && checking ? "正在检查本机配置，尚未运行任何步骤。" :
                running ? "运行中，可停止后续步骤。已打开的项目会保留。" : "在「轮盘编辑」中选择要绑定的分区。分享链接前请检查网址和文本。");
        }

        private void BindSceneApp(Scene scene, string slot)
        {
            modal = true;
            try {
                var path = PickSceneApp(this);
                if (path == null) return;
                var copy = scene.Snapshot();
                copy.bindings[slot] = path;
                copy.Validate();
                var next = model.Snapshot();
                next.scenes[model.scenes.IndexOf(scene)] = copy;
                if (Json.Write(next).Length > Settings.MaxBytes) { Note("设置超过 8 MB，请减少场景内容。"); return; }
                scene.bindings = copy.bindings;
                Changed(); Render();
            } finally { modal = false; }
        }

        private void AssignScene(Scene scene)
        {
            try { scene.Plan(File.Exists); }
            catch (InvalidDataException e) { Note(e.Message); return; }
            var old = Items[selected];
            if (!Confirm("将「" + old.Label + "」替换为「" + scene.recipe.name + "」？" +
                         (old.children == null ? "" : "此分区的子轮盘也会被替换。"))) return;
            var item = old.ChangeType("scene");
            item.target = scene.id; item.name = scene.recipe.name;
            RecordEdit(); Items[selected] = item;
            page = Page.Editor; Changed(); Render();
        }

        private void DeleteScene(Scene scene)
        {
            if (!Confirm("删除「" + scene.recipe.name + "」？已绑定的分区将标为待配置。")) return;
            if (runningScene == scene.id) StopPlugin();
            history.Reset();
            model.scenes.Remove(scene);
            foreach (var item in model.profiles.SelectMany(p => p.All).Where(s => s.kind == "scene" && s.target == scene.id)) {
                item.kind = "unassigned"; item.target = "";
            }
            sceneID = model.scenes.FirstOrDefault()?.id;
            Changed(); Render();
        }

        internal async void RunScene(string id, IntPtr original, bool checkOnly = false)
        {
            if (PluginRunning) { Note("已有工作流在运行。"); return; }
            var current = model.scenes.FirstOrDefault(s => s.id == id);
            if (current == null) { Note("请先选择有效场景。"); return; }
            workflow = new CancellationTokenSource();
            Process launched = null;
            var prepared = new System.Collections.Generic.Dictionary<string, WorkflowScript>();
            string result = null;
            string copyText = null;
            var token = workflow.Token;
            var recovery = new StepRecovery(error => PromptFailure(this, error, true, token));
            try {
                var scene = current.Snapshot();
                string terminal = model.terminalPath;
                lastCheck = null;
                checking = true;
                runningScene = scene.id;
                if (page == Page.Scenes) Render();
                var library = model.scripts.ToArray();
                string Inspect(PluginOperation step)
                {
                    if (step.Kind != LocalScript.Reference) return SceneLaunch.CheckDestination(step, terminal);
                    try {
                        var script = LocalScript.Resolve(library, step.Target);
                        if (!prepared.ContainsKey(script.id))
                            prepared.Add(script.id, new WorkflowScript(script.Source, script.directory));
                        return null;
                    } catch (Exception e) { return e.Message; }
                }
                var report = await Task.Run(() => new SceneCheck(scene, File.Exists, Inspect, token), token);
                token.ThrowIfCancellationRequested();
                checking = false;
                if (terminal != model.terminalPath && scene.recipe.steps.Any(s => !s.disabled && s.kind == "terminal")) {
                    result = "检查期间终端设置已更改，未运行任何步骤。请重试。";
                    return;
                }
                if (checkOnly || report.Issues.Count != 0) {
                    lastCheck = report;
                    result = report.Summary;
                    if (!checkOnly && !Exiting && (!IsVisible || WindowState == WindowState.Minimized || page != Page.Scenes || sceneID != id)) {
                        page = Page.Scenes;
                        sceneID = id;
                        Show(); WindowState = WindowState.Normal; Activate();
                    }
                    return;
                }
                var plan = report.Plan();
                int Row(int i) => plan[i].EditorIndex ?? i;
                if (prepared.Count > 0) {
                    foreach (var pair in prepared) {
                        token.ThrowIfCancellationRequested();
                        CollectParameters(this, pair.Value, LocalScript.Resolve(library, pair.Key).name, original);
                    }
                    string preview = string.Join("\n\n", plan.Select((step, index) => step.Kind != LocalScript.Reference ? null :
                        "第 " + (Row(index) + 1) + " 步 · " + LocalScript.Resolve(library, step.Target).name +
                        "   ·   " + FailurePreview(scene.recipe.steps[Row(index)]) + "   " +
                        StepGraph.Caption(scene.recipe.steps[Row(index)], scene.recipe.steps) +
                        "\n" + prepared[step.Target].Preview).Where(value => value != null));
                    if (!ConfirmScripts(this, preview)) { result = "已取消，未执行任何步骤。"; return; }
                    token.ThrowIfCancellationRequested();
                }
                var pending = new System.Collections.Generic.SortedSet<int>();
                var graph = new StepGraph();
                async Task Dispatch(int index, Sector item, bool concurrent)
                {
                    if (item.kind == LocalScript.Reference) {
                        try { scriptResults[item.target] = await prepared[item.target].Run(token); }
                        catch (Exception e) { scriptResults[item.target] = e.Message; throw; }
                    } else if (index == plan.Count - 1 && scene.prefill && item.kind == "application" &&
                               recovery.Skipped.Count == 0)
                        launched = await StartPrefillApp(item.target, token);
                    else if (!await DispatchSceneStep(item, original, terminal, scene.reuseApps, concurrent, token))
                        pending.Add(Row(index) + 1);
                }
                await SceneFlow.ExecuteAsync(scene, plan, async (index, item, concurrent) => {
                    int row = Row(index);
                    var step = scene.recipe.steps[row];
                    if (!graph.Allows(step, row, out var input)) return;
                    WorkflowScript runner = item.kind == LocalScript.Reference ? prepared[item.target] : null;
                    if (runner != null) {
                        runner.Values.Remove("ORBIT_INPUT");
                        if (input != null) runner.Values["ORBIT_INPUT"] = input;
                    }
                    string name = item.kind == LocalScript.Reference ? LocalScript.Resolve(library, item.target).name :
                        item.kind == "application" ? Path.GetFileName(item.target) : step.Summary;
                    bool ok = await recovery.Run(step, row, name, () => Dispatch(index, item, concurrent), token,
                        attempt => Note("正在重试第 " + (row + 1) + " 步   ·   第 " + attempt + " 次尝试"));
                    graph.Record(step, ok, runner?.Output);
                }, token, (first, last) => {
                    first = Row(first); last = Row(last);
                    string range = first == last ? (first + 1).ToString() : (first + 1) + "–" + (last + 1);
                    Note("运行中  ·  " + scene.recipe.name + "  ·  " + range + " / " + scene.recipe.steps.Count +
                        "  ·  " + (first == last ? scene.recipe.steps[first].Summary : "并行启动"));
                });
                token.ThrowIfCancellationRequested();
                if (!graph.CanDeliver) {
                    result = recovery.Skipped.Count == 0 ? "没有成功执行的动作。" : "场景未全部成功。";
                    if (scene.prefill) result += " 未预填文本。";
                    else if (scene.copyText) result += " 未修改剪贴板。";
                } else if (scene.prefill && launched != null) {
                    Note("正在等待新应用的空白输入框…");
                    bool filled = launched != null && await ScenePrefill.TryFill(launched, plan.Last().Target,
                        scene.recipe.text, token);
                    result = filled ? "已预填，未发送。" : "未找到匹配的空白输入框。请在场景中手动复制文本。";
                } else if (scene.prefill) {
                    result = "未执行末步应用，未预填文本。";
                } else if (scene.copyText && !string.IsNullOrWhiteSpace(scene.recipe.text)) {
                    copyText = scene.recipe.text;
                    result = "已复制文本。确认目标位置后按 Ctrl + V 粘贴。";
                } else result = "场景已完成  ·  " + scene.recipe.name;
                if (pending.Count != 0) result = "已请求打开，未能确认第 " + string.Join("、", pending) + " 步的窗口。"
                    + (copyText != null || scene.prefill ? "  " + result : "  ·  " + scene.recipe.name);
                if (recovery.Skipped.Count != 0) result = "第 " + string.Join("、", recovery.Skipped) +
                    " 步失败，已跳过。  " + result;
                if (graph.Omitted.Count > 0) result = "条件未满足，跳过第 " + string.Join("、", graph.Omitted) + " 步。 " + result;
            } catch (OperationCanceledException) {
                result = recovery.StoppedAt != null ? "第 " + recovery.StoppedAt.Number + " 步失败，场景已停止。" :
                    checking ? "检查已停止，未运行任何步骤。" : "场景已停止。";
            }
              catch (Exception e) { MessageBox.Show(e.Message, "场景未完成", MessageBoxButton.OK, MessageBoxImage.Warning); }
            finally {
                foreach (var script in prepared.Values) script.Dispose();
                launched?.Dispose(); workflow.Dispose(); workflow = null; runningScene = null; checking = false;
                if (!Exiting && (page == Page.Scenes || page == Page.Scripts)) Render();
                if (copyText != null && !token.IsCancellationRequested && !Exiting) CopyValue(copyText, result);
                else if (result != null) Note(result);
            }
        }
    }
}
