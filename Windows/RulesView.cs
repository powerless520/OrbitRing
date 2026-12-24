using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        internal void ShowRules()
        {
            page = Page.Rules;
            group = null; selected = 0;
            Render();
        }

        internal void ShowBrowser()
        {
            page = Page.Editor;
            group = null;
            selected = Math.Max(0, model.Active.actions.FindIndex(s => s.UsesBrowser));
            Render();
        }

        internal void SetDefault(Profile profile)
        {
            if (!model.profiles.Contains(profile)) return;
            model.defaultID = profile.id;
            Changed(); Render();
        }

        private void LocatePending()
        {
            Sector parent;
            int index;
            if (!model.Active.LocatePending(out parent, out index, Items[selected])) return;
            group = parent; selected = index;
            page = Page.Editor;
            Render();
            Note("选择右侧动作类型重新绑定，分区名称和图标将保留。");
        }

        private void BrowserChoice(StackPanel right, Sector item)
        {
            var browsers = Native.Browsers();
            var system = Native.SystemBrowser();
            var names = new List<string> { system == null ? "跟随系统" : "跟随系统 · " + Native.DisplayName(system) };
            names.AddRange(browsers.Select(b => b.Name));
            string current = item.browserID;
            int selectedIndex = 0;
            if (!string.IsNullOrEmpty(current)) {
                selectedIndex = 1 + browsers.FindIndex(b => LocalApp.Comparer.Equals(b.Path, current));
                if (selectedIndex == 0) {
                    selectedIndex = names.Count;
                    names.Add("不可用 · 请重新选择");
                }
            }
            var title = Label(item.kind == "website" ? "使用浏览器" : "浏览器", 13, Paint.Muted);
            var picker = Choice(names, selectedIndex, i => {
                if (i > browsers.Count) return;
                var browser = i == 0 ? null : browsers[i - 1];
                string previous = browsers.FirstOrDefault(b => LocalApp.Comparer.Equals(b.Path, current))?.Name;
                RecordEdit();
                item.ChooseBrowser(browser?.Path, browser?.Name, previous);
                Changed(); Render();
            }, 245);
            picker.ToolTip = current ?? "仅更改当前分区，不修改 Windows 默认浏览器";
            right.Children.Add(Gap(title, 12));
            right.Children.Add(Gap(Line(picker, Gap(Button("刷新", Render), 0, 6)), 5));
        }

        private void AddRule()
        {
            var dialog = new OpenFileDialog { Title = "选择使用此轮盘的应用", Filter = "应用程序|*.exe" };
            modal = true;
            try {
                if (dialog.ShowDialog(this) != true) return;
                string path = LocalApp.Canonical(dialog.FileName);
                if (path == null) { Note("请选择本机安装的 .exe 应用。"); return; }
                if (model.rules.Any(r => LocalApp.Comparer.Equals(path, r.executable))) {
                    Note("该应用已有规则，请直接在列表中修改。");
                    return;
                }
                model.Bind(path, model.Active.id);
                Changed(); Render();
                Note("已绑定「" + Path.GetFileName(path) + "」到「" + model.Active.name + "」。");
            } finally { modal = false; }
        }

        private void DeleteProfile()
        {
            if (model.Active == model.DefaultProfile) { Note("请先将其他方案设为默认。"); return; }
            int count = model.rules.Count(r => r.profileID == model.Active.id);
            if (Confirm("删除「" + model.Active.name + "」？\n绑定此方案的 " + count + " 个应用将恢复使用默认轮盘。") &&
                model.DeleteActive()) Reset();
        }

        private void RenderRules()
        {
            var layout = new Grid();
            Grid.SetColumnSpan(layout, 2);
            workspace.Children.Add(layout);
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(278) });
            layout.ColumnDefinitions.Add(new ColumnDefinition());
            var side = new DockPanel { Margin = new Thickness(22) };
            var background = new Border {
                Background = Paint.Ink("#F6F6FC"), BorderBrush = Paint.Ink("#E3E3EE"),
                BorderThickness = new Thickness(0,1,1,1), Child = side
            };
            layout.Children.Add(background);
            var top = Line(Label("我的轮盘", 19, Paint.Dark, true), Gap(Button("＋ 新建", NewProfile, true), 0, 62));
            DockPanel.SetDock(top, Dock.Top); side.Children.Add(top);
            var bottom = Label("点击方案可编辑和试用。\n仅「设为默认」会改变全局轮盘。", 12, Paint.Muted);
            bottom.LineHeight = 21; bottom.Margin = new Thickness(0, 18, 0, 0);
            DockPanel.SetDock(bottom, Dock.Bottom); side.Children.Add(bottom);
            var share = Gap(Button("复制当前轮盘导入链接", () => CopyImportLink(() => ImportLink.ForWheel(model.Active)),
                false, 210), 12);
            DockPanel.SetDock(share, Dock.Bottom); side.Children.Add(share);
            DockItem(side, Gap(Line(Button("粘贴并预览", PasteImport, false, 102),
                Gap(Button("导入文件", Import, false, 100), 0, 8)), 10), Dock.Bottom);
            if (imports.CanUndo) DockItem(side, Gap(Button("撤销上次导入", UndoImport, false, 210), 8), Dock.Bottom);
            var list = new StackPanel();
            foreach (var profile in model.profiles) {
                var entry = Button("", () => { model.current = model.profiles.IndexOf(profile); Reset(); }, false, 210);
                var chosen = profile == model.Active;
                if (chosen) entry.Loaded += (s, e) => entry.BringIntoView();
                var text = Label(profile.name, 14, chosen ? Paint.Accent : Paint.Dark, chosen);
                text.Width = 131;
                entry.Content = Line(text, Label(profile == model.DefaultProfile ? "默认" : profile.actions.Count + " 项", 12, Paint.Muted));
                entry.Background = Paint.Ink(chosen ? "#E9E4FF" : "#FFFFFF");
                entry.BorderBrush = Paint.Ink(chosen ? "#D4CCFC" : "#EBEBF3");
                entry.Height = 45;
                list.Children.Add(Gap(entry, 9));
            }
            side.Children.Add(Gap(new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }, 12));

            var main = new DockPanel { Margin = new Thickness(28, 23, 28, 20) };
            Grid.SetColumn(main, 1); layout.Children.Add(main);
            var info = new StackPanel();
            DockPanel.SetDock(info, Dock.Top); main.Children.Add(info);
            var preview = new Dial(model.Active.actions, 152, true, triggers[model.trigger], model.look) { Selected = 0, IsHitTestVisible = false };
            var heading = new StackPanel { Width = 440, VerticalAlignment = VerticalAlignment.Center };
            heading.Children.Add(Label(model.Active.name, 21, Paint.Dark, true));
            heading.Children.Add(Gap(Label(model.Active.actions.Count + " 个分区    ·    已绑定 " +
                model.rules.Count(r => r.profileID == model.Active.id) + " 个应用", 13, Paint.Muted), 9));
            var actions = Line(Button("编辑分区", () => { page = Page.Editor; Render(); }, true), Gap(Button("试用", Preview), 0, 7),
                Gap(Button("重命名", Rename), 0, 7));
            if (model.Active != model.DefaultProfile) {
                actions.Children.Add(Gap(Button("设为默认", () => SetDefault(model.Active)), 0, 7));
                actions.Children.Add(Gap(Button("删除", DeleteProfile), 0, 7));
            }
            heading.Children.Add(Gap(actions, 17));
            info.Children.Add(Line(preview, Gap(heading, 0, 25)));
            info.Children.Add(Gap(new Border { Height = 1, Background = Paint.Ink("#E8E8F1") }, 20));
            var descriptions = new StackPanel { Width = 504 };
            descriptions.Children.Add(Label("应用规则", 17, Paint.Dark, true));
            descriptions.Children.Add(Gap(Label("绑定到左侧选中的方案，或在指定应用中停用轮盘。", 12, Paint.Muted), 6));
            info.Children.Add(Gap(Line(descriptions, Button("＋ 添加应用", AddRule, true)), 19));
            var rules = new StackPanel();
            if (model.rules.Count == 0) {
                var tips = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                var empty = Label("所有应用都在使用默认轮盘", 16, Paint.Dark, true);
                var guide = Label("添加应用后，可为浏览器、编辑器或游戏设置不同的行为。", 13, Paint.Muted);
                empty.HorizontalAlignment = guide.HorizontalAlignment = HorizontalAlignment.Center;
                tips.Children.Add(empty); tips.Children.Add(Gap(guide, 12));
                rules.Children.Add(new Border { Background = Paint.Ink("#F6F6FC"), CornerRadius = new CornerRadius(13),
                                                 Height = 210, Child = tips });
            }
            foreach (var rule in model.rules) {
                string path = rule.executable;
                var label = Label(Path.GetFileNameWithoutExtension(path), 14, Paint.Dark, true);
                var detail = Label(path, 11, Paint.Muted);
                detail.ToolTip = path;
                var text = new StackPanel { Width = 315, VerticalAlignment = VerticalAlignment.Center };
                text.Children.Add(label); text.Children.Add(Gap(detail, 4));
                var options = model.profiles.Select(p => p.name).Concat(new[] { "在此应用中停用" });
                int index = rule.profileID == null ? model.profiles.Count : model.profiles.FindIndex(p => p.id == rule.profileID);
                var picker = Choice(options, index, i => {
                    model.Bind(path, i == model.profiles.Count ? null : model.profiles[i].id);
                    Changed(); Render();
                }, 190);
                var row = Line(text, Gap(picker, 0, 12), Gap(Button("移除", () => {
                    model.rules.Remove(rule); Changed(); Render();
                }), 0, 12));
                rules.Children.Add(new Border { Child = row, Padding = new Thickness(10, 12, 8, 12),
                    BorderBrush = Paint.Ink("#EBEBF3"), BorderThickness = new Thickness(0,0,0,1) });
            }
            main.Children.Add(Gap(new ScrollViewer { Content = rules, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }, 15));
            Note("规则仅保存在本机，按程序完整路径匹配。移除规则后恢复默认轮盘。");
        }
    }
}
