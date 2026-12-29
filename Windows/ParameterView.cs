using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private Window FormWindow(Window owner, string title, out StackPanel panel, int width = 660)
        {
            var dialog = Dialog(title);
            dialog.Owner = owner.IsVisible ? owner : null;
            if (dialog.Owner == null) dialog.WindowStartupLocation = WindowStartupLocation.CenterScreen;
            dialog.Width = Math.Min(width, SystemParameters.WorkArea.Width - 16);
            dialog.Height = Math.Min(595, SystemParameters.WorkArea.Height - 16);
            panel = new StackPanel { Margin = new Thickness(19) };
            var scroll = Scroll(panel);
            scroll.Background = Paint.White;
            dialog.Content = scroll;
            return dialog;
        }

        private static string ChooseDirectory()
        {
            using (var picker = new System.Windows.Forms.FolderBrowserDialog())
                return picker.ShowDialog() == System.Windows.Forms.DialogResult.OK ? picker.SelectedPath : null;
        }

        private FrameworkElement ScriptControls(Window owner, ScriptOptions options, Func<bool> external, Action update)
        {
            var interpreter = Button("解释器", () => {
                var dialog = FormWindow(owner, "Python 3 解释器", out var panel);
                dialog.Height = 324;
                panel.Children.Add(Body("可选择已安装的 Python 3 或虚拟环境的 python.exe。更改只对当前脚本生效。"));
                var path = Input(options.interpreter ?? "", _ => {}, 465);
                panel.Children.Add(Gap(Line(path, Gap(Button("浏览", () => {
                    var picker = new OpenFileDialog { Filter = "Python 解释器|python*.exe" };
                    if (picker.ShowDialog(dialog) == true) path.Text = picker.FileName;
                }), 0, 7)), 12));
                panel.Children.Add(Gap(Body("留空自动检测。检测到的解释器"), 12));
                var candidates = ScriptOptions.Candidates().Where(File.Exists).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                panel.Children.Add(Gap(Choice(new[] { "自动检测" }.Concat(candidates), 0,
                    i => path.Text = i == 0 ? "" : candidates[i-1], 550), 6));
                panel.Children.Add(Gap(Line(Button("取消", () => dialog.Close()), Gap(Button("应用", () => {
                    var next = options.Clone();
                    next.interpreter = path.Text.Trim();
                    try {
                        next.Validate();
                        if (!File.Exists(next.PythonPath)) throw new InvalidDataException("找不到该解释器。");
                        options.interpreter = next.interpreter;
                        dialog.Close(); update();
                    } catch (Exception e) { MessageBox.Show(dialog, e.Message); }
                }, true), 0, 8)), 15));
                dialog.ShowDialog();
            });
            var parameters = Button("", () => { EditFields(owner, options); update(); });
            var language = Choice(new[] { "PowerShell", "Python 3" }, options.python ? 1 : 0, _ => {}, 132);
            void Refresh()
            {
                language.IsEnabled = !external();
                interpreter.Visibility = options.python ? Visibility.Visible : Visibility.Collapsed;
                interpreter.ToolTip = options.python ? options.PythonPath ?? "未检测到 Python" : null;
                parameters.Content = "参数表单 · " + options.fields.Count;
            }
            language.SelectionChanged += (_, __) => {
                options.python = language.SelectedIndex == 1;
                if (!options.python) options.interpreter = "";
                Refresh(); update();
            };
            var row = Line(language, Gap(interpreter, 0, 7), Gap(parameters, 0, 7));
            row.IsVisibleChanged += (_, __) => Refresh();
            parameters.Click += (_, __) => Refresh();
            Refresh();
            return row;
        }

        private void EditFields(Window owner, ScriptOptions options)
        {
            var dialog = FormWindow(owner, "运行前填写的参数", out var panel, 784);
            var fields = options.Clone().fields;
            panel.Children.Add(Body("输入大写代号和显示名称。脚本通过 ORBIT_代号 读取，例如 PowerShell 用 $env:ORBIT_NAME，Python 用 os.environ['ORBIT_NAME']。多选及选中文件以 JSON 数组传入。", 13));
            panel.Children.Add(Gap(Line(FixedLabel("代号", 137), FixedLabel("显示名称", 152), FixedLabel("输入类型", 146), Label("选项（用 | 分隔）")), 14));
            var rows = new StackPanel();
            panel.Children.Add(rows);
            void Draw()
            {
                rows.Children.Clear();
                foreach (var field in fields) {
                    var choices = Input(field.options ?? "", v => field.options = v, 199);
                    choices.IsEnabled = field.type == "choice" || field.type == "multi";
                    rows.Children.Add(Gap(Line(Input(field.key, v => field.key = v.Trim().ToUpperInvariant(), 130),
                        Gap(Input(field.label, v => field.label = v.Trim(), 145), 0, 7),
                        Gap(Choice(ScriptField.Labels, Array.IndexOf(ScriptField.Types, field.type), i => {
                            field.type = ScriptField.Types[i]; choices.IsEnabled = i == 2 || i == 3;
                        }, 139), 0, 7), Gap(choices, 0, 7),
                        Gap(Tool("移除", () => { fields.Remove(field); Draw(); }, true, 54), 0, 10)), 8));
                }
            }
            Draw();
            panel.Children.Add(Gap(Line(Button("＋ 添加参数", () => {
                if (fields.Count < 12) { fields.Add(new ScriptField()); Draw(); }
            }), Gap(Button("取消", () => dialog.Close()), 0, 10), Gap(Button("保存参数", () => {
                try {
                    new ScriptOptions { fields = fields }.Validate();
                    options.fields = fields;
                    dialog.Close();
                } catch (Exception e) { MessageBox.Show(dialog, e.Message); }
            }, true), 0, 8)), 15));
            dialog.ShowDialog();
        }

        private void CollectParameters(Window owner, WorkflowScript script, string name, IntPtr original)
        {
            script.JournalName = name;
            if (script.Options.fields.Count == 0) return;
            var dialog = FormWindow(owner, "填写参数 · " + name, out var panel);
            var read = new List<Func<string>>();
            foreach (var field in script.Options.fields) {
                panel.Children.Add(Gap(Label(field.label + "    ·    " + field.Variable, 13, Paint.Dark, true), 10));
                if (field.type == "choice") {
                    var value = Choice(field.Choices, 0, _ => {}, 410);
                    panel.Children.Add(Gap(value, 6)); read.Add(() => (string)value.SelectedItem);
                } else if (field.type == "multi") {
                    var choices = field.Choices.Select(s => new CheckBox { Content = s, Margin = new Thickness(4,6,12,6) }).ToArray();
                    var wrap = new WrapPanel();
                    foreach (var item in choices) wrap.Children.Add(item);
                    panel.Children.Add(wrap);
                    read.Add(() => {
                        var items = choices.Where(x => x.IsChecked == true).Select(x => x.Content.ToString()).ToArray();
                        return items.Length == 0 ? "" : System.Text.Encoding.UTF8.GetString(Json.Write(items));
                    });
                } else if (field.type == "switch") {
                    var toggle = new CheckBox { Content = "启用" };
                    panel.Children.Add(Gap(toggle, 6)); read.Add(() => toggle.IsChecked == true ? "1" : "0");
                } else if (field.type == "date") {
                    var date = new DatePicker { SelectedDate = DateTime.Today };
                    panel.Children.Add(Gap(date, 6)); read.Add(() => date.SelectedDate?.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
                } else if (field.type == "selection") {
                    string[] paths = ExplorerFolder.Selected(original);
                    var list = CodeBox(string.Join("\n", paths), true);
                    list.Height = 88;
                    panel.Children.Add(Gap(list, 6));
                    panel.Children.Add(Gap(Button("选择文件（最多 64 个）", () => {
                        var picker = new OpenFileDialog { Multiselect = true };
                        if (picker.ShowDialog(dialog) == true) { paths = picker.FileNames; list.Text = string.Join("\n", paths); }
                    }), 6));
                    read.Add(() => paths.Length == 0 || paths.Length > 64 ? "" : System.Text.Encoding.UTF8.GetString(Json.Write(paths)));
                } else {
                    var input = Input(field.type == "current" ? ExplorerFolder.Current(original) ?? "" : "", _ => {}, 450);
                    var row = Line(input);
                    if (field.type == "file" || field.type == "folder" || field.type == "current")
                        row.Children.Add(Gap(Button("选择…", () => {
                            if (field.type != "file") input.Text = ChooseDirectory() ?? input.Text;
                            else { var picker = new OpenFileDialog(); if (picker.ShowDialog(dialog) == true) input.Text = picker.FileName; }
                        }), 0, 8));
                    panel.Children.Add(Gap(row, 6)); read.Add(() => input.Text);
                }
            }
            panel.Children.Add(Gap(Body("输入仅用于本次运行。下一步将显示脚本与参数，确认前不会执行。"), 16));
            panel.Children.Add(Gap(Line(Button("取消", () => dialog.Close()), Gap(Button("下一步", () => {
                try {
                    for (int i = 0; i < read.Count; i++) {
                        var field = script.Options.fields[i];
                        script.Values[field.Variable] = field.Check(read[i]());
                    }
                    dialog.DialogResult = true;
                } catch (Exception e) { MessageBox.Show(dialog, e.Message); }
            }, true), 0, 8)), 14));
            if (dialog.ShowDialog() != true) throw new OperationCanceledException();
        }

        private void ShowScriptHistory()
        {
            try {
                var dialog = FormWindow(this, "脚本执行历史", out var panel, 772);
                panel.Children.Add(Body("本机最近 100 次运行。只记录名称、解释器、时间、状态和耗时。"));
                var output = CodeBox(string.Join("\n\n", ScriptJournal.Read()), true);
                output.Height = 430;
                panel.Children.Add(Gap(output, 12));
                panel.Children.Add(Gap(Line(Button("清空历史", () => {
                    if (MessageBox.Show(dialog, "清空全部运行记录？", "执行历史", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                    try { ScriptJournal.Clear(); output.Clear(); } catch (Exception e) { MessageBox.Show(dialog, e.Message); }
                }), Gap(Button("关闭", () => dialog.Close()), 0, 8)), 14));
                dialog.ShowDialog();
            } catch (Exception e) { MessageBox.Show(this, e.Message); }
        }
    }
}
