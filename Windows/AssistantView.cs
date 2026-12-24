using System;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private int assistantMode;
        private static readonly string[] Uses = { "通用", "办公", "学习", "编程", "设计", "AI 协作" };
        private static readonly string[] Tools = { "浏览器", "文件夹", "终端", "笔记", "编辑器", "AI 助手" };
        private static readonly string[] Topics = { "想先学什么？", "希望怎样启动？", "喜欢哪种布局？", "优先优化什么？" };
        private static readonly string[][] Options = {
            new[] { "上手练习", "编辑分区", "创建场景", "设置快捷键" },
            new[] { "按需推荐", "只开应用", "只开网页", "应用和网页" },
            new[] { "按需推荐", "精简 4 区", "经典 5 区", "分类子轮盘" },
            new[] { "简化操作", "保留布局", "减少分区", "按用途分组" }
        };
        private int use;
        private readonly bool[] tools = new bool[Tools.Length];
        private readonly int[] priorities = new int[Topics.Length];
        private bool askChoices = true;
        private string request = "";
        private string answer = "";
        private string wheelExample;
        internal void ShowAssistant() { page = Page.Assistant; Render(); }

        private string Prompt()
        {
            var text = new StringBuilder();
            text.AppendLine("你是 OrbitRing " + Product.Version + " Windows 预览版的新手向导。请用中文回答。");
            var chosen = Tools.Where((_, i) => tools[i]).ToArray();
            text.AppendLine("我已选好主要用途：" + Uses[use] + "。常用工具：" +
                (chosen.Length == 0 ? "请按用途推荐" : string.Join("、", chosen)) + "。");
            text.AppendLine(Topics[assistantMode] + "我的选择是「" + Options[assistantMode][priorities[assistantMode]] + "」。请优先满足这个选择，不必重复确认。");
            if (!string.IsNullOrWhiteSpace(request)) text.AppendLine("补充偏好：" + request.Trim());
            if (askChoices) {
                text.AppendLine("如果你有原生交互提问工具，请实际调用它，以可点击的选择题帮我细化方案。每次只问一题，共 1–3 题，每题提供 2–4 个具体选项，标明推荐项。只问我还没选过的内容。");
                text.AppendLine("如果当前对话不支持可点击选项，直接按我的选择和合理默认值完成任务。不要用文字列表模拟按钮，不要让我输入字母、数字、软件名称或任何自由文本。");
            } else text.AppendLine("直接按这些选择完成任务，未指定的细节采用推荐值，不要再提问。");
            text.AppendLine("当前触发方式为" + triggers[model.trigger] + "，按住 " + model.delay +
                " 毫秒后移动选择，松开执行，按 Esc 取消。可用「试用轮盘」练习。");
            text.AppendLine("不需要访问电脑或修改文件。不要索取密码、令牌、私人网址或本机路径。");
            if (assistantMode == 0) {
                text.AppendLine("请围绕我选择的主题给出一个一分钟能完成的分步练习，不用输出 JSON。");
                text.AppendLine("场景从「场景」创建，编辑时可选 Ctrl+Alt+1 到 9；文本可复制后手动粘贴。");
            } else if (assistantMode == 1) {
                text.AppendLine("为我设计一个符合用途的场景。最终结果只返回一份 JSON，严格使用下面的字段和版本。");
                text.AppendLine("name 为 1–32 字。steps 含 1–8 步，每步仅有 kind 和 value 两个字符串。");
                text.AppendLine("website 用公开完整 HTTPS 地址；browser 用空字符串；folder 和 terminal 只能用 ~、~/Desktop、~/Documents、~/Downloads。");
                text.AppendLine("application 用英文小写字母开头的代号（最多32位，仅小写字母、数字、-、_），由我在本机选择程序。不同程序用不同代号。");
                text.AppendLine("wait 用 1–3000 的毫秒数字字符串，累计不超过 5000，最后一步不能等待。text 是可选内容的必填字符串（空串或最多4000字纯文本），不会自动发送。");
                text.AppendLine("不要添加命令、脚本、热键或本机绑定。示例：");
                text.AppendLine(SceneRecipe.Templates()[1].Export());
            } else {
                if (assistantMode == 3)
                    text.AppendLine("优化当前轮盘。仅提供各分区的类型（顺时针），不含名称或目标：" +
                        string.Join("、", model.Active.actions.Select(a => Sector.Titles[a.kind])) + "。");
                text.AppendLine("生成新的可导入轮盘副本，最终结果仅返回一份 OrbitRing v7 Windows JSON。参考下方默认示例，保留结构，每个 id 使用不同的有效 UUID。");
                text.AppendLine("轮盘名最多24字，每层3–8个分区，最多两层。可用 browser、terminal、folder、website、captureClipboard、group（含 children）、unassigned。");
                text.AppendLine("target 只在 website 使用完整公开 HTTPS 网址、folder 或 terminal 使用 ~、~/Desktop、~/Documents、~/Downloads，其他留空。应用和场景先用 unassigned 占位。");
                if (wheelExample == null) wheelExample = Encoding.UTF8.GetString(Archive.Export(Profile.Default()));
                text.AppendLine(wheelExample);
            }
            return text.ToString();
        }

        private static UniformGrid Answers(string[] labels, Func<int, bool> selected, Action<int, bool> choose, bool multi = false)
        {
            var row = new UniformGrid { Rows = 1, Columns = labels.Length };
            for (int n = 0; n < labels.Length; n++) {
                int index = n;
                ToggleButton option = multi ? (ToggleButton)new CheckBox() : new RadioButton();
                option.Content = labels[index];
                option.IsChecked = selected(index);
                option.FontSize = 13;
                option.Height = 33;
                option.Cursor = Cursors.Hand;
                option.Margin = new Thickness(0, 0, 5, 0);
                var box = new FrameworkElementFactory(typeof(Border));
                box.SetValue(Border.CornerRadiusProperty, new CornerRadius(7));
                box.SetValue(Border.BorderThicknessProperty, new Thickness(1));
                box.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
                box.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));
                var content = new FrameworkElementFactory(typeof(ContentPresenter));
                content.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center);
                content.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
                box.AppendChild(content);
                option.Template = new ControlTemplate(typeof(ToggleButton)) { VisualTree = box };
                void StyleOption()
                {
                    bool active = option.IsChecked == true;
                    option.Background = active ? Paint.Accent : Paint.White;
                    option.BorderBrush = active ? Paint.Accent : Paint.Ink("#DEDEEB");
                    option.Foreground = active ? Paint.White : Paint.Dark;
                }
                StyleOption();
                option.Checked += (s, e) => { StyleOption(); choose(index, true); };
                option.Unchecked += (s, e) => { StyleOption(); if (multi) choose(index, false); };
                row.Children.Add(option);
            }
            return row;
        }

        private void RenderAssistant()
        {
            var grid = Split(500);
            workspace.Children.Add(grid);
            var left = new StackPanel { Margin = new Thickness(27, 19, 26, 12) };
            grid.Children.Add(new Border { Background = Paint.Ink("#F6F6FC"), Child = left });
            left.Children.Add(Label("01    点选你的需求", 21, Paint.Dark, true));
            var prompt = CodeBox(Prompt(), true);
            prompt.Height = 98; prompt.FontFamily = Paint.Font; prompt.FontSize = 13;
            var topic = Label("", 13, Paint.Dark, true);
            var priority = new Border();
            void UpdatePrompt() { prompt.Text = Prompt(); prompt.ScrollToHome(); }
            void UpdateTopic()
            {
                int mode = assistantMode;
                topic.Text = Topics[mode];
                priority.Child = Answers(Options[mode], i => priorities[mode] == i, (i, on) => {
                    priorities[mode] = i; UpdatePrompt();
                });
            }
            UpdateTopic();
            left.Children.Add(Gap(Choice(new[] { "教我使用 OrbitRing", "生成工作或学习场景", "设计一个轮盘", "优化当前轮盘" },
                assistantMode, i => { assistantMode = i; UpdateTopic(); UpdatePrompt(); }, 442), 12));
            left.Children.Add(Gap(Label("主要用途", 13, Paint.Dark, true), 14));
            left.Children.Add(Gap(Answers(Uses, i => use == i, (i, on) => { use = i; UpdatePrompt(); }), 6));
            left.Children.Add(Gap(Label("常用工具（多选，留空由 AI 推荐）", 13, Paint.Dark, true), 13));
            left.Children.Add(Gap(Answers(Tools, i => tools[i], (i, on) => { tools[i] = on; UpdatePrompt(); }, true), 6));
            left.Children.Add(Gap(topic, 13));
            left.Children.Add(Gap(priority, 6));
            var followUp = new CheckBox { Content = "请 AI 继续用可点击的选择题细化需求", FontSize = 13, IsChecked = askChoices };
            followUp.Click += (s, e) => { askChoices = followUp.IsChecked == true; UpdatePrompt(); };
            left.Children.Add(Gap(followUp, 16));
            left.Children.Add(Gap(Body("对话不支持点选时，请 AI 按现有选择直接作答。"), 4));
            left.Children.Add(Gap(Label("提示词预览", 13, Paint.Muted), 12));
            left.Children.Add(Gap(prompt, 6));
            var extra = Button("补充说明（可选）", () => {
                var dialog = Dialog("补充说明（可选）");
                dialog.Height = 288;
                var note = CodeBox(request, false);
                note.MaxLength = 1000; note.Height = 145;
                var panel = (StackPanel)dialog.Content;
                panel.Children.Add(note);
                panel.Children.Add(Gap(Line(Button("取消", () => dialog.DialogResult = false),
                    Gap(Button("确定", () => dialog.DialogResult = true, true), 0, 8)), 12));
                modal = true;
                try { if (dialog.ShowDialog() == true) { request = note.Text; UpdatePrompt(); } }
                finally { modal = false; }
            });
            left.Children.Add(Gap(Line(Button("复制提示词", () => CopyValue(prompt.Text, "已复制，请粘贴到常用的 AI 对话中。"), true, 143),
                Gap(extra, 0, 9)), 11));

            var right = new StackPanel { Margin = new Thickness(26, 24, 28, 18) };
            Grid.SetColumn(right, 1); grid.Children.Add(right);
            right.Children.Add(Label("02    交给 AI 助手", 21, Paint.Dark, true));
            right.Children.Add(Gap(Body("把左侧提示词复制到常用的 AI 对话里。学习教程直接看回答即可，无需填写下方内容。", 13), 7));
            right.Children.Add(Gap(Label("导入场景或轮盘（可选）", 14, Paint.Dark, true), 18));
            right.Children.Add(Gap(Body("复制 AI 返回的 JSON，点「粘贴并预览」，确认后再保存。"), 4));
            var result = CodeBox(answer, false);
            result.Height = 184; result.AcceptsTab = false; result.MaxLength = Archive.Limit;
            result.TextChanged += (s, e) => answer = result.Text;
            right.Children.Add(Gap(result, 16));
            var message = Body("仅在本机校验，导入不会执行动作或启用快捷键。", 13);
            void Preview()
            {
                try {
                    string json = SceneRecipe.Unwrap(result.Text);
                    if (string.IsNullOrWhiteSpace(json)) throw new InvalidDataException("请先粘贴 AI 返回的 JSON。");
                    var data = Encoding.UTF8.GetBytes(json);
                    if (data.Length > Archive.Limit) throw new InvalidDataException("配置超过 512 KB。");
                    var header = Json.Read<ImportHeader>(data, Archive.Limit);
                    if (header.format == "OrbitRingScene") {
                        var draft = new Scene { recipe = SceneRecipe.Parse(json) };
                        EditScene(draft);
                    } else if (header.format == "OrbitRing") {
                        modal = true;
                        try { PreviewProfile(Archive.Import(data)); }
                        finally { modal = false; }
                    } else throw new InvalidDataException("仅支持 OrbitRingScene 场景和 OrbitRing 轮盘。");
                    if (page != Page.Assistant) answer = "";
                } catch (Exception e) {
                    message.Text = "校验未通过 · " + (e is InvalidDataException ? e.Message : "请只粘贴完整 JSON，检查引号、逗号和括号。");
                    message.Foreground = Paint.Ink("#AC343D");
                }
            }
            void PasteAndPreview()
            {
                try {
                    string json = Clipboard.GetText();
                    if (string.IsNullOrWhiteSpace(json)) { message.Text = "请先复制 AI 返回的 JSON。"; return; }
                    if (Encoding.UTF8.GetByteCount(json) > Archive.Limit) { message.Text = "配置超过 512 KB。"; return; }
                    result.Text = json;
                    Preview();
                } catch (System.Runtime.InteropServices.ExternalException) { message.Text = "剪贴板正在使用，请稍后再试。"; }
            }
            right.Children.Add(Gap(Line(Button("粘贴并预览", PasteAndPreview, true),
                Gap(Button("校验并预览", Preview), 0, 8), Gap(Button("清空", () => {
                result.Clear(); message.Text = ""; result.Focus();
            }), 0, 8)), 14));
            right.Children.Add(Gap(message, 11));
            right.Children.Add(Gap(Card(Body("复制前请检查提示词。OrbitRing 不会连接 AI 服务，只有你主动粘贴并发送的内容才会交给外部助手。")), 14));
            Note("无需 API 密钥    ·    本页不读取剪贴板历史，不会自动发送内容。");
        }

        [System.Runtime.Serialization.DataContract]
        private sealed class ImportHeader
        {
            [System.Runtime.Serialization.DataMember] public string format = null;
        }
    }
}
