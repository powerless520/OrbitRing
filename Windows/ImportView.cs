using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        private readonly ImportHistory imports;
        internal Action BridgeChanged;
        internal Action ImportSaved;
        private string previousSceneID;

        private void PasteImport()
        {
            try {
                string source = Clipboard.GetText();
                if (string.IsNullOrWhiteSpace(source)) { Note("请先复制场景、轮盘 JSON 或导入链接。"); return; }
                PreviewImport(ImportDraft.Preview(source, model));
            } catch (InvalidDataException e) { Note(e.Message); }
              catch (System.Runtime.InteropServices.ExternalException) { Note("剪贴板正在使用，请稍后再试。"); }
              catch (Exception) { Note("无法保存，请检查设置目录或保存权限。"); }
        }

        private void CopyImportLink(Func<string> create)
        {
            try {
                string link = create();
                if (Confirm("链接可还原名称、网址和文本模板。请先确认没有私人信息。\n不会分享本机程序路径、快捷键或授权。"))
                    CopyValue(link, "已复制导入链接。对方可点击链接，也可在「AI 助手」粘贴预览。");
            } catch (InvalidDataException e) { Note(e.Message); }
        }

        private bool PreviewImport(ImportDraft draft, bool agent = false)
        {
            imports.Revoke();
            bool previous = modal;
            modal = true;
            try {
                bool accepted = draft.Scene != null
                    ? SceneWindow(draft.Scene, draft, agent).ShowDialog() == true
                    : PreviewProfile(draft, agent);
                if (!accepted || Exiting) return false;
                if (!agent) {
                    imports.Commit(draft);
                    Imported(draft.Scene != null);
                }
                return true;
            } finally { modal = previous; }
        }

        private void Imported(bool scene)
        {
            previousSceneID = sceneID;
            ImportSaved?.Invoke();
            if (scene) {
                var added = model.scenes.Last();
                sceneID = added.id;
                ShowScenes();
                if (added.shortcut != 0 && Hotkeys != null && !Hotkeys.Active(added) && !model.paused) {
                    Note("场景已保存，但快捷键被其他程序占用，请编辑更换。");
                    return;
                }
            } else {
                group = null; selected = 0;
                history.SwitchTo(model.Active);
                page = Page.Editor;
                Render();
            }
            Note(scene ? "已保存场景，未运行。设置未改变时可在左下方撤销导入。"
                : "已保存副本，默认轮盘未改变。可在「轮盘方案」撤销本次导入。");
        }

        private void UndoImport()
        {
            if (PluginRunning) { Note("请先停止正在运行的工作流，再撤销导入。"); return; }
            try {
                if (MessageBox.Show(this, "移除最近导入的副本并恢复导入前的选择？", "撤销导入",
                    MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
                imports.Undo();
                ImportSaved?.Invoke();
                history.Reset(); group = null; selected = 0; sceneID = previousSceneID;
                Render(); Note("已撤销上次导入。");
            } catch (Exception e) { Note("无法撤销 · " + e.Message); }
        }

        // Always invoked on the editor thread, including requests from a second instance.
        internal string ReceiveImport(string method, string value)
        {
            try {
                bool link = method == "link";
                if (link ? !LinkRegistration.Enabled : !model.mcpEnabled)
                    return "-请先在「AI 助手 → 连接设置」中开启对应权限。";
                if (SceneBlocked || Snip.Active || Exiting || PluginRunning)
                    return "-请先完成当前操作，再重试。";
                switch (method) {
                    case "get_capabilities": return "+" + McpServer.Capabilities();
                    case "list_scenes":
                        if (!model.shareSceneSummaries) return "-尚未授权读取场景摘要。";
                        return "+" + McpServer.Encode(model.scenes.Select(s => new {
                            name = s.recipe.name, steps = s.recipe.steps.Count,
                            unbound = s.recipe.Slots.Except(s.bindings.Keys).Count()
                        }).ToArray());
                    case "link":
                    case "preview_config":
                        var draft = link ? ImportDraft.Parse(ImportLink.Decode(value), model) : ImportDraft.Preview(value, model);
                        Show(); WindowState = WindowState.Normal; Activate();
                        if (!PreviewImport(draft, !link)) return link ? "+" : "-用户取消了预览，未保存。";
                        if (link) return "+";
                        string id = imports.Approve(draft);
                        Note("草稿已批准，等待 Agent 在 5 分钟内保存。可在连接设置中撤销批准。");
                        return "+" + McpServer.Encode(new {
                            draft_id = id, summary = draft.Summary, expires_in = 300
                        });
                    case "apply_config":
                        int count = model.scenes.Count;
                        imports.Apply(value);
                        Imported(model.scenes.Count != count);
                        return "+已保存副本，未执行任何动作。";
                    default: return "-不支持此操作。";
                }
            } catch (InvalidDataException e) { return "-" + e.Message; }
            catch (Exception) { return "-无法导入，请检查配置、设置目录或保存权限。"; }
        }

        private void Connections()
        {
            modal = true;
            try {
                var dialog = Dialog("连接设置");
                dialog.Height = 460;
                var panel = (StackPanel)dialog.Content;
                var protocol = new CheckBox { Content = "为当前用户注册 orbitring:// 导入链接", IsChecked = LinkRegistration.Enabled };
                var mcp = new CheckBox { Content = "允许本机 MCP 客户端预览并申请保存副本", IsChecked = model.mcpEnabled };
                var list = new CheckBox { Content = "另允许读取场景名称、步数与待绑定数量", IsChecked = model.shareSceneSummaries,
                    IsEnabled = model.mcpEnabled };
                mcp.Click += (s, e) => { list.IsEnabled = mcp.IsChecked == true; if (!list.IsEnabled) list.IsChecked = false; };
                panel.Children.Add(Label("一键导入", 16, Paint.Dark, true));
                panel.Children.Add(Gap(protocol, 12));
                panel.Children.Add(Gap(Body("取消勾选并保存即可注销。链接可能被记录，请勿包含敏感内容。"), 6));
                panel.Children.Add(Gap(Label("本机 MCP", 16, Paint.Dark, true), 20));
                panel.Children.Add(Gap(mcp, 12));
                panel.Children.Add(Gap(list, 10));
                panel.Children.Add(Gap(Body("仅限本机同一用户。请保持 OrbitRing 运行，保存副本前需在桌面预览并批准。将以下配置加入可信的 AI 客户端。"), 9));
                string config = McpServer.Encode(new { mcpServers = new { orbitring = new {
                    command = Assembly.GetExecutingAssembly().Location, args = new[] { "--mcp" }
                } } });
                var box = CodeBox(config, true); box.Height = 76;
                panel.Children.Add(Gap(box, 10));
                var feedback = Body("");
                panel.Children.Add(Gap(Line(Button("复制 MCP 配置", () => CopyValue(config, "已复制 MCP 配置。")),
                    Gap(Button("撤销草稿批准", () => { imports.Revoke(); feedback.Text = "已撤销草稿批准。"; }), 0, 8),
                    Gap(Button("取消", () => dialog.DialogResult = false), 0, 42),
                    Gap(Button("保存设置", () => {
                        try {
                            if (protocol.IsChecked != LinkRegistration.Enabled) LinkRegistration.Set(protocol.IsChecked == true);
                            model.mcpEnabled = mcp.IsChecked == true;
                            model.shareSceneSummaries = model.mcpEnabled && list.IsChecked == true;
                            imports.Revoke();
                            Changed(); BridgeChanged?.Invoke();
                            dialog.DialogResult = true;
                        } catch (Exception e) { feedback.Text = e.Message; }
                    }, true), 0, 8)), 12));
                panel.Children.Add(Gap(feedback, 6));
                if (dialog.ShowDialog() == true) { Render(); Note("连接设置已保存。"); }
            } catch (Exception e) { Note("无法读取连接设置 · " + e.Message); }
            finally { modal = false; }
        }
    }
}
