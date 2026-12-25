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
        private sealed class WorkflowIssue : Exception
        {
            internal readonly int[] Steps;
            internal readonly bool CanRetry;
            internal WorkflowIssue(string message, IEnumerable<int> steps, bool canRetry = false) : base(message)
            {
                Steps = steps.Distinct().ToArray();
                CanRetry = canRetry;
            }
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
            var broken = new List<int>();
            var output = new List<string>();
            var targets = new Dictionary<int, string>();
            workflow = new CancellationTokenSource();
            var token = workflow.Token;
            try {
                if (steps.Count < 1 || steps.Count > 8 || first < 0 || first >= steps.Count)
                    throw new InvalidDataException("动作需要 1–8 步。");
                void Problem(int index, string text) {
                    broken.Add(index);
                    errors.Add("第 " + (index + 1) + " 步 · " + text);
                }
                if (!only.HasValue && steps.Last().kind == "wait") Problem(steps.Count - 1, "最后一步不能等待。");
                for (int i = first; i < first + count; i++) {
                    try {
                        var step = steps[i];
                        foreach (var issue in draft.ProjectProblems(step, temporaryApp, File.Exists, Directory.Exists))
                            Problem(i, issue);
                        if (broken.Contains(i)) continue;
                        var item = draft.TrialStep(i, temporaryApp, File.Exists);
                        string problem = SceneLaunch.CheckDestination(item, terminal);
                        if (problem != null) throw new InvalidDataException(problem);
                        if (step.kind == "projectTerminal") Terminal.StartInfo(terminal, project, IntPtr.Zero);
                        if (step.IsScript) scripts[i] = new WorkflowScript(step, project);
                        targets[i] = "第 " + (i + 1) + " 步 · " + ResolvedTarget(step, item, project);
                        plan.Add(item);
                    } catch (Exception ex) { Problem(i, ex.Message); }
                }
                if (plan.Sum(item => item.Delay) > 5000) Problem(steps.FindLastIndex(s => s.kind == "wait"), "累计等待不能超过 5 秒。");
                if (errors.Count > 0) throw new WorkflowIssue("未执行任何步骤。\n" + string.Join("\n", errors), broken);
                if (checkOnly) return "本机检查通过，未执行任何步骤。" + (scripts.Count != 0 ? "运行脚本仍需确认。" : "") +
                    "\n" + string.Join("\n", targets.OrderBy(pair => pair.Key).Select(pair => pair.Value));
                if (scripts.Count != 0 && !ConfirmScripts(owner, string.Join("\n\n", scripts.OrderBy(p => p.Key)
                    .Select(p => "第 " + (p.Key + 1) + " 步\n" + p.Value.Preview)))) throw new OperationCanceledException();
                int position = first;
                var states = targets.Keys.ToDictionary(i => i, i => "待执行");
                string Summary() => string.Join("\n", Enumerable.Range(first, count)
                    .Select(i => states[i] + "  ·  " + targets[i]));
                try {
                    await PluginFlow.ExecuteAsync(plan, async action => {
                        if (scripts.TryGetValue(position, out var script)) {
                            string result = await script.Run(token);
                            states[position] = "已完成";
                            output.Add("第 " + (position + 1) + " 步 · " + result);
                            return;
                        }
                        if (action.kind == "projectApp") {
                            var argument = "\"" + project.TrimEnd('\\') + (project.EndsWith("\\") && project.Length == 3 ? "\\\\" : "") + "\"";
                            Process.Start(Native.DesktopApp(action.target, argument))?.Dispose();
                        } else if (action.kind == "projectTerminal") {
                            Process.Start(Terminal.StartInfo(terminal, project, IntPtr.Zero))?.Dispose();
                        } else if (action.kind == "projectFolder") {
                            Process.Start(new ProcessStartInfo(project) { UseShellExecute = true })?.Dispose();
                        } else Native.Run(action, IntPtr.Zero, terminal);
                        states[position] = "已发送";
                    }, token, first, index => {
                        position = first + index;
                        if (index > 0 && steps[position - 1].kind == "wait") states[position - 1] = "已完成";
                        states[position] = "执行中";
                        report(Summary());
                    });
                } catch (Exception ex) {
                    bool cancelled = ex is OperationCanceledException;
                    if (states[position] == "执行中") states[position] = cancelled ? "已取消" : "失败";
                    for (int j = position + 1; j < first + count; j++) states[j] = "已跳过";
                    report(Summary());
                    if (cancelled) throw;
                    throw new WorkflowIssue(Summary() + "\n\n" + ex.Message, new[] { position }, true);
                }
                if (steps[position].kind == "wait") states[position] = "已完成";
                return Summary() + "\n" + (only.HasValue ? "单步试运行结束。" : "工作流已完成。") +
                    (output.Count == 0 ? "" : "\n\n" + string.Join("\n", output));
            } finally {
                foreach (var script in scripts.Values) script.Dispose();
                workflow.Dispose(); workflow = null;
            }
        }

        private void TestWorkflow(Window owner, WorkflowDraft draft, int? only = null, bool check = false, Action<int> edit = null)
        {
            if (PluginRunning) { MessageBox.Show(owner, "已有工作流在运行。"); return; }
            var dialog = Dialog(check ? "检查当前动作" : only.HasValue ? "单步试运行" : "运行当前动作");
            dialog.Owner = owner;
            var panel = (StackPanel)dialog.Content;
            var title = Label(draft.Current.name, 16, Paint.Dark, true);
            var output = CodeBox("正在检查本机配置…", true);
            output.Height = 345;
            bool busy = false;
            var close = Button("停止", () => { if (busy) StopPlugin(); else dialog.Close(); });
            var buttons = Line(close);
            panel.Children.Add(title);
            panel.Children.Add(Gap(output, 14));
            panel.Children.Add(Gap(buttons, 12));
            dialog.Closing += (_, e) => { if (busy) { StopPlugin(); e.Cancel = true; } };
            async Task Run(int? step, bool retry = false) {
                if (busy) return;
                busy = true;
                close.Content = "停止";
                buttons.Children.Clear();
                buttons.Children.Add(close);
                string prefix = retry ? "仅重试第 " + (step.Value + 1) + " 步，不继续执行后续步骤。\n\n" : "";
                string progress = "";
                output.Text = prefix + "正在检查本机配置…";
                try {
                    string result = await ExecuteWorkflow(dialog, draft, step, null, check, message => {
                        progress = message;
                        output.Text = prefix + message;
                    });
                    output.Text = prefix + result;
                } catch (OperationCanceledException) {
                    output.Text = prefix + (progress.Length == 0 ? "已取消，未执行任何步骤。" :
                        progress + "\n已停止。已打开的项目和文件更改会保留。");
                } catch (WorkflowIssue issue) {
                    output.Text = prefix + issue.Message;
                    if (issue.CanRetry && !check) {
                        int failed = issue.Steps[0];
                        buttons.Children.Add(Gap(Button("仅重试第 " + (failed + 1) + " 步",
                            async () => await Run(failed, true), true), 0, 8));
                    }
                    if (edit != null && issue.Steps.Length > 0) {
                        int target = issue.Steps[0];
                        if (issue.Steps.Length > 1)
                            buttons.Children.Add(Gap(Choice(issue.Steps.Select(i => "第 " + (i + 1) + " 步"),
                                0, i => target = issue.Steps[i], 100), 0, 10));
                        buttons.Children.Add(Gap(Button("定位问题步骤", () => { dialog.Close(); edit(target); }), 0, 8));
                    }
                } catch (Exception ex) { output.Text = prefix + ex.Message; }
                finally { close.Content = "返回编辑"; busy = false; }
            }
            dialog.ContentRendered += async (_, __) => await Run(only);
            dialog.ShowDialog();
        }
    }
}
