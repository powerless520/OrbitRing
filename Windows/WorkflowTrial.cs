using System;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void Trial(Window owner, WorkflowDraft draft)
        {
            var dialog = Dialog("逐步试运行");
            dialog.Owner = owner;
            var panel = (StackPanel)dialog.Content;
            int index = 0, completed = 0;
            bool working = false;
            string localApp = null;
            dialog.Closing += (s, e) => { if (working) { StopPlugin(); e.Cancel = true; } };
            Action draw = null;
            draw = () => {
                panel.Children.Clear();
                var steps = draft.Current.steps;
                panel.Children.Add(Label(draft.Current.name + "   ·   已完成 " + completed + " / " + steps.Count, 18, Paint.Dark, true));
                if (index == steps.Count) {
                    panel.Children.Add(Gap(Body("试运行结束。已跳过 " + (index - completed) + " 步，未保存或安装插件。", 14), 20));
                    panel.Children.Add(Gap(Button("返回编辑", () => dialog.Close(), true), 24));
                    return;
                }
                var step = steps[index];
                panel.Children.Add(Gap(Body("每次只执行当前一步，会实际打开目标。已打开的窗口将保留。", 13), 12));
                panel.Children.Add(Gap(Label("第 " + (index + 1) + " 步   ·   " +
                    (step.kind == "wait" ? "等待" : Sector.Titles[step.kind]), 15, Paint.Accent, true), 22));
                var detail = CodeBox(step.Summary + (localApp == null ? "" : "\n\n" + localApp), true);
                detail.Height = 184;
                panel.Children.Add(Gap(detail, 10));
                var pick = Button("为本次试运行选择应用", () => {
                    var picker = new OpenFileDialog { Filter = "本机应用|*.exe", Title = "仅用于当前步骤" };
                    if (picker.ShowDialog(dialog) == true) { localApp = picker.FileName; draw(); }
                });
                if (step.kind == "application") panel.Children.Add(Gap(pick, 12));
                var note = Body("本次选择不会保存。", 12);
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
                    workflow = new CancellationTokenSource();
                    try {
                        note.Text = "正在执行…";
                        var item = draft.TrialStep(index, localApp, File.Exists);
                        await PluginFlow.Execute(new[] { item }, s => Native.Run(s, IntPtr.Zero), workflow.Token);
                        completed++; index++; localApp = null;
                        draw();
                    } catch (OperationCanceledException) { note.Text = "已停止，可重试或返回编辑。"; }
                    catch (Exception ex) { note.Text = ex.InnerException?.Message ?? ex.Message; }
                    finally {
                        working = false; workflow.Dispose(); workflow = null;
                        stop.Visibility = Visibility.Collapsed;
                        run.IsEnabled = back.IsEnabled = skip.IsEnabled = pick.IsEnabled = true;
                    }
                }, true);
                run.IsEnabled = step.kind != "application" || localApp != null;
                panel.Children.Add(Gap(Line(back, Gap(skip, 0, 9), Gap(run, 0, 9), Gap(stop, 0, 9)), 14));
            };
            draw();
            dialog.ShowDialog();
        }
    }
}
