using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace OrbitRing
{
    internal static partial class Native
    {
        private static int readingSelection;

        // A slow accessibility provider must never block the gesture thread or queue more reads.
        internal static Task<string> ReadSelection(IntPtr front)
        {
            if (GetWindowThreadProcessId(front, out var pid) == 0) return null;
            using (var self = System.Diagnostics.Process.GetCurrentProcess())
                if (pid == self.Id) return null;
            if (Interlocked.CompareExchange(ref readingSelection, 1, 0) != 0) return null;
            return Task.Run(() => {
                try {
                    if (GetForegroundWindow() != front) return null;
                    var focus = AutomationElement.FocusedElement;
                    if (focus == null || focus.Current.ProcessId != pid ||
                        !Equals(focus.GetCurrentPropertyValue(AutomationElement.IsPasswordProperty, true), false) ||
                        !focus.TryGetCurrentPattern(TextPattern.Pattern, out var pattern)) return null;
                    var ranges = ((TextPattern)pattern).GetSelection();
                    if (ranges.Length != 1) return null;
                    string text = ranges[0].GetText(TextOperations.MaxBytes + 1);
                    TextOperations.Validate(text);
                    return GetForegroundWindow() == front && Automation.Compare(focus, AutomationElement.FocusedElement)
                        ? text : null;
                } catch (Exception) { return null; }
                finally { Interlocked.Exchange(ref readingSelection, 0); }
            });
        }
    }

    internal static partial class DesktopTools
    {
        private static readonly string[] TextIcons = { "globe", "magnifyingglass", "text.up", "text.down", "json", "clock" };
        internal static List<Sector> TextWheel() => TextOperations.Titles.Select((name, i) =>
            new Sector("utility", name, "text:" + i) { symbol = TextIcons[i] }).ToList();

        internal static void TextPanel(string source = "", TextOperation initial = TextOperation.Json)
        {
            var window = Panel("划词工具", 660, 568);
            var root = new DockPanel { Margin = new Thickness(20) };
            window.Content = root;
            var top = new StackPanel();
            DockPanel.SetDock(top, Dock.Top); root.Children.Add(top);
            var actions = new WrapPanel();
            top.Children.Add(actions);
            var input = new TextBox { Text = source, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
                Padding = new Thickness(9), Height = 126, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(3, 12, 3, 8) };
            top.Children.Add(input);
            var options = new ComboBox { Width = 120, Margin = new Thickness(3), Padding = new Thickness(5) };
            var bar = new WrapPanel();
            top.Children.Add(bar);
            bar.Children.Add(options);
            var hint = new TextBlock { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(4, 8, 4, 10) };
            top.Children.Add(hint);
            var result = new TextBox { IsReadOnly = true, TextWrapping = TextWrapping.Wrap, Padding = new Thickness(9),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(3) };
            root.Children.Add(result);
            TextOperation operation = initial;
            var choices = new int[TextOperations.Titles.Length];
            string[] samples = { "Hello, OrbitRing!", "SwiftUI keyboard shortcuts", "OrbitRing on Windows", "OrbitRing on Windows",
                "{\"project\":\"OrbitRing\",\"enabled\":true,\"actions\":[\"Search\",\"Translate\"]}", "1700000000" };
            bar.Children.Add(Btn("使用示例", () => input.Text = samples[(int)operation]));
            bar.Children.Add(Btn("清空", input.Clear));
            bool External() => operation == TextOperation.Translate || operation == TextOperation.Search;
            var copy = Btn("复制结果", () => Clipboard.SetText(result.Text));
            var open = Btn("确认并打开网页…", () => {
                string url = TextOperations.Link(input.Text, operation, choices[(int)operation]);
                if (MessageBox.Show(window, "将把输入框中的原文发送给 " + new Uri(url).Host +
                    "，并可能保留在浏览记录中。继续吗？", "确认打开网页", MessageBoxButton.OKCancel,
                    MessageBoxImage.Question, MessageBoxResult.Cancel) == MessageBoxResult.OK) Open(url);
            });
            bar.Children.Add(copy); bar.Children.Add(open);
            void Update()
            {
                copy.IsEnabled = open.IsEnabled = false;
                result.Clear();
                hint.Foreground = Paint.Muted;
                try {
                    int choice = choices[(int)operation];
                    if (External()) {
                        result.Text = TextOperations.Link(input.Text, operation, choice);
                        hint.Text = "目标地址预览 · 仅在确认后把原文发送给 " + new Uri(result.Text).Host + "，请勿提交敏感信息。";
                        open.IsEnabled = true;
                    } else {
                        result.Text = TextOperations.Convert(input.Text, operation, choice);
                        hint.Text = "本地转换 · 仅在点击复制时写入剪贴板";
                        copy.IsEnabled = true;
                    }
                } catch (Exception ex) { hint.Text = ex.Message; hint.Foreground = Brushes.DarkOrange; }
            }
            void Select(TextOperation next)
            {
                operation = next;
                for (int i = 0; i < actions.Children.Count; ++i)
                    ((Button)actions.Children[i]).Background = i == (int)next ? Paint.Ink("#DDD9FF") : Paint.White;
                string[] values = null;
                switch (next) {
                    case TextOperation.Translate: values = new[] { "简体中文", "英语", "日语", "韩语", "法语" }; break;
                    case TextOperation.Search: values = new[] { "Google", "Bing", "百度" }; break;
                    case TextOperation.Json: values = new[] { "格式化", "压缩" }; break;
                    case TextOperation.Timestamp: values = new[] { "自动", "秒", "毫秒" }; break;
                }
                options.ItemsSource = values;
                options.Visibility = values == null ? Visibility.Collapsed : Visibility.Visible;
                options.SelectedIndex = choices[(int)next];
                open.Visibility = External() ? Visibility.Visible : Visibility.Collapsed;
                copy.Visibility = External() ? Visibility.Collapsed : Visibility.Visible;
                Update();
            }
            for (int i = 0; i < TextOperations.Titles.Length; ++i) {
                var op = (TextOperation)i;
                actions.Children.Add(Btn(TextOperations.Titles[i], () => Select(op)));
            }
            options.SelectionChanged += (s, e) => {
                if (options.SelectedIndex < 0) return;
                choices[(int)operation] = options.SelectedIndex; Update();
            };
            input.TextChanged += (s, e) => Update();
            Select(initial);
            ShowPanel(window);
            input.Focus();
        }
    }
}
