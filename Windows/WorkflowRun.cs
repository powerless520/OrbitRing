using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private static void CheckProject(PluginStep step, PluginOperation op, string project, string terminal)
        {
            if (!step.UsesProject) return;
            if (string.IsNullOrEmpty(project) || !Directory.Exists(project))
                throw new DirectoryNotFoundException("请选择有效的项目目录。");
            if (step.kind == "projectTerminal") Terminal.StartInfo(terminal, project, IntPtr.Zero);
            if (step.kind == "projectApp" && !WorkflowDraft.SupportsProject(op.Target))
                throw new InvalidDataException("打开项目仅支持 VS Code 或 Cursor，请更换应用或改用仅启动。");
        }

        private static string ResolvedTarget(PluginStep step, PluginOperation operation, string project)
        {
            if (step.IsScript) return step.Summary + " · " + (project ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
            if (step.IsApp) return operation.Target + (step.UsesProject ? " → " + project : "");
            if (step.UsesProject) return WorkflowTitle(step.kind) + " · " + project;
            if (step.kind == "folder" || step.kind == "terminal") return WorkflowTitle(step.kind) + " · " + Native.Expand(step.value);
            if (step.kind == "browser") return Native.SystemBrowser();
            return step.Summary;
        }

        private bool ConfirmScripts(Window owner, string preview)
        {
            var dialog = Dialog("确认本次脚本执行");
            dialog.Owner = owner.IsVisible ? owner : null;
            var panel = (StackPanel)dialog.Content;
            panel.Children.Add(Body("脚本将使用当前用户的文件与网络权限。请核对全部内容，取消不会运行任何步骤。每个脚本限时 30 秒。", 13));
            var code = CodeBox(WorkflowScript.Interpreter + "\n\n" + preview, true);
            code.MaxLength = 0;
            panel.Children.Add(Gap(code, 12));
            panel.Children.Add(Gap(Line(Button("取消", () => dialog.DialogResult = false),
                Gap(Button("确认本次运行", () => dialog.DialogResult = true, true), 0, 9)), 15));
            return dialog.ShowDialog() == true;
        }

        private async Task<string> ExecuteWorkflow(Window owner, WorkflowDraft draft, int? only,
            string temporaryApp, bool checkOnly, Action<string> report)
        {
            if (PluginRunning) throw new InvalidOperationException("已有工作流在运行。");
            var steps = draft.Current.steps;
            int first = only ?? 0, count = only.HasValue ? 1 : steps.Count;
            var plan = new List<PluginOperation>();
            var scripts = new Dictionary<int, WorkflowScript>();
            var errors = new List<string>();
            var terminal = model.terminalPath;
            var project = draft.Project;
            var log = new List<string>();
            var targets = new Dictionary<int, string>();
            workflow = new CancellationTokenSource();
            var token = workflow.Token;
            try {
                if (!only.HasValue && (steps.Count < 1 || steps.Count > 8 || steps.Last().kind == "wait"))
                    throw new InvalidDataException("动作需要 1–8 步，最后一步不能等待。");
                for (int i = first; i < first + count; i++) {
                    try {
                        var item = draft.TrialStep(i, temporaryApp, File.Exists);
                        var step = steps[i];
                        string problem = SceneLaunch.CheckDestination(item, terminal);
                        if (problem != null) throw new InvalidDataException(problem);
                        CheckProject(step, item, project, terminal);
                        if (step.IsScript) scripts[i] = new WorkflowScript(step, project);
                        targets[i] = "第 " + (i + 1) + " 步 · " + ResolvedTarget(step, item, project);
                        plan.Add(item);
                    } catch (Exception ex) { errors.Add("第 " + (i + 1) + " 步 · " + ex.Message); }
                }
                if (plan.Sum(item => item.Delay) > 5000) errors.Add("累计等待不能超过 5 秒。");
                if (errors.Count > 0) throw new InvalidDataException("未执行任何步骤。\n" + string.Join("\n", errors));
                if (checkOnly) return "本机检查通过，未执行任何步骤。" + (scripts.Count != 0 ? "运行脚本仍需确认。" : "") +
                    "\n" + string.Join("\n", targets.OrderBy(pair => pair.Key).Select(pair => pair.Value));
                if (scripts.Count != 0 && !ConfirmScripts(owner, string.Join("\n\n", scripts.OrderBy(p => p.Key)
                    .Select(p => "第 " + (p.Key + 1) + " 步\n" + p.Value.Preview)))) throw new OperationCanceledException();
                int position = first;
                await PluginFlow.ExecuteAsync(plan, async action => {
                    if (scripts.TryGetValue(position, out var script)) {
                        log.Add(targets[position] + " · 已完成\n" + await script.Run(token));
                        return;
                    } else if (action.kind == "projectApp") {
                        var argument = "\"" + project.TrimEnd('\\') + (project.EndsWith("\\") && project.Length == 3 ? "\\\\" : "") + "\"";
                        Process.Start(new ProcessStartInfo(action.target, argument) { UseShellExecute = false })?.Dispose();
                    } else if (action.kind == "projectTerminal") {
                        Process.Start(Terminal.StartInfo(terminal, project, IntPtr.Zero))?.Dispose();
                    } else if (action.kind == "projectFolder") {
                        Process.Start(new ProcessStartInfo(project) { UseShellExecute = true })?.Dispose();
                    } else Native.Run(action, IntPtr.Zero, terminal);
                    log.Add(targets[position] + " · 已发送");
                }, token, first, index => {
                    position = first + index;
                    if (index > 0 && steps[position - 1].kind == "wait") log.Add("第 " + position + " 步 · 等待完成");
                    report("执行中 · " + targets[position]);
                });
                if (steps[position].kind == "wait") log.Add(targets[position] + " · 等待完成");
                return string.Join("\n", log) + "\n" + (only.HasValue ? "单步试运行结束。" : "工作流已完成。");
            } finally {
                foreach (var script in scripts.Values) script.Dispose();
                workflow.Dispose(); workflow = null;
            }
        }

        private void TestWorkflow(Window owner, WorkflowDraft draft, int? only = null, bool check = false)
        {
            if (PluginRunning) { MessageBox.Show(owner, "已有工作流在运行。"); return; }
            var dialog = Dialog(check ? "检查当前动作" : only.HasValue ? "单步试运行" : "运行当前动作");
            dialog.Owner = owner;
            var panel = (StackPanel)dialog.Content;
            var title = Label(draft.Current.name, 16, Paint.Dark, true);
            var output = CodeBox("正在检查本机配置…", true);
            output.Height = 345;
            bool busy = true;
            var close = Button("停止", () => { if (busy) StopPlugin(); else dialog.Close(); });
            panel.Children.Add(title);
            panel.Children.Add(Gap(output, 14));
            panel.Children.Add(Gap(close, 12));
            dialog.Closing += (_, e) => { if (busy) { StopPlugin(); e.Cancel = true; } };
            dialog.ContentRendered += async (_, __) => {
                try {
                    output.Text = await ExecuteWorkflow(dialog, draft, only, null, check, message => output.Text = message);
                } catch (OperationCanceledException) { output.Text = "已取消后续步骤。已打开的项目和文件更改会保留。"; }
                catch (Exception ex) { output.Text = ex.Message + (check || only.HasValue ? "" : "\n后续步骤未执行。"); }
                finally { close.Content = "返回编辑"; busy = false; }
            };
            dialog.ShowDialog();
        }
    }
}
