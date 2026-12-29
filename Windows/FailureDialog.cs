using System;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private static FrameworkElement FailurePicker(PluginStep step, int index, Action changed = null)
        {
            if (step.kind == "wait") return FixedLabel("等待完成后继续", 128, 12, Paint.Muted);
            var labels = new[] { "失败时停止", "失败时继续", "失败时询问" }
                .Concat(Enumerable.Range(1, 5).Select(n => "自动重试 " + n + " 次"));
            int selectedMode = step.failure == FailureMode.Retry ? 2 + step.retries : (int)step.failure;
            var picker = Choice(labels, selectedMode, i => {
                step.failure = i < 3 ? (FailureMode)i : FailureMode.Retry;
                step.retries = i < 3 ? 0 : i - 2;
                changed?.Invoke();
            }, 128);
            picker.IsEnabled = !step.disabled;
            picker.ToolTip = "仅处理运行时错误。自动重试次数用尽后询问，重试可能重复产生修改。";
            AutomationProperties.SetName(picker, "第 " + (index + 1) + " 步失败处理");
            return picker;
        }

        private static string FailurePreview(PluginStep step) => step.FailureLabel +
            (step.failure == FailureMode.Retry ? "（首次执行之外，可能重复产生修改）" : "");

        internal static Window FailureWindow(Window owner, StepFailure error, bool scene, Action<FailureChoice> choose)
        {
            var area = SystemParameters.WorkArea;
            var label = scene ? "场景" : "工作流";
            var root = new StackPanel { Margin = new Thickness(24, 20, 24, 22) };
            var dialog = new Window {
                Title = "OrbitRing · " + label + (error.CanChoose ? "已暂停" : "已停止"),
                FontFamily = Paint.Font, Background = Paint.White,
                Width = Math.Min(540, area.Width - 16), MaxHeight = area.Height - 24,
                SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Content = new ScrollViewer { Background = Paint.White, Content = root, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
            };
            if (owner.IsVisible && owner.WindowState != WindowState.Minimized) {
                dialog.Owner = owner;
                dialog.WindowStartupLocation = WindowStartupLocation.CenterOwner;
            }
            var heading = Line(Label("第 " + error.Number + " 步执行失败", 21, Paint.Dark, true),
                Gap(Label(label + (error.CanChoose ? "已暂停" : "已停止"), 13, Paint.Ink("#A14027"), true), 0, 14));
            root.Children.Add(heading);
            var info = new StackPanel();
            void Field(string key, string value, bool first = false)
            {
                var field = new DockPanel();
                DockItem(field, FixedLabel(key, 80, 13, Paint.Muted), Dock.Left);
                var text = Body(value, 14);
                text.Foreground = Paint.Dark;
                field.Children.Add(text);
                info.Children.Add(Gap(field, first ? 0 : 9));
            }
            Field(error.Script ? "脚本名称" : "执行目标", error.Name, true);
            Field("失败原因", error.Reason);
            Field("本次耗时", (error.Milliseconds / 1000.0).ToString("0.00") + " 秒" +
                (error.ExitCode.HasValue ? "    ·    退出码 " + error.ExitCode.Value : "") +
                (error.Attempt > 1 ? "    ·    第 " + error.Attempt + " 次尝试" : ""));
            root.Children.Add(Gap(Card(info, "#FFF5EC"), 15));
            var raw = CodeBox(error.Details, true);
            raw.Height = Math.Min(190, area.Height * .26);
            var details = new Expander { Header = "查看详细错误信息", Foreground = Paint.Muted,
                FontSize = 13, Content = Gap(raw, 10) };
            root.Children.Add(Gap(details, 14));
            root.Children.Add(Gap(Body(error.CanChoose
                ? "重新执行只会重试当前步骤。已完成的修改不会撤销，请确认可以重复执行。"
                : "后续步骤未启动。已发出的请求和已完成的修改会保留。"), 14));
            var actions = Line();
            actions.HorizontalAlignment = HorizontalAlignment.Right;
            Button Option(string text, FailureChoice action, bool primary = false)
            {
                var button = Button(text, () => { choose(action); dialog.Close(); }, primary);
                actions.Children.Add(Gap(button, 0, 9));
                return button;
            }
            if (error.CanChoose) {
                Option("重新执行", FailureChoice.Retry, true);
                Option("跳过并继续", FailureChoice.Skip);
            }
            var stop = Option(error.CanChoose ? "终止" + label : "关闭", FailureChoice.Stop, !error.CanChoose);
            stop.IsCancel = true;
            root.Children.Add(Gap(actions, 18));
            return dialog;
        }

        private FailureChoice PromptFailure(Window owner, StepFailure error, bool scene, CancellationToken token)
        {
            if (Exiting || token.IsCancellationRequested) return FailureChoice.Stop;
            var choice = FailureChoice.Stop;
            var dialog = FailureWindow(owner, error, scene, value => choice = value);
            bool previous = modal;
            modal = true;
            try {
                using (token.Register(() => dialog.Dispatcher.BeginInvoke(new Action(() => {
                    if (dialog.IsVisible) dialog.Close();
                })))) dialog.ShowDialog();
            } finally { modal = previous; }
            return choice;
        }
    }
}
