using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal sealed partial class Studio : Window
    {
        private readonly Settings model;
        private readonly Action save;
        private readonly Action checkUpdates;
        private readonly Grid workspace = new Grid();
        private readonly TextBlock status = Label("", 12, Paint.Muted);
        private readonly string[] triggers = TriggerBinding.Labels;
        private enum Page { Editor, Rules, Appearance, Audio, Preferences, Plugins, Scenes, Scripts, Assistant }
        private Page page;
        private readonly Dictionary<Page, Button> tabs = new Dictionary<Page, Button>();
        private readonly CuePlayer audio;
        private readonly WheelHistory history = new WheelHistory();
        private Button undoButton, redoButton;
        private Sector group;
        private int selected;
        private Dial dial;
        private bool previewing;
        public bool Exiting;
        public bool Busy => previewing || modal || dial?.IsMouseCaptured == true ||
            (IsActive && (Keyboard.FocusedElement is TextBoxBase || Keyboard.FocusedElement is ComboBoxItem ||
                          Keyboard.FocusedElement is PasswordBox));
        private bool modal;
        private bool shelved;
        internal bool HasWorkspace => workspace.Children.Count != 0;
        private List<Sector> Items => group == null ? model.Active.actions : group.children;

        internal static TextBlock Label(string text, double size = 13, Brush color = null, bool strong = false) =>
            new TextBlock { Text = text, FontSize = size, Foreground = color ?? Paint.Dark,
                FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal,
                VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };

        private static Button Button(string text, Action click, bool primary = false, double width = 0, double inset = 13)
        {
            var button = new Button {
                Content = text, Height = 34, FontSize = 13, HorizontalAlignment = HorizontalAlignment.Left,
                VerticalAlignment = VerticalAlignment.Center, Foreground = primary ? Paint.White : Paint.Dark,
                BorderBrush = primary ? Paint.Accent : Paint.Ink("#DEDEEB"),
                Background = primary ? Paint.Accent : Paint.White, Cursor = Cursors.Hand
            };
            if (width > 0) button.Width = width;
            var frame = new FrameworkElementFactory(typeof(Border));
            frame.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
            frame.SetValue(Border.BorderThicknessProperty, new Thickness(1));
            frame.SetValue(Border.PaddingProperty, new Thickness(inset, 0, inset, 0));
            frame.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));
            frame.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
            var content = new FrameworkElementFactory(typeof(ContentPresenter));
            content.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Center);
            content.SetValue(VerticalAlignmentProperty, VerticalAlignment.Center);
            frame.AppendChild(content);
            button.Template = new ControlTemplate(typeof(Button)) { VisualTree = frame };
            button.MouseEnter += (s, e) => button.Opacity = .75;
            button.MouseLeave += (s, e) => button.Opacity = button.IsEnabled ? 1 : .42;
            button.Click += (s, e) => click();
            return button;
        }

        private static T Gap<T>(T child, double top, double left = 0) where T : FrameworkElement
        {
            child.Margin = new Thickness(left, top, 0, 0); return child;
        }
        private static StackPanel Line(params UIElement[] children)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            foreach (var child in children) row.Children.Add(child);
            return row;
        }
        private static ComboBox Choice(IEnumerable<string> labels, int index, Action<int> changed, int width)
        {
            var picker = new ComboBox {
                Width = width, Height = 33, ItemsSource = labels.ToArray(), SelectedIndex = index,
                VerticalContentAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
                Background = Brushes.White, FontSize = 13, Padding = new Thickness(7, 3, 7, 3)
            };
            picker.SelectionChanged += (s, e) => { if (picker.SelectedIndex >= 0) changed(picker.SelectedIndex); };
            return picker;
        }
        private static TextBox Input(string text, Action<string> changed, double width)
        {
            var field = new TextBox { Text = text, Height = 36, Width = width, MaxLength = 1024,
                HorizontalAlignment = HorizontalAlignment.Left, VerticalContentAlignment = VerticalAlignment.Center,
                Padding = new Thickness(9, 0, 9, 0), BorderBrush = Paint.Ink("#DADAE7"), FontSize = 13 };
            field.TextChanged += (s, e) => changed(field.Text);
            return field;
        }

        public Studio(Settings model, CuePlayer audio, Action save, Action check, Action<Settings> persistImport = null)
        {
            this.model = model; this.audio = audio; this.save = save;
            imports = new ImportHistory(model, persistImport ?? (_ => {}));
            Title = "Vekori · 维刻  " + Product.Version + " 预览版";
            Width = Math.Min(1000, SystemParameters.WorkArea.Width - 24);
            Height = Math.Min(712, SystemParameters.WorkArea.Height - 24);
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            FontFamily = Paint.Font; Background = Paint.White;
            var root = new Grid { Width = 980, Height = 650, Background = Paint.White };
            MinWidth = WindowLayout.StudioMinWidth;
            MinHeight = WindowLayout.StudioMinHeight;
            var viewport = new Border {
                Background = Paint.White, Child = new Viewbox { Child = root, Stretch = Stretch.Uniform }
            };
            viewport.SizeChanged += (_, e) => {
                var size = WindowLayout.StudioCanvas(e.NewSize.Width, e.NewSize.Height);
                root.Width = size.Width;
                root.Height = size.Height;
            };
            Content = viewport;
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(68) });
            root.RowDefinitions.Add(new RowDefinition());
            root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(33) });
            var header = new Grid { Margin = new Thickness(26, 0, 26, 0) };
            root.Children.Add(header);
            var mark = new Image { Width = 30, Height = 30, SnapsToDevicePixels = true };
            RenderOptions.SetBitmapScalingMode(mark, BitmapScalingMode.HighQuality);
            void LoadMark(double scale)
            {
                int pixels = (int)Math.Ceiling(mark.Width * scale);
                if (mark.Source is BitmapSource current && current.PixelWidth == pixels) return;
                using (var icon = Native.ApplicationIcon(pixels))
                    mark.Source = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(
                        icon.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            }
            mark.Loaded += (_, __) => LoadMark(VisualTreeHelper.GetDpi(mark).DpiScaleX);
            DpiChanged += (_, e) => LoadMark(e.NewDpi.DpiScaleX);
            var brand = Line(mark, Gap(Label("Vekori · 维刻", 17, Paint.Dark, true), 0, 8),
                Gap(Label("3.1", 12, Paint.Accent, true), 1, 5));
            brand.HorizontalAlignment = HorizontalAlignment.Left;
            header.Children.Add(brand);
            checkUpdates = check;
            Button Tab(Page target, string label, Action show) => tabs[target] = Button(label, show, inset: 7);
            var navigation = Line(Tab(Page.Editor, "轮盘编辑", () => { page = Page.Editor; Render(); }),
                Gap(Tab(Page.Rules, "轮盘方案", ShowRules), 0, 6),
                Gap(Tab(Page.Scenes, "场景", ShowScenes), 0, 6),
                Gap(Tab(Page.Scripts, "脚本管理", () => ShowScripts()), 0, 6),
                Gap(Tab(Page.Assistant, "AI 助手", ShowAssistant), 0, 6),
                Gap(Tab(Page.Plugins, "插件", ShowPlugins), 0, 6),
                Gap(Tab(Page.Appearance, "外观动效", ShowAppearance), 0, 6),
                Gap(Tab(Page.Preferences, "偏好设置", ShowPreferences), 0, 6),
                Gap(Button("检查更新", check, inset: 8), 0, 6));
            navigation.HorizontalAlignment = HorizontalAlignment.Center;
            header.Children.Add(navigation);
            var pause = Button("", TogglePause);
            pause.HorizontalAlignment = HorizontalAlignment.Right;
            header.Children.Add(pause);
            refreshStatus = () => {
                pause.Content = model.paused ? "已暂停 · 恢复" : "●  监听中 · 暂停";
                pause.Foreground = model.paused ? Paint.Muted : Paint.Accent;
            };
            Grid.SetRow(workspace, 1); root.Children.Add(workspace);
            workspace.ColumnDefinitions.Add(new ColumnDefinition());
            workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(370) });
            status.Margin = new Thickness(24, 0, 24, 0);
            Grid.SetRow(status, 2); root.Children.Add(status);
            PreviewKeyDown += EditorKey;
            Deactivated += (s, e) => dial?.CancelDrag();
            Closing += (s, e) => {
                if (Exiting) return;
                e.Cancel = true;
                Hide();
                history.Reset();
                undoButton = redoButton = null;
                shelved = true;
                workspace.Children.Clear();
                dial = null;
            };
            IsVisibleChanged += (s, e) => {
                if (!shelved || !IsVisible) return;
                shelved = false;
                Render();
            };
            Render();
        }

        private readonly Action refreshStatus;
        public void Note(string text) { status.Text = text; }
        private void Changed() { lastCheck = null; imports.SettingsChanged(); save(); refreshStatus(); }
        private void Reset() { history.SwitchTo(model.Active); group = null; selected = 0; Changed(); Render(); }
        public void TogglePause()
        {
            probeResult = "";
            model.paused = !model.paused;
            Changed();
            if (page == Page.Scenes || page == Page.Assistant || page == Page.Rules) Render();
        }

        public void Render()
        {
            if (shelved) return;
            sampleGuide?.Close();
            foreach (var tab in tabs) {
                bool active = tab.Key == (page == Page.Audio ? Page.Appearance : page);
                tab.Value.Background = active ? Paint.Ink("#F0ECFF") : Paint.White;
                tab.Value.Foreground = active ? Paint.Accent : Paint.Dark;
                tab.Value.BorderBrush = active ? Paint.Ink("#C8BCFF") : Paint.Ink("#DEDEEB");
            }
            history.EndTyping();
            dial?.CancelDrag();
            undoButton = redoButton = null;
            workspace.Children.Clear(); dial = null; refreshStatus();
            if (page == Page.Preferences) { RenderPreferences(); return; }
            preferenceQuery = null;
            if (page == Page.Scenes) { RenderScenes(); return; }
            if (page == Page.Scripts) { RenderScripts(); return; }
            if (page == Page.Assistant) { RenderAssistant(); return; }
            if (page == Page.Rules) { RenderRules(); return; }
            if (page == Page.Plugins) { RenderPlugins(); return; }
            bool styling = page == Page.Appearance || page == Page.Audio;
            var left = new Grid { Margin = new Thickness(22) };
            var panel = new Border {
                Background = DialStyle.Backdrop(model.look.theme),
                BorderBrush = Paint.Ink("#E6E6F0"), BorderThickness = new Thickness(0, 1, 1, 1), Child = left
            };
            workspace.Children.Add(panel);
            dial = new Dial(Items, page != Page.Editor ? Math.Min(410, model.size) : 380, true, triggers[model.trigger], model.look) {
                Selected = selected, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                Effect = new DropShadowEffect { BlurRadius = 18, ShadowDepth = 4, Opacity = .25, Color = Paint.Color("#292756") }
            };
            dial.Pick = i => {
                selected = i;
                if (!styling) page = Page.Editor;
                audio.Play(SoundSlot.Hover);
                Render();
            };
            if (page == Page.Editor) dial.Exchange = Swap;
            left.Children.Add(dial);
            var profile = Choice(model.profiles.Select(p => p.name), model.current, i => { model.current = i; Reset(); }, 165);
            var tools = Line(group == null ? (FrameworkElement)profile : Button("‹ 返回主轮盘", () => {
                selected = model.Active.actions.IndexOf(group); group = null; Render();
            }), Gap(NewProfileButton(), 0, 8), Gap(Button("导入", Import), 0, 8), Gap(Button("导出", Export), 0, 8));
            if (styling) tools = Line(Button("导入主题", ImportTheme), Gap(Button("导出主题", ExportTheme), 0, 8));
            tools.VerticalAlignment = VerticalAlignment.Top; tools.HorizontalAlignment = HorizontalAlignment.Left;
            left.Children.Add(tools);
            var test = Button("试用轮盘", Preview, true);
            test.HorizontalAlignment = HorizontalAlignment.Right; test.VerticalAlignment = VerticalAlignment.Top;
            left.Children.Add(test);
            var hint = Label(page == Page.Editor ? "拖动分区交换位置   ·   移出轮盘取消" :
                "按住  " + triggers[model.trigger] + "    →    移动选择    →    松开执行",
                14, model.look.IsDark ? Paint.Light : Paint.Muted, true);
            hint.HorizontalAlignment = page == Page.Editor && model.Active.PendingCount > 0
                ? HorizontalAlignment.Left : HorizontalAlignment.Center;
            hint.VerticalAlignment = VerticalAlignment.Bottom;
            left.Children.Add(hint);
            int pending = model.Active.PendingCount;
            if (pending > 0 && page == Page.Editor) {
                var locate = Button("定位待配置  " + pending, LocatePending);
                locate.VerticalAlignment = VerticalAlignment.Bottom;
                locate.HorizontalAlignment = HorizontalAlignment.Right;
                left.Children.Add(locate);
            }
            var editor = new StackPanel { Margin = new Thickness(22, 19, 14, 15) };
            var scroller = new ScrollViewer { Content = editor, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
            Grid.SetColumn(scroller, 1); workspace.Children.Add(scroller);
            switch (page) {
                case Page.Appearance: Appearance(editor); break;
                case Page.Audio: SoundEditor(editor); break;
                default: Fields(editor); break;
            }
            Note(group == null ? "默认轮盘 · " + model.DefaultProfile.name + "     |     应用规则 " + model.rules.Count +
                " 条    ·    设置自动保存，关闭窗口后常驻系统托盘" : "正在编辑二级轮盘   ·   停留 " + model.dwellMs + " 毫秒展开子分区");
        }

        private void Fields(StackPanel right)
        {
            var item = Items[selected];
            undoButton = Button("撤销", () => RestoreEdit(false), false, 50, 5);
            redoButton = Button("重做", () => RestoreEdit(true), false, 50, 5);
            undoButton.ToolTip = "撤销上一次分区编辑 (Ctrl+Z)";
            redoButton.ToolTip = "重做分区编辑 (Ctrl+Y)";
            RefreshHistory();
            var previous = Button("←", () => Move(-1), false, 34, 4);
            var next = Button("→", () => Move(1), false, 34, 4);
            previous.ToolTip = "逆时针移动一个分区";
            next.ToolTip = "顺时针移动一个分区";
            right.Children.Add(Line(Label("编辑分区", 19, Paint.Dark, true), Gap(Label((selected+1).ToString("00"), 16, Paint.Accent, true), 0, 8),
                Gap(undoButton, 0, 20), Gap(redoButton, 0, 4), Gap(previous, 0, 12), Gap(next, 0, 4)));
            right.Children.Add(Gap(Label("动作类型", 13, Paint.Muted), 15));
            var choices = Sector.Titles.Keys.Where(k => k != "group" || group == null).ToList();
            right.Children.Add(Gap(Choice(choices.Select(k => Sector.Titles[k]), choices.IndexOf(item.kind), i => {
                string kind = choices[i];
                if (kind == item.kind) return;
                if (item.children != null && !Confirm("更换动作将移除所有子分区。继续吗？")) { Render(); return; }
                RecordEdit();
                Items[selected] = item.ChangeType(kind);
                Changed(); Render();
            }, 314), 8));

            if (item.UsesBrowser) BrowserChoice(right, item);
            if (item.kind == "browser") {
                var modes = new[] {"tab","switch","new"};
                right.Children.Add(Gap(Choice(new[]{"新建标签页","切换到浏览器","新建窗口"},
                    Math.Max(0,Array.IndexOf(modes,item.browserMode ?? (group == null ? "tab" : "switch"))), i=>{
                        RecordEdit();item.browserMode=modes[i];Changed();
                    },314),8));
            }
            if (item.kind == "search") {
                right.Children.Add(Gap(Label("搜索范围", 13, Paint.Muted), 10));
                right.Children.Add(Gap(Choice(SearchScopes.Titles, Array.IndexOf(SearchScopes.Keys, item.searchScope ?? "all"),
                    i => { RecordEdit(); item.searchScope = i == 0 ? null : SearchScopes.Keys[i]; Changed(); Render(); }, 314), 7));
                if (group == null && SearchScopes.Fan(item))
                    right.Children.Add(Gap(Body("松开搜索全部，停留后向外划选分类。"), 6));
            }
            else if (item.kind == "shortcut") {
                right.Children.Add(Gap(Body("点击下框，按 Ctrl 或 Alt 加字母或数字，可同时按 Shift。仅发送到触发窗口。"), 8));
                var key = new DesktopTools.ChordBox(item.target, value => {
                    if (item.target == value) return;
                    RecordEdit(); item.target = value; Changed(); dial.InvalidateVisual();
                });
                right.Children.Add(Line(key, Button("清除", () => { RecordEdit(); item.target = ""; Changed(); Render(); })));
            }
            else if (item.kind == "utility") {
                // Existing profiles keep their old utility identifiers. New colors have dedicated action types.
                var keys = WheelMenus.Tools.Keys.Where(k => k == item.target || (k != "hex" && k != "rgb" && k != "color")).ToList();
                right.Children.Add(Gap(Choice(keys.Select(k => WheelMenus.Tools[k]),keys.IndexOf(item.target),i=>{
                    RecordEdit();item.target=keys[i];item.name="";Changed();Render();
                },314),10));
            }
            else if (item.kind == "scene") SceneChoice(right, item);
            else if (item.kind == "layoutRef") LayoutChoice(right, item);
            else if (item.kind == LocalScript.Reference) ScriptChoice(right, item);
            else if (item.kind == "plugin") PluginChoice(right, item);
            else if (item.NeedsPath) {
                string prompt = item.kind == "website" ? "完整网址（HTTPS 或 HTTP）" :
                    item.kind == "terminal" ? "工作目录（留空跟随资源管理器）" : item.kind == "folder" ? "文件夹路径" : "程序路径（.exe）";
                right.Children.Add(Gap(Label(prompt, 13, Paint.Muted), 12));
                bool browse = item.kind != "website";
                var path = Input(item.target, text => {
                    if (item.target == text.Trim()) return;
                    RecordEdit("target");
                    item.target = text.Trim(); Changed(); Note(item.InvalidReason ?? "设置自动保存");
                }, browse ? 240 : 314);
                path.LostKeyboardFocus += (s, e) => history.EndTyping();
                var line = Line(path);
                if (browse) line.Children.Add(Gap(Button("选择…", () => Browse(item)), 0, 5));
                right.Children.Add(Gap(line, 7));
                if (item.kind == "terminal") {
                    var paths=Terminal.Choices();
                    if(item.terminalOverride!=null && !paths.Contains(item.terminalOverride,LocalApp.Comparer)) paths.Add(item.terminalOverride);
                    var pick=Choice(new[]{"跟随默认终端"}.Concat(paths.Select(Terminal.Name)),
                        1+paths.FindIndex(p=>LocalApp.Comparer.Equals(p,item.terminalOverride)),i=>{
                            RecordEdit();item.terminalOverride=i==0?null:paths[i-1];Changed();
                        },211);
                    right.Children.Add(Gap(Line(pick,Gap(Button("自定义…",()=>{
                        var dlg=new OpenFileDialog{Filter="本机终端|*.exe"};
                        if(dlg.ShowDialog(this)==true && LocalApp.Canonical(dlg.FileName)!=null){
                            RecordEdit();item.terminalOverride=dlg.FileName;Changed();Render();
                        }
                    }),0,6)),7));
                }
            } else if (item.kind == "window") {
                WindowPicker(right, item);
            } else if (!item.UsesBrowser) {
                string help = item.kind == "screenshot" ? "拖动选择屏幕区域，截图将保存到桌面。" :
                    item.kind == "captureClipboard" ? "框选后按 Ctrl+V 粘贴，桌面不留文件。" :
                    item.kind == "color" && group == null ? "松键按偏好格式复制颜色，停留可选 HEX、RGB、HSL 或最近颜色。" :
                    item.kind == "clipboard" && group == null ? "松键打开历史，停留可选纯文本粘贴或智能粘贴。" :
                    item.kind == "group" ? "先指向分区，待外圈出现后向外移动。" :
                    item.kind == "unassigned" ? "此动作已停用，请从上方列表重新绑定。" : "松开触发键时运行当前动作。";
                right.Children.Add(Gap(Label(help, 12, Paint.Muted), 11));
            }
            right.Children.Add(Gap(Label("显示名称", 13, Paint.Muted), 12));
            var field = Input(item.name, text => {
                if (text == item.name) return;
                RecordEdit("name");
                item.name = text; dial.InvalidateVisual(); Changed();
            }, 314);
            field.LostKeyboardFocus += (s, e) => history.EndTyping();
            field.MaxLength = 48;
            right.Children.Add(Gap(field, 8));
            if (item.children != null) {
                var valid=item.children.Where(c=>c.kind!="unassigned").ToList();
                right.Children.Add(Gap(Label("松键动作",13,Paint.Muted),10));
                right.Children.Add(Gap(Choice(new[]{"无，仅展开菜单"}.Concat(valid.Select(c=>c.Label)),
                    valid.IndexOf(item.Primary)+1, i=>{
                        RecordEdit();item.primaryId=i==0?null:valid[i-1].id;if(i==0)item.noDwell=false;Changed();Render();
                    },314),6));
                if(item.Primary!=null){
                    var enable=new CheckBox{Content="停留展开二级菜单",IsChecked=!item.noDwell};
                    enable.Click+=(s,e)=>{RecordEdit();item.noDwell=enable.IsChecked!=true;Changed();};
                    right.Children.Add(Gap(enable,9));
                }
                right.Children.Add(Gap(Button("编辑二级轮盘", () => { group = item; selected = 0; Render(); }, true), 16));
            } else if(group==null && item.kind!="unassigned") {
                right.Children.Add(Gap(Button(WheelMenus.BuiltIn(item,model.tools)?"自定义二级菜单":"添加二级菜单",()=>{
                    RecordEdit();Items[selected]=WheelMenus.WithMenu(item);Changed();Render();
                }),10));
                if (item.kind == "captureClipboard")
                    right.Children.Add(Gap(Button("将屏幕取色加入截图菜单", () => {
                        RecordEdit(); Items[selected] = WheelMenus.WithMenu(item, true); Changed(); Render();
                    }), 6));
            }
            void ChangeIcon(string mode, string id = null, string symbol = "")
            {
                RecordEdit(); item.iconMode = mode; item.customIconId = id; item.symbol = symbol;
                Changed(); Render();
            }
            var reset = Button("默认图标", () => ChangeIcon(null));
            right.Children.Add(Gap(Line(Label("图标", 13, Paint.Muted), Gap(reset, 0, 195)), 11));
            right.Children.Add(Gap(Line(Button("原生", () => ChangeIcon("native"), item.iconMode == "native"),
                Button("极简", () => ChangeIcon("minimal"), item.iconMode == "minimal"),
                Button("自定义…", () => DesktopTools.Guard(() => {
                    var picker = new OpenFileDialog { Filter = "图片或应用图标|*.png;*.jpg;*.jpeg;*.ico;*.exe" };
                    if (picker.ShowDialog(this) == true) ChangeIcon("custom", SectorIcons.Import(picker.FileName));
                }), item.iconMode == "custom")), 6));
            var icons = new UniformGrid { Columns = 6 };
            foreach (var entry in Paint.Symbols) {
                var key = entry.Key;
                var icon = Button(entry.Value, () => { ChangeIcon("minimal", null, key); },
                    item.symbol == key, 47);
                icon.FontFamily = new FontFamily("Segoe MDL2 Assets");
                icon.FontSize = 16;
                icon.ToolTip = key;
                icon.Margin = new Thickness(0, 4, 0, 0);
                icons.Children.Add(icon);
            }
            right.Children.Add(icons);

            right.Children.Add(Gap(Label("调整布局  ·  " + Items.Count + " / 8", 13, Paint.Muted), 16));
            var add = Button("＋ 添加分区", () => {
                if (Items.Count >= 8) return;
                RecordEdit();
                Items.Add(new Sector("unassigned")); selected = Items.Count - 1; Changed(); Render();
            }, false, 100, 6);
            var duplicate = Button("复制分区", DuplicateSector, false, 100, 6);
            duplicate.ToolTip = "沿顺时针方向插入副本，包含所有子分区 (Ctrl+D)";
            var remove = Button("移除分区", () => {
                if (Items.Count <= 3) return;
                if (!Confirm("从轮盘中移除「" + item.Label + "」" + (item.children == null ? "" : "和全部子分区") + "？")) return;
                RecordEdit();
                Items.RemoveAt(selected); selected = Math.Min(selected, Items.Count-1); Changed(); Render();
            }, false, 100, 6);
            EnableTool(add, Items.Count < 8);
            EnableTool(duplicate, Items.Count < 8);
            EnableTool(remove, Items.Count > 3);
            right.Children.Add(Gap(Line(add, Gap(duplicate, 0, 7), Gap(remove, 0, 7)), 8));
            var last = Line(Button("重命名", Rename), Gap(Button("应用规则", ShowRules), 0, 7));
            if (model.Active != model.DefaultProfile)
                last.Children.Add(Gap(Button("设为默认", () => SetDefault(model.Active), true), 0, 7));
            right.Children.Add(Gap(last, 16));
        }

        internal void ShowPreferences() { page = Page.Preferences; Render(); }

        private void TerminalChoice(StackPanel right)
        {
            var paths = Terminal.Choices();
            string current = model.terminalPath ?? paths.FirstOrDefault();
            int selectedIndex = paths.FindIndex(p => LocalApp.Comparer.Equals(p, current));
            if (selectedIndex < 0 && current != null) {
                selectedIndex = paths.Count;
                paths.Add(current);
            }
            var picker = Choice(paths.Select(Terminal.Name), selectedIndex, i => {
                model.terminalPath = paths[i];
                Changed(); Render();
            }, 208);
            picker.ToolTip = current;
            var browse = Button("自定义…", () => {
                var dialog = new OpenFileDialog { Title = "选择终端程序", Filter = "终端程序 (*.exe)|*.exe" };
                modal = true;
                try {
                    if (dialog.ShowDialog(this) != true) return;
                    var path = LocalApp.Canonical(dialog.FileName);
                    if (path == null || !File.Exists(path)) { Note("请选择本机的终端程序 (.exe)。"); return; }
                    model.terminalPath = path;
                    Changed(); Render();
                } finally { modal = false; }
            }, false, 98);
            right.Children.Add(Gap(Label("默认终端", 13, Paint.Muted), 18));
            right.Children.Add(Gap(Line(picker, Gap(browse, 0, 8)), 8));
            right.Children.Add(Gap(Body(File.Exists(current) ? "轮盘、插件和工作流共用此终端。" : "找不到终端程序，请重新选择。"), 6));
        }

        private void GestureControls(StackPanel right)
        {
            right.Children.Add(Gap(Label("触发键", 13, Paint.Muted), 28));
            right.Children.Add(Gap(Choice(triggers, model.trigger, i => { probeResult = ""; model.trigger = i; Changed(); Render(); }, 314), 8));
            if (TriggerBinding.IsMouse(model.trigger))
                right.Children.Add(Gap(Body("启用时独占此键，包括短按。按住修饰键再点击可透传，暂停监听可恢复原功能。"), 8));
            else if (model.trigger >= 3)
                right.Children.Add(Gap(Body("请使用左侧修饰键。组合键可能与系统输入法或应用快捷键冲突，建议先试用。"), 8));
            var quickHint = Body(WheelMotion.FlickHint(model.size, model.delay));
            AddSlider(right, "按住时长", model.delay, 100, 600, 10, "ms", x => {
                if (model.delay != x) probeResult = "";
                model.delay = x;
                quickHint.Text = WheelMotion.FlickHint(model.size, model.delay);
            });
            AddSlider(right, "轮盘直径", model.size, 260, 440, 10, "DIP", x => {
                model.size = x;
                quickHint.Text = WheelMotion.FlickHint(model.size, model.delay);
            });
            var quick = new CheckBox { Content = "快速划选", IsChecked = model.quickFlick, FontSize = 13 };
            quick.Click += (s, e) => { model.quickFlick = quick.IsChecked == true; Changed(); };
            right.Children.Add(Gap(quick, 18));
            right.Children.Add(Gap(quickHint, 6));
            AddSlider(right, "子菜单停留", model.dwellMs, 100, 600, 10, "ms", x => model.dwellMs = x);
            var continuous = new CheckBox { Content = "连续划选", IsChecked = RustCore.Enabled && model.continuous,
                IsEnabled = RustCore.Enabled, FontSize = 13 };
            var tuning = new StackPanel { Visibility = continuous.IsChecked == true ? Visibility.Visible : Visibility.Collapsed };
            continuous.Click += (s, e) => {
                model.continuous = continuous.IsChecked == true;
                tuning.Visibility = model.continuous ? Visibility.Visible : Visibility.Collapsed;
                Changed();
            };
            right.Children.Add(Gap(continuous, 18));
            right.Children.Add(Gap(Body(RustCore.Enabled
                ? "划向分组后转弯选择子项，松开执行。回到圆心取消。靠近屏幕边缘时请停留展开。"
                : "连续划选需要 Rust 版本。当前使用停留展开。"), 6));
            if (RustCore.Enabled) {
                right.Children.Add(tuning);
                AddSlider(tuning, "最小转角", model.turnAngle, 35, 90, 5, "°", x => model.turnAngle = x);
                AddSlider(tuning, "转向距离", model.turnDistance, 24, 80, 2, "DIP", x => model.turnDistance = x);
            }
            var help = Label("点击「试用轮盘」后移动鼠标并点击分区，不会实际运行。真实使用时按住触发键，松开执行。回到圆心或按 Esc 取消。", 13, Paint.Muted);
            help.TextWrapping = TextWrapping.Wrap; help.LineHeight = 22;
            right.Children.Add(Gap(help, 15));
        }

        private void AddSlider(StackPanel right, string title, int value, int min, int max, int step, string unit, Action<int> set)
        {
            var label = Label(title + "    " + value + " " + unit, 13, Paint.Muted);
            var slider = new Slider { Minimum = min, Maximum = max, TickFrequency = step, IsSnapToTickEnabled = true, Value = value };
            slider.ValueChanged += (s, e) => {
                int number = (int)slider.Value;
                label.Text = title + "    " + number + " " + unit;
                set(number); Changed();
            };
            right.Children.Add(Gap(label, 26)); right.Children.Add(Gap(slider, 10));
        }

        private static void EnableTool(Button button, bool enabled)
        {
            button.IsEnabled = enabled;
            button.Opacity = enabled ? 1 : .42;
        }

        private void RefreshHistory()
        {
            if (undoButton == null) return;
            EnableTool(undoButton, history.CanUndo);
            EnableTool(redoButton, history.CanRedo);
        }

        private void RecordEdit(string field = null)
        {
            history.Record(model.Active, group, selected, field);
            RefreshHistory();
        }

        private void EditorKey(object sender, KeyEventArgs e)
        {
            if (Keyboard.FocusedElement is DesktopTools.ChordBox) return;
            if (!modal && !previewing && e.Key == Key.OemComma && Keyboard.Modifiers == ModifierKeys.Control) {
                ShowPreferences(); e.Handled = true; return;
            }
            if (page == Page.Preferences && e.Key == Key.F && Keyboard.Modifiers == ModifierKeys.Control) {
                preferenceQuery?.Focus(); preferenceQuery?.SelectAll(); e.Handled = true;
                return;
            }
            if (page != Page.Editor || modal || previewing || !IsActive) return;
            if (dial?.IsMouseCaptured == true) {
                if (e.Key == Key.Escape) { dial.CancelDrag(); e.Handled = true; }
                return;
            }
            if (Keyboard.Modifiers != ModifierKeys.Control || Keyboard.FocusedElement is TextBox ||
                Keyboard.FocusedElement is ComboBox || Keyboard.FocusedElement is ComboBoxItem) return;
            switch (e.Key) {
                case Key.Z: RestoreEdit(false); break;
                case Key.Y: RestoreEdit(true); break;
                case Key.D: if (!e.IsRepeat) DuplicateSector(); break;
                default: return;
            }
            e.Handled = true;
        }

        private void RestoreEdit(bool redo)
        {
            if (!history.Restore(model.Active, ref group, ref selected, redo)) return;
            Changed(); Render();
            Note(redo ? "已重做分区编辑" : "已撤销分区编辑");
        }

        private void DuplicateSector()
        {
            if (!history.Duplicate(model.Active, group, ref selected)) { Note("每层最多 8 个分区"); return; }
            Changed(); Render();
            Note("已复制到第 " + (selected + 1) + " 个分区，可独立修改名称和动作");
        }

        private void Move(int delta) => Swap(selected, (selected + delta + Items.Count) % Items.Count);

        private void Swap(int from, int to)
        {
            if (!history.Swap(model.Active, group, ref selected, from, to)) return;
            Changed(); Render();
        }

        private bool Confirm(string text)
        {
            modal = true;
            try { return MessageBox.Show(this, text, "Vekori", MessageBoxButton.OKCancel, MessageBoxImage.Question) == MessageBoxResult.OK; }
            finally { modal = false; }
        }

        private void Browse(Sector item)
        {
            string path = null;
            modal = true;
            try {
                if (item.kind == "application") {
                    var file = new OpenFileDialog { Filter = "可执行程序|*.exe" };
                    if (file.ShowDialog(this) == true) path = file.FileName;
                } else using (var folder = new Forms.FolderBrowserDialog()) {
                    if (folder.ShowDialog() == Forms.DialogResult.OK) path = folder.SelectedPath;
                }
            } finally { modal = false; }
            if (path == null || path == item.target) return;
            RecordEdit();
            item.target = path;
            Changed(); Render();
        }

        public void Preview()
        {
            if (previewing) return;
            previewing = true;
            var pop = new Overlay(model.Active.actions, model, true, audio, picked => {
                previewing = false; Note(picked == null ? "已取消试用" : "试用「" + picked.Label + "」，未执行动作");
            });
            pop.Show();
        }

        private void Rename()
        {
            var box = Input(model.Active.name, _ => {}, 310);
            var dialog = new Window { Title = "重命名方案", Owner = this, WindowStartupLocation = WindowStartupLocation.CenterOwner,
                ResizeMode = ResizeMode.NoResize, Width = 385, Height = 185, Content = new StackPanel {
                    Margin = new Thickness(23), Children = { box }
                } };
            box.SelectAll();
            ((StackPanel)dialog.Content).Children.Add(Gap(Button("保存", () => {
                var value = box.Text.Trim();
                if (value.Length == 0 || !ProfileText.Fits(value, ProfileText.NameLimit)) {
                    MessageBox.Show(dialog, "请输入有效的方案名，最多 24 个字符。组合表情可能占多个字符。", "重命名方案");
                    return;
                }
                if (model.profiles.Any(p => p != model.Active &&
                    StringComparer.OrdinalIgnoreCase.Equals(p.name.Normalize(), value.Normalize()))) {
                    MessageBox.Show(dialog, "此名称已被使用。", "重命名方案");
                    return;
                }
                model.Active.name = value; dialog.DialogResult = true;
            }, true), 16));
            modal = true;
            try { if (dialog.ShowDialog() == true) Reset(); } finally { modal = false; }
        }

        public void Import()
        {
            modal = true;
            try {
                var file = new OpenFileDialog { Filter = "场景或轮盘配置|*.json", Title = "导入场景或轮盘" };
                if (file.ShowDialog(this) != true) return;
                if (new FileInfo(file.FileName).Length > Archive.Limit) throw new InvalidDataException("文件过大。");
                PreviewImport(ImportDraft.Parse(ImportDraft.Utf8.GetString(File.ReadAllBytes(file.FileName)), model, true));
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "导入失败"); }
            finally { modal = false; }
        }

        private bool PreviewProfile(ImportDraft draft)
        {
            var profile = draft.Wheel;
            var text = new StringBuilder(draft.Summary + "\n「" + profile.name + "」不会替换默认轮盘或执行动作。\n");
            text.AppendLine();
            foreach (var item in profile.All)
                text.AppendLine("• " + item.Label + "  ·  " + Sector.Titles[item.kind] + "  " + item.target);
            var details = new TextBox { Text = text.ToString(), IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
                Height = 290, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(12) };
            var confirm = new Window { Owner = this, Title = "导入预览", Width = 480, Height = 425, ResizeMode = ResizeMode.NoResize,
                WindowStartupLocation = WindowStartupLocation.CenterOwner };
            var column = new StackPanel { Margin = new Thickness(20) };
            column.Children.Add(details);
            var cancel = Button("取消", () => confirm.DialogResult = false);
            cancel.IsCancel = true;
            column.Children.Add(Gap(Line(cancel,
                Gap(Button("导入副本", () => confirm.DialogResult = true, true), 0, 8)), 15));
            confirm.Content = column;
            return confirm.ShowDialog() == true;
        }

        public void Export()
        {
            modal = true;
            try {
                byte[] data = Archive.Export(model.Active);
                var file = new SaveFileDialog { Filter = "Vekori 方案|*.json", FileName = "Vekori-profile.json",
                    Title = "导出跨平台方案 · 网址会保留，请勿分享敏感信息" };
                if (file.ShowDialog(this) == true) {
                    File.WriteAllBytes(file.FileName, data);
                    Note("已导出跨平台方案。非通用路径和程序将显示为待配置。");
                }
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "导出失败"); }
            finally { modal = false; }
        }
    }
}
