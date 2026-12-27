using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private string scriptID;
        private readonly Dictionary<string, string> scriptResults = new Dictionary<string, string>();

        internal void ShowScripts(string id = null)
        {
            if (id != null) scriptID = id;
            page = Page.Scripts;
            Render();
        }

        private ComboBox ScriptPicker(string id, Action<string> change, int width)
        {
            var options = model.scripts.OrderByDescending(s => s.favorite).ThenBy(s => s.name).ToList();
            int index = options.FindIndex(s => s.id == id);
            var labels = new[] { string.IsNullOrEmpty(id) ? "选择本机脚本" : "请重新选择脚本" }
                .Concat(options.Select(s => (s.enabled ? "" : "已停用 · ") + s.name));
            return Choice(labels, index + 1, i => change(i == 0 ? "" : options[i - 1].id), width);
        }

        private void ScriptChoice(StackPanel panel, Sector item)
        {
            var picker = ScriptPicker(item.target, id => {
                var old = model.scripts.Find(s => s.id == item.target);
                RecordEdit();
                if (item.name == "" || item.name == old?.name) item.name = model.scripts.Find(s => s.id == id)?.name ?? "";
                item.target = id;
                Changed(); Render();
            }, 228);
            panel.Children.Add(Gap(Line(picker, Gap(Button("管理", () => ShowScripts(item.target)), 0, 8)), 12));
            panel.Children.Add(Gap(Body("仅在本机运行，每次执行前确认脚本和工作目录。"), 6));
        }

        internal void RunScript(string id, Window owner = null, IntPtr original = default)
        {
            bool wasModal = modal;
            modal = true;
            try {
                var script = LocalScript.Resolve(model.scripts, id);
                TestWorkflow(owner ?? this, script.Trial(), scriptId: id, original: original);
                if (page == Page.Scripts) Render();
            } catch (Exception e) { MessageBox.Show(e.Message, "无法运行脚本"); }
            finally { modal = wasModal; }
        }

        private void BindScript(LocalScript script)
        {
            var old = Items[selected];
            if (!Confirm("将「" + old.Label + "」替换为脚本「" + script.name + "」？" +
                         (old.children == null ? "" : "此分区的子轮盘也会被替换。"))) return;
            var next = old.ChangeType(LocalScript.Reference);
            next.target = script.id; next.name = script.name;
            RecordEdit(); Items[selected] = next;
            page = Page.Editor; Changed(); Render();
        }

        private void SaveScript(LocalScript script)
        {
            if (PluginRunning) throw new InvalidDataException("请等待正在运行的操作结束。");
            var next = model.Snapshot();
            int index = next.scripts.FindIndex(s => s.id == script.id);
            if (index < 0) next.scripts.Add(script);
            else next.scripts[index] = script;
            LocalScript.ValidateAll(next.scripts);
            if (Json.Write(next).Length > Settings.MaxBytes)
                throw new InvalidDataException("设置已超过 8 MB，请改用外部脚本文件。");
            if (index >= 0 && model.scripts[index].name != script.name) {
                history.Reset();
                foreach (var item in model.profiles.SelectMany(p => p.All))
                    if (item.kind == LocalScript.Reference && item.target == script.id && item.name == model.scripts[index].name)
                        item.name = script.name;
            }
            model.scripts = next.scripts;
            scriptID = script.id;
            Changed();
        }

        private void RenderScripts()
        {
            var grid = Split(285);
            workspace.Children.Add(grid);
            var left = new DockPanel { Margin = new Thickness(22) };
            grid.Children.Add(new Border { Background = Paint.Ink("#F6F6FC"), Child = left });
            var head = new StackPanel();
            DockItem(left, head);
            head.Children.Add(Label("本机脚本", 20, Paint.Dark, true));
            void Edit(LocalScript copy) {
                if (EditScript(this, copy) != null) Render();
            }
            var create = Button("＋ 新建脚本", () => Edit(new LocalScript()), true, 117);
            var import = Button("添加文件", () => {
                var file = PickScript(this);
                if (file != null) Edit(new LocalScript { path = file, name = Path.GetFileNameWithoutExtension(file) });
            }, false, 114);
            head.Children.Add(Gap(Line(create, Gap(import, 0, 8)), 14));
            head.Children.Add(Gap(Line(Button("模板与 AI", () => ShowScriptCatalog(), false, 117),
                Gap(Button("执行历史", ShowScriptHistory, false, 114), 0, 8)), 8));

            var list = new StackPanel();
            var right = new StackPanel { Margin = new Thickness(26, 21, 26, 18) };
            var scroll = Scroll(right);
            Grid.SetColumn(scroll, 1); grid.Children.Add(scroll);
            var filter = new CheckBox { Content = "仅收藏", VerticalAlignment = VerticalAlignment.Center };
            string query = "";
            var search = Input("", value => { query = value.Trim(); RefreshList(); }, 162);
            search.ToolTip = "按名称或分类搜索";
            head.Children.Add(Gap(Label("搜索名称或分类", 12, Paint.Muted), 16));
            head.Children.Add(Gap(Line(search, Gap(filter, 0, 12)), 6));
            filter.Click += (_, __) => RefreshList();
            left.Children.Add(Gap(Scroll(list), 11));
            void RefreshList()
            {
                list.Children.Clear(); right.Children.Clear();
                var matches = model.scripts.Where(s => (filter.IsChecked != true || s.favorite) &&
                    (s.name + " " + s.category).IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0)
                    .OrderByDescending(s => s.favorite).ThenBy(s => s.category).ThenBy(s => s.name).ToList();
                var current = matches.Find(s => s.id == scriptID) ?? matches.FirstOrDefault();
                foreach (var script in matches) {
                    var row = Button("", () => { scriptID = script.id; RefreshList(); scroll.ScrollToTop(); }, false, 219, 10);
                    row.Height = 57;
                    var info = new StackPanel();
                    info.Children.Add(FixedLabel((script.favorite ? "★  " : "") + script.name, 192, 14,
                        current == script ? Paint.Accent : Paint.Dark, true));
                    info.Children.Add(Gap(FixedLabel((script.enabled ? "" : "已停用 · ") +
                        (script.path == null ? "内联" : "文件") + "  ·  " +
                        (script.category == "" ? "未分类" : script.category), 192, 12, Paint.Muted), 3));
                    row.Content = info;
                    if (script == current) row.Background = Paint.Ink("#EAE5FF");
                    list.Children.Add(Gap(row, 7));
                }
                if (current == null) {
                    if (model.scripts.Count != 0) { right.Children.Add(Body("没有匹配的脚本。请更换关键词或取消收藏筛选。", 14)); return; }
                    right.Children.Add(Label("从第一个脚本开始", 22, Paint.Dark, true));
                    right.Children.Add(Gap(Body("编写 PowerShell 或 Python 代码，也可以选择本机 .ps1 或 .py 文件。保存后可在场景中复用，或直接绑定轮盘分区。", 14), 10));
                    var demo = new StackPanel();
                    demo.Children.Add(Label("示例  ·  查看当前工作目录", 16, Paint.Dark, true));
                    demo.Children.Add(Gap(Body("只输出当前目录，适合第一次试运行。打开示例不会保存或执行代码。", 13), 8));
                    demo.Children.Add(Gap(Button("打开示例", () => Edit(new LocalScript {
                        name = "查看工作目录", category = "示例", code = "Write-Output (Get-Location).Path"
                    }), true), 15));
                    right.Children.Add(Gap(Card(demo), 20));
                    right.Children.Add(Gap(Body("脚本可访问你的文件和网络。每次运行前都会展示完整内容，请只执行自己理解的代码。"), 18));
                    return;
                }
                ShowScriptDetails(right, current, Edit);
            }
            RefreshList();
            Note("PowerShell / Python 3   ·   仅本机   ·   运行前确认   ·   超时可设置为 1–600 秒");
        }

        private void ShowScriptDetails(StackPanel right, LocalScript script, Action<LocalScript> edit)
        {
            void Toggle(bool favorite)
            {
                var copy = script.Copy();
                if (favorite) copy.favorite = !copy.favorite;
                else copy.enabled = !copy.enabled;
                try { SaveScript(copy); Render(); }
                catch (Exception e) { Note(e.Message); }
            }
            var run = Button("试运行", () => RunScript(script.id), true);
            var bind = Button("绑定当前分区", () => BindScript(script));
            EnableTool(run, script.enabled);
            EnableTool(bind, script.enabled);
            right.Children.Add(Line(FixedLabel(script.name, 330, 21, Paint.Dark, true), run,
                Gap(Button("编辑", () => edit(script.Copy())), 0, 7), Gap(bind, 0, 7)));
            var refs = script.Uses(model).ToArray();
            right.Children.Add(Gap(Body((script.enabled ? "已启用" : "已停用") + "    ·    " +
                (script.category == "" ? "未分类" : script.category) + "    ·    当前分区   " + model.Active.name + " / " + Items[selected].Label, 13), 8));
            right.Children.Add(Gap(Line(Button(script.favorite ? "取消收藏" : "收藏", () => Toggle(true)),
                Gap(Button(script.enabled ? "停用" : "启用", () => Toggle(false)), 0, 7),
                Gap(Button("复制副本", () => {
                    var copy = script.Copy();
                    copy.id = Guid.NewGuid().ToString();
                    copy.name = (script.name.Length > 42 ? "脚本" : script.name) + " 副本";
                    edit(copy);
                }), 0, 7),
                Gap(Button("删除", () => {
                    if (PluginRunning) { Note("请等待正在运行的操作结束。"); return; }
                    if (refs.Length > 0) { MessageBox.Show(this, "请先移除以下引用，再删除脚本。\n\n" + string.Join("\n", refs.Take(12)), "脚本正在使用"); return; }
                    if (!Confirm("从本机脚本库删除「" + script.name + "」？" +
                        (script.path == null ? "内联代码会一并删除。" : "原始 .ps1 文件会保留。"))) return;
                    history.Reset(); model.scripts.RemoveAll(s => s.id == script.id);
                    scriptResults.Remove(script.id); Changed(); Render();
                }), 0, 7)), 13));
            right.Children.Add(Gap(Body((script.path ?? "内联 " + script.Language) + "   ·   超时 " +
                StepLimits.ScriptSeconds(script.timeoutSeconds) + " 秒", 13), 14));
            right.Children.Add(Gap(Body("工作目录    " + (script.directory ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile))), 3));
            string source;
            try {
                if (script.path == null) source = script.code;
                else using (var file = new WorkflowScript(script.Source, null)) source = file.Body;
            } catch (Exception e) { source = "文件不可用  ·  " + e.Message; }
            var code = CodeBox(source, true); code.Height = 157;
            right.Children.Add(Gap(code, 8));
            right.Children.Add(Gap(Body(refs.Length == 0 ? "暂无引用" : "使用位置    " + string.Join("，", refs)), 10));
            right.Children.Add(Gap(Label("最近运行结果（退出后清除）", 13, Paint.Dark, true), 12));
            var result = CodeBox(scriptResults.TryGetValue(script.id, out var output) ? output : "尚未运行", true);
            result.Height = 95;
            right.Children.Add(Gap(result, 7));
        }

        private static TextBox TimeoutInput(int seconds, Action<int> change)
        {
            var input = Input((seconds == 0 ? StepLimits.DefaultTimeout : seconds).ToString(),
                value => change(int.TryParse(value, out int n) && n >= 1 && n <= StepLimits.MaxTimeout ? n : -1), 65);
            input.MaxLength = 3;
            input.ToolTip = "1–600 秒，默认 30 秒";
            return input;
        }

        private static string PickScript(Window owner)
        {
            var picker = new OpenFileDialog { Title = "选择本机脚本", Filter = "PowerShell 或 Python|*.ps1;*.py" };
            return picker.ShowDialog(owner) == true ? picker.FileName : null;
        }

        private LocalScript EditScript(Window owner, LocalScript draft)
        {
            bool wasModal = modal;
            modal = true;
            try {
                var dialog = Dialog(model.scripts.Any(s => s.id == draft.id) ? "编辑脚本" : "新建脚本");
                dialog.Owner = owner;
                dialog.Height = Math.Min(681, SystemParameters.WorkArea.Height - 10);
                if (draft.options == null) draft.options = new ScriptOptions();
                if (draft.path != null) draft.options.python = draft.path.EndsWith(".py", StringComparison.OrdinalIgnoreCase);
                var panel = (StackPanel)dialog.Content;
                dialog.Content = null;
                var scroller = Scroll(panel);
                scroller.Background = Paint.White;
                dialog.Content = scroller;
                panel.Children.Add(Line(FixedLabel("脚本名称", 353, 14, Paint.Dark, true), Label("分类（可选）", 14, Paint.Dark, true)));
                var name = Input(draft.name, v => draft.name = v, 337); name.MaxLength = 48;
                var category = Input(draft.category, v => draft.category = v, 193); category.MaxLength = 24;
                panel.Children.Add(Gap(Line(name, Gap(category, 0, 16)), 6));
                var code = CodeBox(draft.code, false);
                code.Height = 203; code.Width = 546; code.HorizontalAlignment = HorizontalAlignment.Left;
                code.MaxLength = 16384;
                var directory = Input(draft.directory ?? "", v => draft.directory = v.Trim() == "" ? null : v.Trim(), 447);
                var status = Body("检查和保存不会执行脚本。PowerShell 中文文件请使用 UTF-8 BOM。");
                var path = FixedLabel("", 416, 12, Paint.Muted);
                string inline = draft.code;
                Button change = null;
                var tools = new Border();
                var browse = Button("选择文件", () => {
                    string chosen = PickScript(dialog);
                    if (chosen == null) return;
                    draft.path = chosen;
                    draft.options.python = chosen.EndsWith(".py", StringComparison.OrdinalIgnoreCase);
                    if (!draft.options.python) draft.options.interpreter = "";
                    if (string.IsNullOrWhiteSpace(name.Text)) name.Text = Path.GetFileNameWithoutExtension(chosen);
                    DrawSource();
                });
                change = Button("改为编写", () => { draft.path = null; DrawSource(); });
                void DrawSource()
                {
                    bool file = draft.path != null;
                    if (!code.IsReadOnly) inline = code.Text;
                    code.IsReadOnly = file;
                    path.ToolTip = path.Text = draft.path ?? "内联 " + draft.Language + "    ·    最多 16 KB";
                    tools.Child = ScriptControls(dialog, draft.options, () => draft.path != null, DrawSource);
                    if (file) {
                        try { using (var preview = new WorkflowScript(draft.Source, null)) code.Text = preview.Body; }
                        catch (Exception e) { code.Text = e.Message; }
                    } else code.Text = inline;
                    change.Visibility = file ? Visibility.Visible : Visibility.Collapsed;
                }
                DrawSource();
                panel.Children.Add(Gap(tools, 10));
                panel.Children.Add(Gap(Line(path, browse), 10));
                panel.Children.Add(Gap(code, 5));
                panel.Children.Add(Gap(Line(FixedLabel("工作目录（留空使用用户主目录）", 420, 13, Paint.Dark, true), change), 9));
                panel.Children.Add(Gap(Line(directory, Gap(Button("选择目录", () => {
                    using (var picker = new System.Windows.Forms.FolderBrowserDialog()) {
                        if (picker.ShowDialog() == System.Windows.Forms.DialogResult.OK) directory.Text = picker.SelectedPath;
                    }
                }), 0, 9)), 6));
                panel.Children.Add(Gap(Line(Label("执行超时（秒）"), Gap(TimeoutInput(draft.timeoutSeconds,
                    n => draft.timeoutSeconds = n), 0, 8), Gap(Body("1–600 秒，默认 30 秒"), 0, 10)), 10));
                panel.Children.Add(Gap(status, 10));
                void Submit(bool save, bool check)
                {
                    try {
                        draft.name = name.Text.Trim();
                        draft.category = category.Text.Trim();
                        draft.code = draft.path == null ? code.Text : "";
                        draft.Validate();
                        if (save) {
                            using (new WorkflowScript(draft.Source, draft.directory)) { }
                            SaveScript(draft);
                            scriptResults.Remove(draft.id);
                            dialog.DialogResult = true;
                        } else {
                            if (!check && !draft.enabled) throw new InvalidDataException("脚本已停用，请先启用。");
                            TestWorkflow(dialog, draft.Trial(), check: check, scriptId: "");
                        }
                    } catch (Exception e) { status.Text = e.Message; status.Foreground = Paint.Ink("#BB364D"); }
                }
                var cancel = Button("取消", () => dialog.DialogResult = false);
                cancel.IsCancel = true;
                panel.Children.Add(Gap(Line(Button("检查", () => Submit(false, true)),
                    Gap(Button("试运行", () => Submit(false, false)), 0, 8), Gap(cancel, 0, 220),
                    Gap(Button("保存脚本", () => Submit(true, false), true, 112), 0, 8)), 14));
                return dialog.ShowDialog() == true ? draft : null;
            } finally { modal = wasModal; }
        }
    }
}
