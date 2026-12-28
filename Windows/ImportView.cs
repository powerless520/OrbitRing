using System;
using System.IO;
using System.Linq;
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

        private void PackFile(bool exporting)
        {
            bool previous = modal;
            modal = true;
            try {
                const string filter = "OrbitRing 场景包 (*.json)|*.json";
                byte[] data;
                if (exporting) data = ScenePack.Export(model.Active, model);
                else {
                    var open = new Microsoft.Win32.OpenFileDialog { Filter = filter, Title = "预览场景包" };
                    if (open.ShowDialog(this) != true) return;
                    using (var file = File.OpenRead(open.FileName))
                    using (var reader = new BinaryReader(file)) {
                        if (file.Length > ScenePack.Limit) throw new InvalidDataException("场景包不能超过 2 MB。");
                        data = reader.ReadBytes(ScenePack.Limit + 1);
                    }
                }
                var empty = new Settings();
                empty.profiles.Clear();
                var draft = ScenePack.Preview(data, exporting ? empty : model);
                var dialog = new Window {
                    Owner = this, Title = exporting ? "导出场景包" : "导入场景包 · 新建独立副本",
                    WindowStartupLocation = WindowStartupLocation.CenterOwner,
                    Width = 560, Height = 530, MinWidth = 400, MinHeight = 300
                };
                var panel = new DockPanel { Margin = new Thickness(20) };
                var hint = Label(exporting ?
                    "请检查名称和内网网址。排除本机脚本、绑定、文本模板和含查询或片段的网址，相关分区可能变为待配置。" :
                    "不会自动运行或替换默认轮盘。请在「我的场景」绑定应用，项目工作流需在「插件管理」重新绑定并启用。导入后可整体撤销。", 14, Paint.Dark);
                hint.TextWrapping = TextWrapping.Wrap;
                DockItem(panel, hint, Dock.Top);
                var cancel = Button("取消", () => dialog.DialogResult = false);
                cancel.IsCancel = true;
                var buttons = Line(cancel, Gap(Button(exporting ? "选择保存位置…" : "导入副本",
                    () => dialog.DialogResult = true, true), 0, 8));
                buttons.HorizontalAlignment = HorizontalAlignment.Right;
                DockItem(panel, Gap(buttons, 12), Dock.Bottom);
                var theme = new CheckBox { Content = "同时应用包内主题到全部轮盘", IsChecked = false };
                if (!exporting) DockItem(panel, Gap(theme, 12), Dock.Bottom);
                panel.Children.Add(new TextBox { Text = draft.Summary, IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(8),
                    Margin = new Thickness(0, 12, 0, 0) });
                dialog.Content = panel;
                if (dialog.ShowDialog() != true || Exiting) return;
                if (exporting) {
                    var save = new Microsoft.Win32.SaveFileDialog { Filter = filter, FileName = "OrbitRing-pack.json" };
                    if (save.ShowDialog(this) != true) return;
                    File.WriteAllBytes(save.FileName, data);
                    Note("场景包已导出。");
                } else {
                    if (PluginRunning) { Note("请先停止工作流，再导入场景包。"); return; }
                    imports.CommitPack(draft, theme.IsChecked == true);
                    Imported(false);
                }
            } catch (InvalidDataException e) { Note(e.Message); }
              catch (Exception) { Note("无法处理场景包，请检查文件格式、大小和读写权限。"); }
              finally { modal = previous; }
        }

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

        private bool PreviewImport(ImportDraft draft)
        {
            bool previous = modal;
            modal = true;
            try {
                bool accepted = draft.Scene != null
                    ? SceneWindow(draft.Scene, draft).ShowDialog() == true
                    : PreviewProfile(draft);
                if (!accepted || Exiting) return false;
                imports.Commit(draft);
                Imported(draft.Scene != null);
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
        internal string ReceiveLink(string value)
        {
            try {
                if (!LinkRegistration.Enabled) return "-请先在「AI 助手 → 连接设置」注册导入链接。";
                if (SceneBlocked || Snip.Active || Exiting || PluginRunning)
                    return "-请先完成当前操作，再重试。";
                var draft = ImportDraft.Parse(ImportLink.Decode(value), model);
                Show(); WindowState = WindowState.Normal; Activate();
                PreviewImport(draft);
                return "+";
            } catch (InvalidDataException e) { return "-" + e.Message; }
            catch (Exception) { return "-无法导入，请检查配置、设置目录或保存权限。"; }
        }

        private void Connections()
        {
            modal = true;
            try {
                var dialog = Dialog("连接设置");
                dialog.Height = 252;
                var panel = (StackPanel)dialog.Content;
                var protocol = new CheckBox { Content = "为当前用户注册 orbitring:// 导入链接", IsChecked = LinkRegistration.Enabled };
                panel.Children.Add(Label("一键导入", 16, Paint.Dark, true));
                panel.Children.Add(Gap(protocol, 12));
                panel.Children.Add(Gap(Body("取消勾选并保存即可注销。链接可能被记录，请勿包含敏感内容。"), 6));
                var feedback = Body("");
                panel.Children.Add(Gap(Line(Button("取消", () => dialog.DialogResult = false),
                    Gap(Button("保存设置", () => {
                        try {
                            if (protocol.IsChecked != LinkRegistration.Enabled) LinkRegistration.Set(protocol.IsChecked == true);
                            BridgeChanged?.Invoke();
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
