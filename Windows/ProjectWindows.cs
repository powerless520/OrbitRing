using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using State = OrbitRing.ProjectCommand.State;

namespace OrbitRing
{
    internal static partial class Native
    {
        [DllImport("user32.dll")] internal static extern bool IsWindow(IntPtr handle);

        internal sealed class ProjectWindow
        {
            internal IntPtr Handle;
            internal uint Pid;
            internal DateTime Started;
            internal string Title, Path;
            internal int X, Y;
            internal bool Same(ProjectWindow other) => Handle == other.Handle && Pid == other.Pid &&
                Started == other.Started && LocalApp.Comparer.Equals(Path, other.Path);
            internal bool Agrees(ProjectWindow other) => Same(other) && Title == other.Title;
            internal bool Usable => IsWindowEnabled(Handle) && !IsIconic(Handle) && VisibleApp(Handle);
        }

        internal static List<ProjectWindow> ProjectCandidates(string path, bool terminal)
        {
            var host = terminal ? TerminalHost(path) : null;
            var result = new List<ProjectWindow>();
            foreach (var handle in WindowSnapshot()) {
                if (!VisibleApp(handle)) continue;
                string exe = ExecutableFor(handle);
                if (exe == null || (!LocalApp.Comparer.Equals(exe, path) && host?.Invoke(exe) != true)) continue;
                if (GetWindowThreadProcessId(handle, out uint pid) == 0 || !GetWindowRect(handle, out var rect))
                    throw new InvalidOperationException("窗口已变化，请重试。");
                using (var process = Process.GetProcessById((int)pid))
                    result.Add(new ProjectWindow { Handle = handle, Pid = pid, Started = process.StartTime,
                        Title = LayoutCaption(handle), Path = exe, X = rect.Left, Y = rect.Top });
            }
            return result;
        }
    }

    // Explicit picks live only for this process. Never redirect a stale handle to the frontmost window.
    internal static class ProjectWindows
    {
        private sealed class Binding
        {
            internal LayoutWorkspace Link;
            internal string Path;
            internal Native.ProjectWindow Chosen;
            internal List<Native.ProjectWindow> Others;
            internal bool Requested;
        }

        private static readonly Dictionary<string, Binding> bindings = new Dictionary<string, Binding>();
        private static Settings settings;
        private static Func<bool> idle;

        internal static void Start(Settings model, Func<bool> available)
        {
            settings = model;
            idle = available;
            bindings.Clear();
        }

        internal static void Forget(string id)
        {
            foreach (var key in bindings.Keys.Where(k => k.StartsWith(id, StringComparison.Ordinal)).ToList())
                bindings.Remove(key);
        }

        private static string Context(LayoutGroup group, ProjectCommand command)
        {
            var link = group.workspace;
            var keys = link?.reference?.Split('/');
            var plugin = settings.plugins.FirstOrDefault(p => p.enabled && p.manifest.id == keys?[0]);
            int index = plugin?.manifest.commands.FindIndex(c => c.id == keys[1]) ?? -1;
            if (index < 0) throw new InvalidOperationException("请先关联已启用的项目工作区。");
            var draft = new WorkflowDraft(plugin.manifest, plugin);
            draft.Select(index);
            if (!link.Same(LayoutWorkspace.From(draft))) throw new InvalidOperationException("工作区已更改，请重新关联。");
            string path = command.Terminal ? (string.IsNullOrEmpty(settings.terminalPath) ?
                Terminal.Choices().FirstOrDefault() : settings.terminalPath) : link.editor;
            if (path == null || !File.Exists(path)) throw new FileNotFoundException("找不到项目应用，请检查设置。");
            return path;
        }

