using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal sealed partial class Program
    {
        private ProjectWheelSelection projectWheel;

        private void UpdateProjectMenu(Forms.ToolStripMenuItem menu)
        {
            menu.DropDownItems.Clear();
            var selected = projectWheel.Selected;
            var options = ProjectWheel.Choices(settings.plugins).ToList();
            bool valid = selected != null && selected.Current(settings);
            menu.Text = "项目轮盘" + (selected == null ? "" : " · " + (valid ? selected.Name : "请重新选择"));
            var normal = new Forms.ToolStripMenuItem("使用原轮盘") { Checked = selected == null };
            normal.Click += (_, e) => projectWheel.Select(null);
            menu.DropDownItems.Add(normal);
            menu.DropDownItems.Add(new Forms.ToolStripSeparator());
            foreach (var option in options) {
                string label = options.Count(o => o.Name == option.Name) > 1 ?
                    option.Command + " · " + option.Link.directory : option.Name;
                var item = new Forms.ToolStripMenuItem(label.Replace("&", "&&")) {
                    Checked = valid && option.Link.Same(selected.Link), ToolTipText = option.Link.directory + "\n" + option.Command
                };
                item.Click += (_, e) => projectWheel.Select(option);
                menu.DropDownItems.Add(item);
            }
            if (options.Count == 0) menu.DropDownItems.Add("请创建并启用项目工作区").Enabled = false;
            menu.DropDownItems.Add(new Forms.ToolStripSeparator());
            menu.DropDownItems.Add("设置当前项目文档…", null, (_, e) =>
                Dispatcher.BeginInvoke(new Action(() => EditDocument(selected)))).Enabled = valid;
            menu.DropDownItems.Add("管理项目工作区…", null, (_, e) => { ShowEditor(); studio.ShowPlugins(); });
        }

        private void EditDocument(ProjectWheel project)
        {
            if (project == null || !project.Current(settings)) return;
            var body = new StackPanel { Margin = new Thickness(18) };
            var dialog = new Window { Title = "项目文档 · " + project.Name, Content = body,
                WindowStartupLocation = WindowStartupLocation.CenterScreen, SizeToContent = SizeToContent.Height,
                Width = Math.Min(530, SystemParameters.WorkArea.Width) };
            body.Children.Add(new TextBlock { Text = project.Link.directory +
                "\n地址仅存本机。清空后，文档方向保留为「待配置」。", TextWrapping = TextWrapping.Wrap });
            var field = new TextBox { Text = projectWheel.Address(project), Padding = new Thickness(7),
                Margin = new Thickness(0, 12, 0, 12) };
            body.Children.Add(field);
            var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            buttons.Children.Add(new Button { Content = "取消", IsCancel = true, Padding = new Thickness(12, 5, 12, 5) });
            var ok = new Button { Content = "保存", IsDefault = true, Padding = new Thickness(12, 5, 12, 5),
                Margin = new Thickness(8, 0, 0, 0) };
            ok.Click += (_, e) => DesktopTools.Guard(() => {
                projectWheel.Save(project, field.Text);
                dialog.DialogResult = true;
            });
            buttons.Children.Add(ok);
            body.Children.Add(buttons);
            dialog.Loaded += (_, e) => field.Focus();
            dialog.ShowDialog();
        }

        private void DispatchProject(ProjectWheelSelection.Press shot, Sector item, IntPtr original)
        {
            Dispatcher.BeginInvoke(new Action(async () => {
                try {
                    var action = shot.Profile.actions.FirstOrDefault(s => s.id == item.id);
                    if (action == null || action.kind == "unassigned") return;
                    string path = settings.rules.Count == 0 ? null : Native.ExecutableFor(original);
                    if (studio.Busy || studio.PluginRunning || Native.GetForegroundWindow() != original ||
                        !projectWheel.Valid(shot, settings, path)) {
                        DesktopTools.Notify("项目、前台窗口或运行状态已变化，请重新选择项目。");
                        return;
                    }
                    if (action.kind == "plugin") {
                        studio.RunPlugin(action.target, original);
                        return;
                    }
                    bool ready;
                    if (action.kind == "application") {
                        if (!WorkflowDraft.SupportsProject(action.target) || !File.Exists(action.target) ||
                            !Directory.Exists(shot.Project.Link.directory)) {
                            DesktopTools.Notify("请检查项目目录和编辑器。");
                            return;
                        }
                        ready = await Native.Launch(Native.ProjectEditor(action.target, shot.Project.Link.directory), CancellationToken.None);
                    } else {
                        ready = await Native.Run(action, original, shot.Terminal);
                    }
                    if (!ready) DesktopTools.Notify("已请求打开「" + action.Label + "」，未确认窗口切到前台。");
                } catch (Exception ex) { DesktopTools.Notify(ex.Message); }
            }));
        }
    }
}
