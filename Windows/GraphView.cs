using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void EditGraph(Window owner, List<PluginStep> steps)
        {
            var draft = Json.Read<List<PluginStep>>(Json.Write(steps), Settings.MaxBytes);
            var dialog = FormWindow(owner, "流程图 · 条件与输出", out var panel, 914);
            dialog.Height = Math.Min(690, SystemParameters.WorkArea.Height - 16);
            panel.Children.Add(Label("按步骤连接任务", 20, Paint.Dark, true));
            panel.Children.Add(Gap(Body("为每个任务选一个上游步骤。多个任务可以引用同一结果。上游停用或未执行时，下游自动跳过。要走失败分支，请先把上游设为「失败时继续」或询问后跳过。", 13), 8));
            panel.Children.Add(Gap(Body("只传递脚本标准输出的前 4096 个字符。下游脚本从 ORBIT_INPUT 环境变量读取，请勿直接作为命令执行。"), 4));
            var canvas = new Canvas { Height = Math.Max(206, draft.Count * 92 + 14), Width = 816, HorizontalAlignment = HorizontalAlignment.Left };
            panel.Children.Add(Gap(new ScrollViewer { Content = canvas, Height = Math.Min(400, draft.Count * 92 + 28),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto }, 12));
            string Name(int i) {
                var step = draft[i];
                if (step.kind == LocalScript.Reference) return model.scripts.Find(s => s.id == step.value)?.name ?? "待选脚本";
                if (step.IsScript) return step.kind == "scriptFile" ? Path.GetFileName(step.value) : "内联脚本";
                return step.Summary;
            }
            void Draw()
            {
                canvas.Children.Clear();
                for (int i = 0; i < draft.Count; i++) {
                    int index = i;
                    var step = draft[i];
                    int prev = step.after == null ? -1 : draft.FindIndex(s => s.node == step.after);
                    bool broken = step.after != null && (prev < 0 || prev >= i || draft[prev].kind == "wait");
                    if (prev >= 0 && prev < i) {
                        int x = 8 + prev % 6 * 9;
                        int y = prev * 92 + 43, end = i * 92 + 43;
                        var wire = new System.Windows.Shapes.Polyline { Stroke = Paint.Accent, StrokeThickness = 1.7,
                            Points = new PointCollection { new Point(72,y), new Point(x,y), new Point(x,end),
                                new Point(68,end), new Point(62,end-4), new Point(68,end), new Point(62,end+4) } };
                        canvas.Children.Add(wire);
                    }
                    var candidates = Enumerable.Range(0, i).Where(n => draft[n].kind != "wait").ToList();
                    var pick = Choice(new[] { broken ? "上游失效" : "无条件" }.Concat(candidates.Select(n => "第 " + (n+1) + " 步")),
                        candidates.IndexOf(prev) + 1, n => {
                            var source = n == 0 ? null : draft[candidates[n-1]];
                            if (source != null && source.node == null) source.node = Guid.NewGuid().ToString();
                            step.after = source?.node;
                            step.match = null; step.passOutput = false;
                            step.condition = source == null ? StepCondition.Completed : StepCondition.Succeeded;
                            Draw();
                        }, 112);
                    pick.IsEnabled = step.kind != "wait" && candidates.Count > 0;
                    var controls = Line(FixedLabel((i+1).ToString("00") + "  " + Name(index), 210, 13, Paint.Dark, true), pick);
                    var body = new StackPanel();
                    body.Children.Add(controls);
                    if (broken) controls.Children.Add(Gap(Button("解除连接", () => {
                        step.after = step.match = null; step.passOutput = false; step.condition = 0; Draw();
                    }), 0, 8));
                    else if (prev >= 0) {
                        bool output = draft[prev].ScriptAction;
                        var options = StepGraph.Labels.Take(output ? 6 : 3);
                        controls.Children.Add(Gap(Choice(options, (int)step.condition, n => {
                            step.condition = (StepCondition)n; step.match = null; Draw();
                        }, 117), 0, 8));
                        if (step.condition == StepCondition.Contains || step.condition == StepCondition.EqualsText)
                            controls.Children.Add(Gap(Input(step.match ?? "", text => step.match = text, 140), 0, 7));
                        if (output && step.ScriptAction) {
                            var pass = new CheckBox { Content = "传递输出", IsChecked = step.passOutput, VerticalAlignment = VerticalAlignment.Center };
                            pass.Click += (_, __) => step.passOutput = pass.IsChecked == true;
                            controls.Children.Add(Gap(pass, 0, 8));
                        }
                    }
                    string note = step.disabled ? "已停用" : broken ? "请修复上游或解除连接" : prev < 0 ?
                        (step.kind == "wait" ? "等待并分组" : "按原执行模式运行") :
                        draft[prev].disabled ? "上游停用，将跳过" : "依赖  " + (prev+1) + "  →  " + (index+1) + "     ·     " + Name(prev);
                    body.Children.Add(Gap(FixedLabel(note, 690, 12, Paint.Muted), 4));
                    var card = Card(body, prev < 0 ? "#F5F5FA" : "#EFEDFF", 11);
                    card.Width = 738;
                    Canvas.SetLeft(card, 72); Canvas.SetTop(card, i * 92 + 5);
                    canvas.Children.Add(card);
                }
            }
            Draw();
            panel.Children.Add(Gap(Line(Button("取消", () => dialog.Close()), Gap(Button("应用流程", () => {
                foreach (var item in draft)
                    if (item.node != null && !draft.Any(s => s.after == item.node)) item.node = null;
                try { StepGraph.Validate(draft); }
                catch (InvalidDataException ex) { MessageBox.Show(dialog, ex.Message); return; }
                steps.Clear(); steps.AddRange(draft); dialog.Close();
            }, true), 0, 8)), 12));
            dialog.ShowDialog();
        }
    }
}
