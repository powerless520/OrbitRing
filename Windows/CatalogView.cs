using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private void ShowScriptCatalog()
        {
            var dialog = FormWindow(this, "行业模板与 AI 脚本", out var panel, 760);
            void Preview(LocalScript draft)
            {
                if (EditScript(dialog, draft) == null) return;
                dialog.Close();
                ShowScripts(draft.id);
            }
            panel.Children.Add(Label("从常用任务开始", 20, Paint.Dark, true));
            panel.Children.Add(Gap(Body("模板在本机运行。打开后先检查代码与参数，保存后可在场景中选择。"), 7));
            var cards = new WrapPanel();
            foreach (var sample in ScriptDraft.Samples()) {
                var button = Button(sample.category + "  ·  " + sample.name, () => Preview(sample), false, 216, 4);
                button.ToolTip = sample.Language + "\n" + sample.code;
                cards.Children.Add(Gap(button, 8, 7));
            }
            panel.Children.Add(cards);
            panel.Children.Add(Gap(Label("让 AI 生成脚本和参数表单", 17, Paint.Dark, true), 18));
            var language = Choice(new[] { "PowerShell", "Python 3" }, 0, _ => {}, 138);
            var task = Input("", _ => {}, 375);
            panel.Children.Add(Gap(Body("填写需求，复制提示词给外部 AI。不要粘贴密码、客户资料或密钥。"), 7));
            var message = Body("AI 草稿仅提取名称、语言、代码和参数。请核对代码，不会自动执行。");
            panel.Children.Add(Gap(Line(language, Gap(task, 0, 6), Gap(Button("复制提示词", () => {
                if (string.IsNullOrWhiteSpace(task.Text)) { message.Text = "请先填写工作需求。"; task.Focus(); return; }
                try {
                    Clipboard.SetText(ScriptDraft.Prompt(task.Text.Trim(), (string)language.SelectedItem));
                    message.Text = "已复制提示词。将 AI 返回的 JSON 粘贴到下方。";
                } catch (Exception ex) { message.Text = ex.Message; }
            }, true), 0, 8)), 8));
            var answer = CodeBox("", false); answer.Height = 98;
            panel.Children.Add(Gap(answer, 10));
            panel.Children.Add(Gap(message, 6));
            panel.Children.Add(Gap(Line(Button("预览 AI 草稿", () => {
                try { Preview(ScriptDraft.Parse(answer.Text)); }
                catch (Exception e) { message.Text = e is InvalidDataException ? e.Message : "格式无效，请让 AI 按原提示返回完整 JSON。"; }
            }, true), Gap(Button("关闭", () => dialog.Close()), 0, 9)), 10));
            dialog.ShowDialog();
        }
    }
}
