# OrbitRing

OrbitRing is a radial launcher for macOS 14+ and Windows 10/11. Both interfaces are in Simplified Chinese. Windows is a preview, and Linux is planned.

The five-sector layout starts at the top and runs clockwise through Terminal, Capture Selection, Browser, Home and Downloads. Release on the upper-right camera, drag to select a region, then press **⌘V** or **Ctrl+V** to paste. No desktop file is created. Choose **截图存桌面** to save a PNG instead.

Existing profiles retain their layout and capture destinations. OrbitRing 2.0 or later can [import the five-sector layout](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Five.orbitring.json) as a separate profile. Select **设为默认** to use it globally.

![OrbitRing editor](Editor.png)

## Build and run

[macOS DMG](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-macOS-universal.dmg) · [Windows portable ZIP](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-Windows-portable.zip) · [Latest release and checksums](https://github.com/powerless520/OrbitRing/releases/latest)

### Windows preview

Extract the entire ZIP and run `OrbitRing.exe` alongside its config file. Requires .NET Framework 4.8 or later. This portable build is unsigned. Hold **left Alt** for 220 ms, point, then release. Return to the center or use Esc to cancel. Double-click the tray icon to reopen the editor. Right-click it to pause or quit.

Windows supports editable profiles, nested wheels, regional screenshots on the pointer's display, folders, terminal, programs, browsers, URLs, Recycle Bin, window layouts, visual themes and custom sounds. Selection tools, clipboard history and key sending are currently Mac-only.

Choose **轮盘方案** to manage profiles and per-app rules. Select a profile and use **添加应用** to bind a local executable. Full paths distinguish apps with the same filename. Pick **在此应用中停用** to exclude an app, or remove its rule to follow the default. If the foreground executable cannot be identified while rules are configured, the gesture is cancelled. The previously selected profile becomes the default when upgrading from 2.0. Editing or importing a profile no longer changes the default. Use **设为默认** or the tray menu to change it.

The Windows browser and website actions support the OS default or a registered browser per sector. Refresh after installation. If the selected browser is unavailable, the action will stop instead of switching browsers. Rules and executable paths stay local.

![Windows preview](Windows.png)

![Windows app rules](WindowsRules.png)

### Background activity and autosave

Wheel settings take effect immediately. Both apps group rapid edits into one background save after about 250 ms of inactivity. Continuous editing triggers a save roughly once per second. Closing the editor submits any pending changes. Normal shutdown waits for the final write.

With quick flicks off and a hold delay of at least 200 ms, Windows checks the last input timestamp to detect inactivity. After about 30 seconds of inactivity, the trigger polling interval increases from 32 to 64 ms. The first hold may take slightly longer to detect. Active holds and quick flicks keep their 16 ms interval.

Windows releases page controls when you close the editor and stops trigger polling on session lock or sleep. Mac backs off permission retries to about 30 seconds. After granting Input Monitoring access, return to OrbitRing or open its menu to recheck immediately.

On Windows, replacing settings preserves the previous version in `%LOCALAPPDATA%\OrbitRing\settings.json.bak`. If the main file is missing or damaged, OrbitRing offers to restore a usable backup at startup. If the files are damaged and no backup works, you can start with defaults. Choose **否** to quit without changing any files. After recovery, unreadable files are kept with a `.corrupt-` marker in their names.

### Quick flicks and edge behavior

On Mac and Windows, enable **偏好设置 → 快速划选** to flick toward an action and release before the hold delay ends. It is off by default. Try the upper-left direction in the default five-sector layout to open Downloads. Submenus still need a 250 ms hover.

Small movements across a sector boundary keep the current highlight. Move farther to switch, or return to the center to cancel immediately. Near a display edge, hold normally and aim inside the repositioned wheel. Releasing outside a shifted wheel cancels the action.

For a submenu, hover inside the parent sector continuously for 250 ms. The arc around the center follows the selected child. A small buffer prevents accidental reselection as you release near the center. If the center reads **待配置**, releasing cancels without opening an error dialog. Use **定位待配置** in the profile editor to assign a local action.

### Workflow plugins

On macOS or Windows, select a wheel sector, open **插件 → 导入文件**, then choose [Desk](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Desk.plugin.json). Review all steps and URLs before installing. Enable the plugin and click **绑定当前分区** next to **下载工作区**. Trigger the sector to open Downloads, wait 350 ms and open a terminal there. **停止工作流** in the menu bar or tray cancels the remaining steps.

[Developer](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Developer.plugin.json) includes a workflow that launches your editor and opens a terminal in Documents. Choose a local application for `editor` first. Its other workflow opens the repository and issue tracker.

In v2.4, **新建** or **新建插件** opens a visual editor. Add actions in the sidebar and steps on the right. Drag a row number or use the arrows to reorder steps. The footer identifies invalid parameters. Use **编辑 JSON** for source editing. Existing v2.3 files remain compatible.

**逐步试运行** displays the target before each step. **运行第 N 步** actually runs that step. Choose **跳过** to skip it or **返回编辑** to return to the draft. Apps selected for a trial are used only for that step. **预览步骤** shows the entire plugin for review before installation.

![Visual workflow editor on Windows](WindowsWorkflow.png)

Plugins combine built-in actions only. Installation and replacement leave plugins disabled. Replacement clears local app bindings. Plugin exports include URLs and omit local bindings. Profile exports keep plugin sectors as placeholders. See the [authoring guide in Chinese](Plugins.md), [JSON Schema](OrbitRingPlugin.schema.json) and [examples](../Shared/Plugins).

### Share a theme

Open **外观动效** on Mac or Windows. Choose **导出主题** to save a theme, or **导入主题** to preview and replay one before you apply it. Both platforms accept the same `.theme.json` files up to 16 KB. Appearance, highlight color, opacity, entrance animation and the built-in tone travel together. Local audio clips, volume, mute state, trigger keys and profiles stay unchanged.

Try [Polar Night](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/PolarNight.theme.json) or [Rose Glass](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/RoseGlass.theme.json). Windows uses translucent layers for glass, while macOS uses system compositing. On Windows choose **自定义音效** to import 16-bit PCM WAV clips of up to 2 MB. Hover clips are limited to 0.5 seconds, other clips to 2 seconds.

![Windows neon wheel](WindowsNeon.png)

### Portable profiles and updates

Portable profiles allow 24 Unicode scalars for the profile name and 128 each for sector names and icon hints. Both platforms count after NFC normalization and preserve the original spelling. For example, 😀 counts as one scalar and 👩‍💻 counts as three.

Use **导出方案 → 跨平台** on Mac, or **导出** on Windows. Import a JSON copy on the other system and review it. Standard home, Desktop, Documents and Downloads paths map to the destination system. Machine-specific paths and unsupported actions become inactive **待配置** slots. Check names and URLs before sharing. [Five-sector profile](../Shared/Five.orbitring.json).

On either platform, select **定位待配置** to jump to unresolved sectors, including nested ones. Rebinding keeps custom names and icon hints. Click **检查更新** in the editor or system menu to check GitHub's latest stable version. Nothing is downloaded or installed automatically.

### macOS

With Xcode or Swift 5.9+ command line tools installed, run these commands.

```sh
git clone https://github.com/powerless520/OrbitRing.git
cd OrbitRing
./build.sh
open OrbitRing.app
```

If you have a universal DMG, open it and drag OrbitRing to Applications. Quit any older copy first. Local builds use ad hoc signing and are not notarized. If macOS blocks a downloaded binary, review and build the source locally.

## Getting started on macOS

1. Choose **试用轮盘** to practice without running actions. Hold Option, point, and release. You can also click a sector.
2. Choose **启用全局快捷键** to enable global use. Grant Input Monitoring in System Settings, then relaunch if prompted. Screen capture requires separate permission only if you use screenshot actions.
3. Hold Option for about 220 ms and move toward a sector. Release to run it. Return to the center or press Escape to cancel. Mouse clicks still reach the app underneath.
4. Select a sector to change its action. Drag sectors to swap them, or drop an application or folder from Finder. Choose **二级轮盘** to create a submenu. Hover over its parent for 250 ms and move outward to choose an item.
5. Use **轮盘方案** to create profiles and assign apps. In **偏好设置**, adjust the trigger, size, sounds, and optional flick and haptic feedback.
6. Use **导出方案** to save a single profile as JSON. Review paths, URLs and Shortcut names before sharing. **导入方案** previews the actions and adds a new copy without assigning it to apps or changing the default. Switch the default from the menu bar.
7. With the target app in front, open OrbitRing in the menu bar and choose **当前应用** to pin a profile, disable OrbitRing in that app or follow the global default.

## Window management

Create a **窗口管理** profile and set it as the default or assign it to a specific app. You can also choose **窗口管理** as a sector action and pick any of the 13 layouts. Preview uses a sample frame and does not move any window.

![Window layout editor](WindowLayouts.png)

Grant Accessibility access for real window moves. Focus the target window, hold the trigger, check the highlighted area, then release. The preset puts Maximize at the top, left and right halves on the sides, and quarters on the diagonals. Hover over **更多** at the bottom to center, move to another display or restore the previous frame. Top and bottom halves are also available in the editor.

Maximize fills the available desktop without entering macOS full screen. Extended displays are ordered left to right, then top to bottom. Some apps enforce minimum sizes or do not support resizing. Full-screen windows and dialogs are unsupported. Restore history is kept in memory for up to 32 windows and is never exported. Profiles with layout actions require v1.9.0 or later.

## Selected text tools

In **效率工具 → 划词工具**, try a sample or enter text manually. Turn on **选中文字时使用划词轮盘** and grant Accessibility access to use the selection wheel in other apps. Select text, hold the trigger, point and release to preview. Apps that do not expose a selection keep the regular wheel. App exclusions still apply.

Case conversion, JSON formatting and Unix timestamp conversion run locally. Input is limited to 64 KB. Formatting preserves number spellings, order and string escapes. System translation is available on supported macOS 14.4+ systems when built with a Swift 6 toolchain and the Translation framework. Google Translate and web searches open only after you click the corresponding web button. The original text is included in the URL and may appear in browser history. Do not submit sensitive data.

Automatic selection is off by default. OrbitRing requests selected text only when invoking the wheel, never simulates Copy, and does not store selected text in profiles. The automatic selection preference is local. Profiles with the text tools action require v1.8.0 or later.

## Productivity tools

Open **效率工具** to manage favorites, recent files, clipboard history and launch at login. You can use these tools from the menu bar, add them to any sector, or create a **日常效率** profile and make it the default. In the floating panel, type to filter, use the arrow keys and Return to choose, and press Escape to dismiss.

- **收藏夹** stores up to 100 local file, folder, app and HTTP(S) links. Removing a favorite does not delete the original.
- **最近文件** queries Spotlight on demand for up to 30 indexed files used in the past 30 days under Desktop, Documents and Downloads.
- **剪贴板历史** is off by default. After opt-in it retains up to 20 new plain-text entries in memory, up to 16 KB each. Choosing an entry copies it back without pasting. Turning the feature off, sleeping, switching sessions or quitting clears the history. Concealed and transient markers are respected, but unmarked sensitive text may be retained.
- **登录时启动** uses macOS Login Items. Install the app in Applications first, and approve it in System Settings if prompted.

None of these lists or switches are included in profile exports. Profiles with these actions require v1.7.0 or later.

## Themes, motion and sounds

Open **外观动效** for Classic, Frosted Glass, Neon or Graphite. Use the multicolor plus button to pick a custom accent. Glass has an opacity slider. Choose Pop, Fade, Spin or Off and replay the entrance animation at 80–320 ms. The wheel respects the system’s Reduce Motion and Reduce Transparency preferences. Themes apply to all profiles and both levels.

![OrbitRing in neon](Theme-neon.png)

Choose **自定义音效** to import, preview, or reset individual sounds for opening, moving between sectors, confirming and cancelling. Each clip must be at most 2 MB. Hover sounds can be up to 0.5 seconds long and other sounds up to 2 seconds. Files are copied into the local Application Support folder. Exported profiles contain neither sound data nor the source paths.

## Assign a keyboard shortcut

Pick **按下快捷键** in the action menu, click **录制**, press a combination and click **保存快捷键**. Escape cancels. A new **文本编辑** profile provides Copy, Paste, Find, Select All, Undo and Redo. Bind it to an app or set it as the default before using it.

Preview and recording do not require Accessibility permission. Sending a chord to another app requires Accessibility under System Settings → Privacy & Security. The hub displays the combination before release. OrbitRing cancels if it cannot verify the original focused window, or if the trigger is still held after half a second. System shortcuts and some protected windows may not respond. Labels reflect US physical key positions. Profiles with keyboard actions require v1.5.0 or later.

## Choose a browser

Set the action to **打开浏览器** to launch an installed browser, or choose **打开网址** and use the picker next to the URL label. Each sector can follow the system default (**跟随系统**) or use a specific browser such as Safari or Chrome. OrbitRing never changes the macOS default. If the selected app is missing, OrbitRing asks you to choose again instead of sending the URL to another browser.

Existing Safari shortcuts retain Safari. New browser sectors follow the system unless you choose an override. Profiles that include a browser action or an explicit browser selection require OrbitRing 1.4.0 or later.

The global listener does not record typed characters. Only the focused recorder reads a physical key code, and only a saved combination persists. OrbitRing checks window identity for keyboard actions without reading window text. It does not upload your settings. Websites, applications, and Shortcuts you choose to run have their own behavior.

Run `swift test` for automated checks or `./Scripts/package-macos.sh` to build a universal disk image and checksum in `dist/`.

## Open source

OrbitRing is licensed under the [MIT License](../LICENSE). Copyright (c) 2026 powerless520. Keep the copyright and permission notices with copies or substantial portions of the software. The license is included in the app and disk image.

[Contributing](../CONTRIBUTING.md) · [Report an issue](https://github.com/powerless520/OrbitRing/issues/new/choose)
