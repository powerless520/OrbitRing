using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace OrbitRing
{
    internal sealed partial class Studio
    {
        internal void ShowAppearance() { page = Page.Appearance; Render(); }
        internal void ShowAudio() { page = Page.Audio; Render(); }

        private void Repaint(bool play = false)
        {
            Changed();
            Render();
            if (play) DialStyle.Animate(dial, model.look);
        }

        private void Appearance(StackPanel right)
        {
            var look = model.look;
            var header = Line(Label("轮盘主题", 19, Paint.Dark, true), Gap(Button("恢复默认外观", () => {
                model.look = new ThemeSpec { soundTheme = look.soundTheme };
                Repaint(true);
            }), 0, 107));
            right.Children.Add(header);
            var gallery = new UniformGrid { Columns = 2, Rows = 2 };
            foreach (var pair in ThemeSpec.Styles) {
                var style = look.Copy();
                style.theme = pair.Key;
                bool selectedStyle = look.theme == style.theme;
                var tile = Button("", () => { look.theme = style.theme; Repaint(true); }, false, 152);
                tile.Height = 92;
                tile.Margin = new Thickness(0, 4, 0, 4);
                tile.Background = DialStyle.Backdrop(style.theme);
                tile.BorderBrush = selectedStyle ? Paint.Accent : Paint.Ink("#DDDDE9");
                var label = Label((selectedStyle ? "✓  " : "") + pair.Value, 12, style.IsDark ? Paint.White : Paint.Dark, true);
                label.HorizontalAlignment = HorizontalAlignment.Center;
                tile.Content = new StackPanel {
                    Children = {
                        new Dial(Profile.Default().actions, 52, false, "", style) {
                            IsHitTestVisible = false, Selected = 0, HorizontalAlignment = HorizontalAlignment.Center
                        }, Gap(label, 2)
                    }
                };
                gallery.Children.Add(tile);
            }
            right.Children.Add(Gap(gallery, 8));

            var colors = Line(Label("高亮色", 13, Paint.Muted));
            foreach (var item in ThemeSpec.Colors) {
                string key = item.Key;
                var swatch = Button("", () => {
                    look.tint = key; look.customRGB = null; Repaint();
                }, true, 34, 2);
                swatch.Height = 30;
                swatch.Content = Label(look.tint == key && !look.customRGB.HasValue ? "✓" : "", 14, Paint.White, true);
                swatch.Background = new LinearGradientBrush(Paint.Color("#" + item.Value[0].ToString("X6")),
                    Paint.Color("#" + item.Value[1].ToString("X6")), 60);
                swatch.BorderBrush = Brushes.Transparent;
                swatch.ToolTip = "#" + item.Value[1].ToString("X6");
                colors.Children.Add(Gap(swatch, 0, 7));
            }
            var custom = Button(look.customRGB.HasValue ? "已选" : "自选", ChooseColor);
            custom.ToolTip = look.ColorText;
            if (look.customRGB.HasValue) {
                custom.Background = Paint.Ink(look.ColorText);
                custom.Foreground = new DialStyle(look).AccentText;
            }
            colors.Children.Add(Gap(custom, 0, 7));
            right.Children.Add(Gap(colors, 10));

            if (look.theme == "glass")
                ThemeSlider(right, "不透明度", look.frostPercent, 38, 92, 1, "%", v => {
                    look.frostPercent = v; dial.InvalidateVisual();
                });
            var motions = ThemeSpec.Motion.Keys.ToList();
            var selector = Choice(motions.Select(key => ThemeSpec.Motion[key]), motions.IndexOf(look.motion), i => {
                look.motion = motions[i]; Repaint(true);
            }, 148);
            var replay = Button("重播", () => DialStyle.Animate(dial, look));
            replay.IsEnabled = look.motion != "off" && SystemParameters.ClientAreaAnimation && !SystemParameters.HighContrast;
            replay.Opacity = replay.IsEnabled ? 1 : .45;
            right.Children.Add(Gap(Line(Label("唤出动效", 13, Paint.Muted),
                Gap(selector, 0, 20), Gap(replay, 0, 15)), 15));
            if (look.motion != "off")
                ThemeSlider(right, "动效时长", look.durationMS, 80, 320, 10, " ms", v => look.durationMS = v);

            right.Children.Add(Gap(Button("自定义音效  ·  " + ThemeSpec.Sounds[look.soundTheme], ShowAudio, true), 19));
            right.Children.Add(Gap(Label("外观对本机所有轮盘生效。主题文件不包含方案。", 12, Paint.Muted), 12));
        }

        private void ThemeSlider(StackPanel panel, string title, int value, int min, int max, int step,
                                 string unit, Action<int> set)
        {
            var caption = Label(title, 13, Paint.Muted);
            caption.Width = 76;
            var number = Label(value + unit, 12, Paint.Muted);
            var slider = new Slider { Minimum = min, Maximum = max, TickFrequency = step, IsSnapToTickEnabled = true,
                Value = value, Width = 165, VerticalAlignment = VerticalAlignment.Center };
            slider.ValueChanged += (s, e) => {
                int v = (int)slider.Value; set(v); number.Text = v + unit; Changed();
            };
            panel.Children.Add(Gap(Line(caption, slider, Gap(number, 0, 14)), 13));
        }

        private void ChooseColor()
        {
            modal = true;
            try {
                using (var picker = new Forms.ColorDialog {
                    FullOpen = true, AnyColor = true,
                    Color = System.Drawing.Color.FromArgb(unchecked((int)0xff000000) | model.look.ColorValue)
                }) {
                    if (picker.ShowDialog() != Forms.DialogResult.OK) return;
                    model.look.customRGB = picker.Color.ToArgb() & 0xffffff;
                    Repaint();
                }
            } finally { modal = false; }
        }

        private void SoundEditor(StackPanel right)
        {
            right.Children.Add(Line(Label("自定义音效", 19, Paint.Dark, true),
                Gap(Button("返回主题", ShowAppearance), 0, 117)));
            var enable = new CheckBox { Content = "启用音效", IsChecked = model.sound };
            enable.Click += (s, e) => { model.sound = enable.IsChecked == true; audio.ResetCache(); Repaint(); };
            right.Children.Add(Gap(enable, 15));

            var tones = ThemeSpec.Sounds.Keys.ToList();
            var selector = Choice(tones.Select(k => ThemeSpec.Sounds[k]), tones.IndexOf(model.look.soundTheme),
                i => { model.look.soundTheme = tones[i]; Repaint(); }, 213);
            right.Children.Add(Gap(Line(Label("内置音色", 13, Paint.Muted), Gap(selector, 0, 23)), 14));
            ThemeSlider(right, "音量", model.volume ?? 42, 0, 100, 1, "%", v => {
                model.volume = v;
                if (v == 0) audio.ResetCache();
            });

            string[] titles = { "唤出轮盘", "切换分区", "确认选择", "取消操作" };
            foreach (SoundSlot slot in Enum.GetValues(typeof(SoundSlot))) {
                bool replaced = audio.IsCustom(slot);
                var description = new StackPanel { Width = 103, VerticalAlignment = VerticalAlignment.Center };
                description.Children.Add(Label(titles[(int)slot], 13, Paint.Dark, true));
                description.Children.Add(Gap(Label(replaced ? "自定义 WAV" : ThemeSpec.Sounds[model.look.soundTheme], 11, Paint.Muted), 3));
                var play = Button("试听", () => audio.Play(slot));
                play.IsEnabled = model.sound && model.volume > 0;
                play.Opacity = play.IsEnabled ? 1 : .45;
                var row = Line(description, play, Gap(Button(replaced ? "替换" : "导入", () => ChooseClip(slot)), 0, 5));
                if (replaced) row.Children.Add(Gap(Button("恢复", () => {
                    try { audio.Restore(slot); Repaint(); }
                    catch (Exception ex) { Note("恢复失败 · " + ex.Message); }
                }), 0, 5));
                right.Children.Add(Gap(new Border { Background = Paint.Ink("#F5F5FC"), CornerRadius = new CornerRadius(10),
                    Padding = new Thickness(11), Child = row }, 9));
            }
            var note = Label("导入 16 位 PCM WAV，最大 2 MB。切换分区最长 0.5 秒，其他最长 2 秒。自定义声音仅保存在本机，优先于内置音色。", 12, Paint.Muted);
            note.TextWrapping = TextWrapping.Wrap; note.LineHeight = 19;
            right.Children.Add(Gap(note, 14));
        }

        private void ChooseClip(SoundSlot slot)
        {
            modal = true;
            try {
                var file = new OpenFileDialog { Filter = "16 位 PCM WAV|*.wav", Title = "选择短音效" };
                if (file.ShowDialog(this) != true) return;
                audio.Replace(slot, file.FileName);
                Repaint(); Note("音效已复制到本机。点「试听」检查效果。");
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "无法导入声音"); }
            finally { modal = false; }
        }

        private void ExportTheme()
        {
            modal = true;
            try {
                var dialog = new SaveFileDialog { Title = "导出外观和内置音色", Filter = "OrbitRing 主题|*.json",
                    FileName = "OrbitRing-" + model.look.theme + ".theme.json" };
                if (dialog.ShowDialog(this) == true) {
                    File.WriteAllBytes(dialog.FileName, model.look.Export());
                    Note("已导出主题。自定义音频、音量和轮盘方案均未包含。");
                }
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "导出失败"); }
            finally { modal = false; }
        }

        private void ImportTheme()
        {
            modal = true;
            try {
                var picker = new OpenFileDialog { Title = "导入主题", Filter = "OrbitRing 主题|*.json" };
                if (picker.ShowDialog(this) != true) return;
                var candidate = ThemeSpec.Read(picker.FileName);
                var dialog = new Window { Title = "预览主题", Owner = this, ResizeMode = ResizeMode.NoResize,
                    Width = 464, Height = 532, WindowStartupLocation = WindowStartupLocation.CenterOwner, FontFamily = Paint.Font };
                var panel = new StackPanel { Margin = new Thickness(24) };
                panel.Children.Add(Label(ThemeSpec.Styles[candidate.theme] + "   " + candidate.ColorText, 20, Paint.Dark, true));
                var preview = new Dial(model.Active.actions, 228, true, triggers[model.trigger], candidate) {
                    Selected = 0, IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Center
                };
                panel.Children.Add(Gap(new Border { Child = preview, CornerRadius = new CornerRadius(12),
                    Background = DialStyle.Backdrop(candidate.theme), Padding = new Thickness(8) }, 12));
                panel.Children.Add(Gap(Label("动效 · " + ThemeSpec.Motion[candidate.motion] + "     内置音色 · " +
                    ThemeSpec.Sounds[candidate.soundTheme], 13, Paint.Dark, true), 13));
                panel.Children.Add(Gap(Label("保留轮盘、应用规则、音量、静音和本地音频。", 13, Paint.Muted), 8));
                panel.Children.Add(Gap(Line(Button("取消", () => dialog.DialogResult = false),
                    Gap(Button("重播", () => DialStyle.Animate(preview, candidate)), 0, 8),
                    Gap(Button("应用主题", () => dialog.DialogResult = true, true), 0, 8)), 19));
                dialog.Content = panel;
                if (dialog.ShowDialog() != true) return;
                model.look = candidate; page = Page.Appearance; Repaint(true);
            } catch (Exception ex) { MessageBox.Show(this, ex.Message, "导入失败"); }
            finally { modal = false; }
        }
    }
}