        internal static void Bind(Window owner, LayoutGroup group, ProjectCommand command)
        {
            var path = Context(group, command);
            var windows = Native.ProjectCandidates(path, command.Terminal);
            if (windows.Count == 0) throw new InvalidOperationException("请先打开要绑定的" + command.Role + "窗口。");
            var panel = new StackPanel { Margin = new Thickness(18) };
            var dialog = new Window { Owner = owner, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                Title = "绑定" + command.Role + " · " + group.name, Content = panel,
                Width = Math.Min(560, SystemParameters.WorkArea.Width), SizeToContent = SizeToContent.Height };
            panel.Children.Add(new TextBlock { Text = group.workspace.directory +
                "\n请选择对应的窗口。仅本次运行有效，标题变化后需重新确认。", TextWrapping = TextWrapping.Wrap });
            var picker = new ComboBox { Margin = new Thickness(0, 12, 0, 12),
                ItemsSource = windows.Select((w, i) => (i+1) + " · (" + w.X + ", " + w.Y + ")  " + w.Title).ToArray() };
            panel.Children.Add(picker);
            var ok = new Button { Content = "确认绑定", Padding = new Thickness(8), IsEnabled = false };
            picker.SelectionChanged += (_, e) => ok.IsEnabled = picker.SelectedIndex >= 0;
            ok.Click += (_, e) => dialog.DialogResult = true;
            panel.Children.Add(ok);
            if (dialog.ShowDialog() != true) return;
            var selected = windows[picker.SelectedIndex];
            var fresh = Native.ProjectCandidates(path, command.Terminal);
            if (string.IsNullOrEmpty(selected.Title) || !fresh.Any(selected.Agrees))
                throw new InvalidOperationException("窗口已变化或没有标题，请重试。");
            string key = group.id + command.Role;
            if (bindings.Any(pair => pair.Key != key && pair.Value.Chosen.Same(selected)))
                throw new InvalidOperationException("该窗口已绑定其他项目或角色，请先解除绑定。");
            bindings[key] = new Binding { Path = path, Link = group.workspace, Chosen = selected,
                Others = fresh.Where(w => !w.Same(selected)).ToList() };
            DesktopTools.Notify("已绑定" + command.Role + " · " + group.name);
        }

        private static State Inspect(ProjectCommand command, string id, out Binding binding)
        {
            if (!bindings.TryGetValue(id + command.Role, out binding)) return State.unbound;
            try {
                var group = DesktopLayouts.Groups.FirstOrDefault(g => g.id == id);
                if (!binding.Link.Same(group?.workspace) || !LocalApp.Comparer.Equals(Context(group, command), binding.Path))
                    return State.uncertain;
                if (binding.Requested) return State.requested;
                var chosen = binding.Chosen;
                var others = binding.Others;
                var fresh = Native.ProjectCandidates(binding.Path, command.Terminal);
                bool alive = Native.IsWindow(chosen.Handle);
                return ProjectCommand.Observed(alive, alive && chosen.Usable && fresh.Any(chosen.Agrees),
                    !alive && fresh.All(w => others.Any(w.Agrees)));
            } catch (Exception) { return State.uncertain; }
        }

        internal static string Hint(string target)
        {
            var command = ProjectCommand.Parse(target, out var id);
            return command?.Hint(Inspect(command, id, out _));
        }

        internal static async System.Threading.Tasks.Task Run(ProjectCommand command, string id)
        {
            if (idle?.Invoke() != true) { DesktopTools.Notify("请等待工作流结束。"); return; }
            var state = Inspect(command, id, out var binding);
            switch (command.Decide(state)) {
                case ProjectCommand.Decision.keep:
                    DesktopTools.Notify(command.Role + "已打开，未重复启动。");
                    return;
                case ProjectCommand.Decision.confirm:
                    DesktopTools.Notify(state == State.closed ? "窗口已关闭，可选择「补开" + command.Role + "」。" :
                        command.Hint(state) + "，请在组合布局中重新绑定窗口。");
                    return;
                case ProjectCommand.Decision.focus:
                    if (!await Native.FocusPanel(binding.Chosen.Handle)) DesktopTools.Notify("未能确认目标窗口已置前。");
                    return;
                case ProjectCommand.Decision.launch:
                    string directory = binding.Link.directory;
                    if (!Directory.Exists(directory) || (!command.Terminal && !WorkflowDraft.SupportsProject(binding.Path))) {
                        DesktopTools.Notify("请检查项目目录和编辑器。"); return;
                    }
                    var info = command.Terminal ? Terminal.StartInfo(binding.Path, directory, IntPtr.Zero) :
                        Native.ProjectEditor(binding.Path, directory);
                    binding.Requested = true;
                    using (Process.Start(info)) { }
                    DesktopTools.Notify("已请求补开" + command.Role + "，请确认后重新绑定。");
                    return;
            }
        }
    }
}
