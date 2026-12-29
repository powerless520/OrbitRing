using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void Trial(Window owner, WorkflowDraft draft, int start = 0)
        {
            var dialog = Dialog("逐步试运行");
            dialog.Owner = owner;
            var panel = (StackPanel)dialog.Content;
            int index = start, completed = 0;
            bool working = false;
            string localApp = null;
            dialog.Closing += (s, e) => { if (working) { StopPlugin(); e.Cancel = true; } };
            Action draw = null;
            draw = () => {
                panel.Children.Clear();
                var steps = draft.Current.steps;
                while (index < steps.Count && steps[index].disabled) index++;
                panel.Children.Add(Label(draft.Current.name + "   ·   已完成 " + completed + " / " + steps.Count, 18, Paint.Dark, true));
                if (index == steps.Count) {
                    panel.Children.Add(Gap(Body("试运行结束。已跳过 " + (index - completed) + " 步，未保存或安装插件。", 14), 20));
                    panel.Children.Add(Gap(Button("返回编辑", () => dialog.Close(), true), 24));
                    return;
                }
                var step = steps[index];
                panel.Children.Add(Gap(Body("每次只执行当前一步，会实际打开目标。已打开的窗口将保留。", 13), 12));
                panel.Children.Add(Gap(Label("第 " + (index + 1) + " 步   ·   " +
                    WorkflowTitle(step.kind), 15, Paint.Accent, true), 22));
                string target = localApp ?? (step.IsApp && draft.Bindings.TryGetValue(step.value, out var app) ? app : null);
                var detail = CodeBox(step.Summary + (target == null ? "" : "\n\n" + target) +
                    (step.UsesProject ? "\n" + draft.Project : ""), true);
                detail.Height = 184;
                panel.Children.Add(Gap(detail, 10));
                var pick = Button("为本次试运行选择应用", () => {
                    var path = PickSceneApp(dialog);
                    if (path != null) { localApp = path; draw(); }
                });
                if (step.IsApp) panel.Children.Add(Gap(pick, 12));
                var note = Body("临时更换仅用于当前步骤，不修改草稿。", 12);
                panel.Children.Add(Gap(note, 12));
                var back = Button("返回编辑", () => dialog.Close());
                var skip = Button("跳过", () => { index++; localApp = null; draw(); });
                var stop = Button("停止", StopPlugin);
                stop.Visibility = Visibility.Collapsed;
                Button run = null;
                run = Button("运行第 " + (index + 1) + " 步", async () => {
                    if (working || PluginRunning) { note.Text = "有工作流正在执行，请稍后再试。"; return; }
                    working = true;
                    run.IsEnabled = back.IsEnabled = skip.IsEnabled = pick.IsEnabled = false;
                    stop.Visibility = Visibility.Visible;
                    try {
                        string result = await ExecuteWorkflow(dialog, draft, index, localApp, false, progress => note.Text = progress);
                        if (step.IsScript) MessageBox.Show(dialog, result, "试运行结果");
                        completed++; index++; localApp = null;
                        draw();
                    } catch (OperationCanceledException) { note.Text = "已停止，可重试或返回编辑。"; }
                    catch (Exception ex) { note.Text = ex.Message; }
                    finally {
                        working = false;
                        stop.Visibility = Visibility.Collapsed;
                        run.IsEnabled = back.IsEnabled = skip.IsEnabled = pick.IsEnabled = true;
                    }
                }, true);
                run.IsEnabled = !step.IsApp || target != null;
                panel.Children.Add(Gap(Line(back, Gap(skip, 0, 9), Gap(run, 0, 9), Gap(stop, 0, 9)), 14));
            };
            draw();
            dialog.ShowDialog();
        }
    }
}
