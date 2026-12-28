using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private string pluginID;
        private CancellationTokenSource workflow;
        internal bool PluginRunning => workflow != null;

        internal void StopPlugin() { workflow?.Cancel(); }

        internal async void RunPlugin(string reference, IntPtr original = default)
        {
            if (PluginRunning) { Note("已有工作流正在运行。"); return; }
            try {
                if (!Plugin.Reference(reference)) throw new InvalidDataException("请选择插件动作。");
                var key = reference.Split('/');
                var entry = model.plugins.FirstOrDefault(p => p.enabled && p.manifest.id == key[0]);
                int index = entry?.manifest.commands.FindIndex(c => c.id == key[1]) ?? -1;
                if (index < 0) throw new InvalidDataException("插件动作不可用，请重新绑定。");
                var draft = new WorkflowDraft(entry.manifest, entry);
                draft.Select(index);
                var result = await ExecuteWorkflow(this, draft, null, null, false, progress => Note(progress.Split('\n').FirstOrDefault(line => line.StartsWith("执行中")) ?? "正在运行工作流…"), original, () => DesktopLayouts.AfterWorkspace(draft));
                Note(result.Split('\n').FirstOrDefault(line => line.StartsWith("工作流结束，")) ?? "工作流已完成");
            } catch (OperationCanceledException) { Note("工作流已停止"); }
            catch (Exception ex) {
                MessageBox.Show(ex.Message, "工作流未完成", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }

        internal void ShowPlugins() { page = Page.Plugins; Render(); }

        private void PluginChoice(StackPanel right, Sector item)
        {
            var entries = model.plugins.Where(p => p.enabled)
                .SelectMany(p => p.manifest.commands.Select(c => new {
                    Key = p.manifest.id + "/" + c.id, Title = p.manifest.name + " · " + c.name,
                    Label = c.name, Count = c.steps.Count
                })).ToList();
            int index = entries.FindIndex(x => x.Key == item.target);
            var options = new List<string> { item.target == "" ? "选择已启用的动作" : "已停用或不可用" };
            options.AddRange(entries.Select(x => x.Title));
            var chooser = Choice(options, index + 1, i => {
                if (i == 0) { Render(); return; }
                var selectedAction = entries[i-1];
                RecordEdit();
                if (item.name == "" || (index >= 0 && item.name == entries[index].Label))
                    item.name = selectedAction.Label;
                item.target = selectedAction.Key;
                Changed(); Render();
            }, 228);
            right.Children.Add(Gap(Line(chooser, Gap(Button("管理", ShowPlugins), 0, 8)), 12));
            right.Children.Add(Gap(Label(index < 0 ? "请先在「插件」页安装并启用插件。" :
                entries[index].Count + " 个步骤 · 在插件管理中查看详情", 12, Paint.Muted), 7));
        }

        private static TextBlock Body(string text, double size = 12)
        {
            var label = Label(text, size, Paint.Muted);
            label.TextWrapping = TextWrapping.Wrap;
            label.TextTrimming = TextTrimming.None;
            label.LineHeight = size + 7;
            return label;
        }

        private void RenderPlugins()
        {
            var layout = new Grid();
            Grid.SetColumnSpan(layout, 2); workspace.Children.Add(layout);
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(280) });
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            var left = new DockPanel { Margin = new Thickness(22) };
            layout.Children.Add(new Border { Child = left, Background = Paint.Ink("#F6F6FC") });
            var header = new StackPanel();
            header.Children.Add(Label("我的插件", 19, Paint.Dark, true));
            header.Children.Add(Gap(Line(Button("＋ 新建插件", () => EditPlugin(null), true),
                Gap(Button("导入文件", ImportPlugin), 0, 9)), 15));
            var workspaceButton = Button("＋ 项目工作区", CreateWorkspace, false, 216);
            workspaceButton.ToolTip = "选择目录和编辑器，生成进入工作区、仅打开项目、仅打开终端三个动作";
            header.Children.Add(Gap(workspaceButton, 9));
            if (model.workflowDraft != null) {
                var resume = Button("继续草稿", () => EditPlugin(model.workflowDraft.manifest), false, 130);
                resume.ToolTip = model.workflowDraft.manifest.name;
                header.Children.Add(Gap(Line(resume, Gap(Tool("删除草稿", () => {
                    if (!Confirm("删除本机草稿「" + model.workflowDraft.manifest.name + "」？")) return;
                    model.workflowDraft = null; Changed(); Render();
                }, true, 78), 0, 8)), 9));
            }
            DockPanel.SetDock(header, Dock.Top); left.Children.Add(header);
            var note = Body("安装后默认停用。项目和脚本仅限本机，脚本每次运行前需确认。");
            DockPanel.SetDock(note, Dock.Bottom); left.Children.Add(note);
            var list = new StackPanel();
            var current = model.plugins.FirstOrDefault(p => p.manifest.id == pluginID) ?? model.plugins.FirstOrDefault();
            foreach (var installed in model.plugins) {
                var entry = Button("", () => { pluginID = installed.manifest.id; Render(); }, false, 210);
                entry.Height = 46;
                var title = Label(installed.manifest.name, 13, installed == current ? Paint.Accent : Paint.Dark, true);
                title.Width = 128;
                entry.Content = Line(title, Label(installed.enabled ? "已启用" : "已停用", 11,
                    installed.enabled ? Paint.Accent : Paint.Muted));
                if (installed == current) { entry.Background = Paint.Ink("#E9E4FF"); entry.BorderBrush = Paint.Ink("#D4CCFC"); }
                list.Children.Add(Gap(entry, 8));
            }
            left.Children.Add(Gap(new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }, 8));

            var main = new DockPanel { Margin = new Thickness(26, 25, 26, 17) };
            Grid.SetColumn(main, 1); layout.Children.Add(main);
            Note("插件动作 · 本机应用绑定不会随插件导出");
            if (current == null) {
                var welcome = new StackPanel { Width = 450, VerticalAlignment = VerticalAlignment.Center };
                welcome.Children.Add(Label("把几个动作合成一个分区", 22, Paint.Dark, true));
                welcome.Children.Add(Gap(Body("例如，打开下载文件夹，等待 350 毫秒，然后在同一目录打开终端。拖动步骤就能排序，也可导入他人分享的插件。", 14), 15));
                welcome.Children.Add(Gap(Button("从示例开始", () => EditPlugin(null), true), 20));
                main.Children.Add(welcome);
                return;
            }

            var plugin = current.manifest;
            var info = new StackPanel();
            var heading = Label(plugin.name, 20, Paint.Dark, true); heading.Width = 287;
            info.Children.Add(Line(heading, Button(current.enabled ? "停用" : "启用", () => {
                StopPlugin(); current.enabled = !current.enabled; Changed(); Render();
            }, !current.enabled), Gap(Button("编辑", () => EditPlugin(plugin)), 0, 7),
            Gap(Button("导出", () => ExportPlugin(plugin)), 0, 7),
            Gap(Button("卸载", () => {
                if (!Confirm("卸载「" + plugin.name + "」？相关分区会保留位置并标记为待配置。")) return;
                StopPlugin(); history.Reset(); model.RemovePlugin(plugin.id); Changed(); Render();
            }), 0, 7)));
            info.Children.Add(Gap(Body(plugin.id + "    ·    修订 " + plugin.revision + "    ·    " + plugin.commands.Count + " 个动作"), 5));
            info.Children.Add(Gap(Body("当前目标 · " + model.Active.name + " / " + (group == null ? "" : group.Label + " / ") + Items[selected].Label), 11));
            DockPanel.SetDock(info, Dock.Top); main.Children.Add(info);
            var actions = new StackPanel();
            if (current.project != null) actions.Children.Add(Body("项目目录 · " + current.project));
            foreach (var slot in plugin.Slots) {
                string bound; current.bindings.TryGetValue(slot, out bound);
                var summary = Label(slot + "   ·   " + (bound ?? "尚未绑定本机应用"), 13);
                summary.Width = 474; summary.ToolTip = bound;
                actions.Children.Add(Gap(Line(summary, Button("选择应用", () => BindLocal(current, slot))), 11));
            }
            foreach (var command in plugin.commands) {
                var card = new StackPanel();
                var title = Label(command.name, 15, Paint.Dark, true); title.Width = 460;
                var assign = Button("绑定当前分区", () => Assign(current, command), true);
                assign.IsEnabled = current.enabled;
                if (!current.enabled) assign.Opacity = .45;
                card.Children.Add(Line(title, assign));
                int step = 0;
                foreach (var action in command.steps)
                    card.Children.Add(Gap(Body((++step).ToString("00") + "      " + action.Summary +
                        (action.CustomFailure && !action.disabled ? "   ·   " + action.FailureLabel : ""), 13), 6));
                actions.Children.Add(Gap(new Border { Background = Paint.Ink("#F6F6FC"), CornerRadius = new CornerRadius(12),
                    Padding = new Thickness(17, 13, 16, 15), Child = card }, 13));
            }
            main.Children.Add(new ScrollViewer { Content = actions, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        }

        private void Assign(InstalledPlugin installed, PluginCommand command)
        {
            try { installed.Plan(command.id, File.Exists); }
            catch (Exception ex) { Note(ex.Message); return; }
            var old = Items[selected];
            if (!Confirm("用「" + command.name + "」替换「" + old.Label + "」？" +
                         (old.children == null ? "" : "所有子分区也会被移除。"))) return;
            var action = old.ChangeType("plugin");
            action.target = installed.manifest.id + "/" + command.id;
            if (action.name == "") action.name = command.name;
            RecordEdit();
            Items[selected] = action;
            page = Page.Editor; Changed(); Render();
        }

        private void BindLocal(InstalledPlugin plugin, string key)
        {
            modal = true;
            try {
                var app = PickSceneApp(this);
                if (app == null) return;
                StopPlugin(); plugin.bindings[key] = app; Changed(); Render();
            } finally { modal = false; }
        }

        private bool Review(Plugin plugin, Window editor = null, WorkflowDraft draft = null)
        {
            bool replacing = model.plugins.Any(p => p.manifest.id == plugin.id);
            var text = new StringBuilder(plugin.name + "\n" + plugin.id + " · 修订 " + plugin.revision);
            if (draft != null) {
                if (plugin.LocalOnly) text.Append("\n仅本机 · 项目目录 " + (draft.Project ?? "未设置"));
                foreach (var slot in plugin.Slots)
                    text.Append("\n" + slot + " → " + (draft.Bindings.TryGetValue(slot, out var app) ? app : "尚未绑定"));
            }
            foreach (var command in plugin.commands) {
                text.Append("\n\n" + command.name + "  [" + command.id + "]");
                foreach (var action in command.steps) text.Append("\n   •  " + action.Summary);
            }
            var dialog = Dialog("预览全部步骤");
            if (editor != null) dialog.Owner = editor;
            var main = (StackPanel)dialog.Content;
            main.Children.Add(Body(replacing ? (draft == null ? "将替换插件、停用并清除旧绑定。" : "将停用旧版本并保存当前草稿中的本机绑定。") + "移除的动作会标记为待配置。" :
                "安装后默认停用，请核对所有网址和动作。插件不会自动执行。", 13));
            main.Children.Add(Gap(CodeBox(text.ToString(), true), 14));
            main.Children.Add(Gap(Line(Button(editor == null ? "取消" : "返回编辑", () => dialog.DialogResult = false),
                Gap(Button(replacing ? "确认替换" : "安装插件", () => dialog.DialogResult = true, true), 0, 8)), 16));
            if (dialog.ShowDialog() != true) return false;
            var next = model.Snapshot();
            next.Install(plugin, draft);
            if (draft != null && next.workflowDraft?.manifest.id == plugin.id) next.workflowDraft = null;
            if (Json.Write(next).Length > Settings.MaxBytes) throw new InvalidDataException("设置超过 8 MB，请减少脚本或插件内容。");
            StopPlugin(); history.Reset(); model.Install(plugin, draft); pluginID = plugin.id;
            model.workflowDraft = next.workflowDraft;
            Changed(); Render(); Note("插件已安装。启用后即可绑定分区。");
            return true;
        }

        private Window Dialog(string title) => new Window {
            Owner = this, Title = title, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Width = 628, Height = 552, ResizeMode = ResizeMode.NoResize, FontFamily = Paint.Font,
            Content = new StackPanel { Margin = new Thickness(23) }
        };

        private static TextBox CodeBox(string value, bool readOnly) => new TextBox {
            Text = value, IsReadOnly = readOnly, AcceptsReturn = true, AcceptsTab = true, MaxLength = Plugin.Limit,
            Height = 353, TextWrapping = TextWrapping.Wrap, Padding = new Thickness(12),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, FontFamily = new FontFamily("Consolas, Microsoft YaHei UI")
        };

        private void ImportPlugin()
        {
            modal = true;
            try {
                var picker = new OpenFileDialog { Title = "导入插件", Filter = "OrbitRing 插件|*.json" };
                if (picker.ShowDialog(this) == true) Review(Plugin.Read(picker.FileName));
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "无法安装插件"); }
            finally { modal = false; }
        }

        private void ExportPlugin(Plugin plugin)
        {
            if (plugin.LocalOnly) { Note("含本机步骤或自定义失败策略，无法导出为插件 v1。"); return; }
            modal = true;
            try {
                var picker = new SaveFileDialog { FileName = plugin.id + ".plugin.json", Filter = "OrbitRing 插件|*.json" };
                if (picker.ShowDialog(this) == true) File.WriteAllBytes(picker.FileName, plugin.Export());
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "无法导出插件"); }
            finally { modal = false; }
        }
    }
}
