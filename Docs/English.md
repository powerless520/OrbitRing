<p align="center"><img src="Icon.png" width="104" alt="Vekori app icon"></p>
<h1 align="center">Vekori · 维刻</h1>
<p align="center"><strong>Start at your cursor. Choose a direction. Release to act.</strong></p>
<p align="center">An open-source gesture launcher for macOS and Windows · <a href="../README.md">简体中文</a> · <a href="../LICENSE">MIT</a></p>

Hold <kbd>⌥ Option</kbd> on Mac or <kbd>Left Alt</kbd> on Windows. The wheel opens at your pointer. Aim at a sector and release, or return to the center to cancel.

**Vekori** draws its name from *vector* and *origin*. Your cursor sets the origin. A direction can take a screenshot, start a search, or open a project and arrange its windows.

**Vekori v3.1.1 was rebuilt with Rust as the default core on Mac and Windows.** If you already have v3.1.1, download the replacement package and its new checksum manually. In-app checks only notify you of higher versions. Your existing custom wheels carry over. The interface uses Simplified Chinese, so this guide includes the labels you’ll see on screen.

<p align="center">
  <a href="https://github.com/powerless520/Vekori/releases/download/v3.1.1/Vekori-3.1.1-macOS-universal.dmg"><strong>Download for macOS</strong></a> ·
  <a href="https://github.com/powerless520/Vekori/releases/download/v3.1.1/Vekori-3.1.1-Windows-portable.zip"><strong>Windows portable preview</strong></a> ·
  <a href="https://github.com/powerless520/Vekori/releases/tag/v3.1.1">v3.1.1 release notes and checksums</a>
</p>

![Vekori 3.1 color picker demo. Hold the trigger, aim down-right, release, then click a color to copy its HEX value.](Vekori-en.gif)

The animation uses the Mac wheel with an illustrated color sample and pointer movement.

[Install](#install) · [First gesture](#first-gesture) · [Customize](#customize-the-wheel) · [Workflows](#workflow-plugins) · [Mac tools](#mac-tools) · [Privacy](#privacy) · [What’s new](#whats-new-in-31)

## Install

Quit any older copy from the menu bar or system tray before updating. Existing profiles keep their layout and screenshot destinations.

### macOS

On macOS 14 or later, open the DMG, drag Vekori into Applications and launch it from there. The universal app supports Apple silicon and Intel. It is ad hoc signed and has not been notarized by Apple. See [Build and run](#build-and-run) for a local build.

Click **启用全局快捷键** (Enable global shortcuts). Allow Vekori under **System Settings → Privacy & Security → Input Monitoring**. The old entry may still say OrbitRing. Check the app location, then return to Vekori and look for **监听中** (Listening). If the status doesn’t change, quit from the menu bar and reopen the authorized copy in Applications.

Screen capture requires separate permission when you first use a screenshot action. Moving other apps’ windows, sending keyboard shortcuts and reading selected text require Accessibility access. You can preview the wheel without granting these permissions.

### Windows preview

On Windows 10 or 11, extract the entire ZIP into a writable folder. Keep the `native` directory, `Vekori.exe.config` and `TinyPinyin.dll` next to `Vekori.exe`, then run the executable. The portable app requires .NET Framework 4.8 or later and is unsigned. It runs without administrator privileges.

## First gesture

1. Try the Mac first-run practice screen or click **试用轮盘** (Try the wheel) in the editor. Practice never runs the selected action.
2. Switch to another app and hold the trigger for about 220 ms. Aim at the upper-right camera, release and drag to select a region.
3. Press ⌘V or Ctrl+V to paste the screenshot. On Windows, select a region on the display containing the pointer. To cancel a gesture, return to the center or press <kbd>Esc</kbd>.

| ↖ Window controls | ↑ Terminal | ↗ Screenshot |
| :---: | :---: | :---: |
| **← Clipboard** | Center to cancel | **Browser →** |
| **↙ Files** | **↓ Search** | **↘ Color picker** |

![Mac 3.1 editor showing the eight-action wheel](Editor-3.1.png)

To change an existing sector, choose **截图到剪贴板** (Copy to clipboard) or **截图存桌面** (Save PNG to desktop). You don’t need clipboard history for either action. For the old layout, [download the five-sector profile](https://github.com/powerless520/Vekori/releases/download/v3.1.1/Five.orbitring.json) and [import it as a separate wheel](#portable-profiles-and-updates).

## Customize the wheel

Select a sector under **轮盘编辑** (Wheel editor) and change **动作类型** (Action type), its label, icon or target. Each level holds 3–8 sectors. Drag sectors to swap them or use the arrow buttons to reorder them. On Mac you can also drop an app or folder from Finder onto a sector.

<details>
<summary>View the Windows 3.1 editor with a six-action example</summary>

![Vekori on Windows with a six-action wheel and terminal settings](Windows-3.1.png)

</details>

For a submenu, choose **二级轮盘** and click **编辑二级轮盘**. Hover inside the parent sector continuously for about 250 ms. Once the outer ring appears, point to a child and release. The arc around the center follows the selected child.

Both platforms support modifier combinations and the middle or either side mouse button. The selected mouse button is reserved even for short clicks in enabled apps. Pause listening to restore its original action. Mouse triggers on Mac also require Accessibility access. Click **启用鼠标触发** and follow the prompt for the missing permission.

When the Rust core is active, enable **连续划选** to turn into a submenu before the dwell timer expires. Move toward a group, turn toward the desired child and release when highlighted. The defaults are 60° and 44 logical units. Dwell time defaults to 250 ms on both engines. A wheel shifted away from the screen edge uses dwell only.

### Mac icon modes

Select a sector and open **图标模式** (Icon mode). Window layout actions use **更改图标**. **原生** follows the app, browser or folder. **极简** uses a monochrome symbol. **自定义** lets you select or drop a PNG, ICNS or Mac app on the icon panel without changing what the sector opens.

Dropping an app on the wheel itself changes the action after confirmation. Dropping it on the icon panel copies only the icon. Image files must be at most 8 MB and 4096 pixels per side. Imported artwork is stored as a 96 × 96 local thumbnail and omitted from profile and theme exports. Mac profiles preserve the native and minimal modes. Portable profiles keep only the symbol and use the receiving computer’s terminal selection. [See the Mac editor](MacIconModes.png).

### Quick flicks and edge behavior

Under **偏好设置** (Preferences), adjust the trigger, hold delay and wheel size. Turn on **快速划选** (Quick flicks) to choose a direction before the hold delay ends. It is off by default.

Near a display edge, hold normally and aim inside the repositioned wheel. Releasing outside a shifted wheel cancels. Small movements near the center and sector boundaries are filtered to reduce accidental selections.

### Use a different wheel in each app

In **轮盘方案** (Profiles), select a wheel and click **添加应用** (Add app). Choose the app on Mac or its local `.exe` on Windows. To exclude a game or another app, choose **在此应用中停用**. Removing a rule restores the default wheel.

Editing, importing and previewing a profile leave the default unchanged. Choose **设为默认** to use a profile globally. An app-specific rule takes priority. Windows rules use full paths, so moving an executable requires rebinding it. On Mac, the **当前应用** menu lets you assign a profile directly to the foreground app.

### Choose a browser

Select **打开浏览器** to launch a browser or **打开网址** to open an HTTP(S) URL. Each sector can follow the system default (**跟随系统**) or specify a registered browser. **刷新** refreshes the list. Changing the choice leaves your OS default intact. If the selected browser is missing, Vekori stops and asks you to pick again.

### Window management

Choose **窗口管理** for any sector. Both platforms support 17 layouts. The Mac release also has a window management preset with a preview. Hover over **更多** to center a window, move it between displays or restore its previous frame.

Layouts act on the window that had focus when you opened the wheel. Full-screen windows, dialogs, elevated Windows apps and minimum window sizes may limit what you can do. On Mac, restore history stays in memory for up to 32 windows.

### Share a theme

Open **外观动效** (Appearance) for Classic, Frosted Glass, Neon or Graphite. Adjust the accent color, glass opacity or entrance animation. Set the duration to 80–320 ms or disable animations. Themes apply to all profiles and both wheel levels.

Use **导入主题** to preview [Polar Night](https://github.com/powerless520/Vekori/releases/download/v3.1.1/PolarNight.theme.json) or [Rose Glass](https://github.com/powerless520/Vekori/releases/download/v3.1.1/RoseGlass.theme.json). **导出主题** saves a `.theme.json` file up to 16 KB. It includes the built-in sound theme. Custom clips, volume, mute state, profiles and trigger keys stay on the device.

**自定义音效** lets you preview and replace the opening, hover, confirmation and cancellation sounds. Each clip can be up to 2 MB. Hover sounds are limited to 0.5 seconds and other clips to 2 seconds. Windows accepts 16-bit PCM WAV. Mac also accepts system-supported formats such as AIFF, MP3 and M4A.

## Workflow plugins

To open Downloads and start a terminal there with one gesture, download [Desk](https://github.com/powerless520/Vekori/releases/download/v3.1.1/Desk.plugin.json).

1. Select the sector you want to replace and choose **插件 → 导入文件**.
2. Review every step and URL. Click **安装插件** to install, then enable the plugin.
3. Click **绑定当前分区** beside **下载工作区** and confirm. To cancel remaining steps, choose **停止工作流** from the menu bar or tray.

[Developer](https://github.com/powerless520/Vekori/releases/download/v3.1.1/Developer.plugin.json) also shows how to bind an app. Choose a local editor for `editor` before using **开始开发**. The other action opens the project’s GitHub page and issue tracker.

**新建** or **新建插件** opens the visual editor. Drag row numbers to reorder steps. Use **编辑 JSON** for source editing. **预览步骤** previews the workflow. In **逐步试运行**, clicking **运行第 N 步** actually executes the displayed step. You can skip it with **跳过**.

![Visual workflow editor on Windows](WindowsWorkflow.png)

Portable plugins support six built-in operations and cannot contain scripts or command-line arguments. After installing or replacing a plugin, enable it manually and check its local bindings. [Authoring guide in Chinese](Plugins.md) · [JSON Schema](OrbitRingPlugin.schema.json) · [Examples](../Shared/Plugins)

## Mac tools

### Assign a keyboard shortcut

Choose **按下快捷键**, click **录制**, press a combination, then click **保存快捷键**. Escape cancels recording. The **文本编辑** preset includes Copy, Paste, Find, Select All, Undo and Redo. Key labels use US physical keyboard positions.

The wheel displays the combination before release. If the original window loses focus or the trigger is still held after half a second, Vekori cancels the shortcut.

### Selected text tools

Open **效率工具 → 划词工具** to try a sample or enter text manually. Enable **选中文字时使用划词轮盘** to work with a selection in another app. Select text, invoke the wheel and release to preview the result. Apps that don’t expose a selection keep the regular wheel.

Case conversion, JSON formatting and timestamp conversion run locally. The input limit is 64 KB. System translation is available on supported macOS 14.4+ systems when built with the Translation framework and Swift 6. Web search and translation buttons include the original text in the URL, which may appear in browser history.

### Productivity tools

Open **效率工具** to manage favorites, recent files, clipboard history and launch at login. In the floating panel, type to filter, use the arrow keys and Return to choose, and press Escape to close.

- **收藏夹** stores up to 100 local files, folders, apps and HTTP(S) links. Removing a favorite leaves the original in place.
- **最近文件** queries Spotlight on demand for up to 30 indexed files used in the past 30 days under Desktop, Documents and Downloads.
- **剪贴板历史** keeps up to 20 new plain-text entries in memory, up to 16 KB each. Choosing one copies it back to the clipboard. Disabling history, sleeping, switching sessions or quitting clears it.
- **登录时启动** uses macOS Login Items. Install the app in Applications first.

## Portable profiles and updates

On Mac, choose **轮盘方案 → 导出方案 → 跨平台**. On Windows, choose **导出** in the wheel editor. Import with **导入方案** on Mac or **导入** on Windows. Review and confirm to create a new copy. Use **定位待配置** to locate sectors that need local targets.

Home, Desktop, Documents and Downloads map to the destination computer. Specific browsers, local programs and platform-specific actions become **待配置** placeholders. Export plugins separately and rebind their sectors after import. Profile names allow 24 Unicode scalars and sector names and icon hints allow 128 each, counted after NFC normalization.

Click **检查更新** to check GitHub’s latest stable release. Vekori doesn’t automatically download or install updates.

### Background activity and autosave

Wheel settings take effect immediately. Both apps combine rapid changes into a background save after about 250 ms of inactivity, or roughly once per second while editing continuously. Normal shutdown waits for the final write.

Closing the editor leaves Vekori running. Use the menu bar on Mac or double-click the Windows tray icon to reopen it. Windows stops trigger polling on lock or sleep. For keyboard triggers, the interval increases from 32 to 64 ms after about 30 seconds of inactivity if quick flicks are off and the hold delay is at least 200 ms. Active holds and quick flicks use 16 ms.

In v3.1.1, Windows listens for middle or side button events without polling between gestures. Enabling the file drag wheel keeps polling active for Alt and the left mouse button. Pausing the listener also stops scanning for new windows. On Mac, clipboard history only observes app switches while recording. Both platforms keep the previous backup when an edit returns to the saved value before autosave.

Vekori 3.1 keeps the previous wheel settings locally. If the active settings are unreadable, choose whether to restore a backup or reset the wheel. **退出并保留原配置** quits without changing the saved data. If only the trigger is unsupported, you can keep your wheels and pause listening until you choose another trigger.

OrbitRing v2.5.3 and Vekori 3.1 on Mac save settings separately. The older app reads a compatible snapshot, so later edits do not sync between versions. For unsupported triggers, the snapshot uses Option with listening paused.

If the older OrbitRing updater cannot find Vekori, [download the latest release](https://github.com/powerless520/Vekori/releases/latest) directly. Quit OrbitRing before launching Vekori. Existing profile files, scene packs and `orbitring://` links are still supported. When you upgrade, Mac stores wheels under v13 and Windows imports `settings.json` into `settings-v2.json`. Older builds keep a separate snapshot. If an early preview stored conditional actions in that snapshot, migration archives the original and removes incompatible actions from the old copy. Do not restore a preview archive into an older build.

Vekori for Windows keeps the previous settings in `%LOCALAPPDATA%\OrbitRing\settings-v2.json.bak`. If the main file is missing or damaged, Vekori can offer to restore a backup at startup. If no backup works, you can reset damaged settings. Choose **否** to quit without modifying files. Recovery preserves unreadable files with a `.corrupt-` marker.

## Privacy

The global listener doesn’t record what you type. Automatic selection and clipboard history are off by default. Unmarked sensitive text may be retained if you enable clipboard history. Vekori doesn’t upload your configuration, clipboard history or file lists. Check paths, labels and URLs before sharing profiles or plugins.

## What's new in 3.1

Vekori has a [new app icon](IconDesign.md) and an eight-action wheel. Existing profiles keep their custom sectors. To try the new layout separately, select **轮盘方案 → 新建 → 八项通用工具** and preview it before setting it as the default.

On a fresh Mac install, hold Option, point down and left to **文件** (Files) and release. Practice runs without permissions and leaves your files closed. Both platforms offer eight-direction practice in Preferences.

- **Search** opens with a downward gesture, or with ⌘K or Ctrl+K in the editor. Type `zbp` to find the left-half window layout.
- **Color picker** copies HEX by default. Dwell for RGB, HSL, or the last 12 colors kept in memory. Screenshots still copy directly to the clipboard. You can edit annotations after cropping.
- **Text recognition on Mac** runs on your device. Click **识字** on the screenshot thumbnail, or choose **截图识字** from the camera submenu. Review the text and select **复制并关闭** to copy it. Vekori starts with Live Text when available. For repeated scans, it prepares Vision in the background using synthetic text. If a large image returns no text, Vekori can retry likely text regions at their original resolution. On images with both dimensions at least 2,048 pixels, it can also retry when it detects more small-text regions than recognized lines. It keeps the first result unless all regions return text and the original lines appear exactly once in order. Close the window to cancel.
- **Project wheels** let you return to the editor and terminal for the selected project. A saved layout can arrange several windows together.
- **Workflows** support local scripts, conditions and failure policies. [Scene packs](Guide.md#跨平台场景包) carry portable scenes, the wheel and its theme. Rebind local apps and project paths on the destination device. Scripts stay local.

Failed scenes leave automatic copy and prefill off. The search panel reuses the active category’s catalog while it is open. Clipboard and file results remain live. [Settings migration](#background-activity-and-autosave) preserves existing custom wheels.

The SwiftUI/AppKit and WPF interfaces stay native. The default Rust engine shares gesture handling, search ranking, portable profiles, scene validation and workflow state. [Roadmap in Chinese](Roadmap.md#下一阶段建议) · [Architecture](Architecture.md) · [Development notes](OrbitRing-3.1.md) · [Platform checks](Parity.md)

## Build and run

Check the active engine in **偏好设置 → 触发与手势 → 本机诊断**. On startup, an unavailable or incompatible core falls back to Swift or C#. To force the native engine, quit the app and start its executable with `ORBITRING_ENGINE=native`. Reopen it without the override to use Rust again. Mac build 33 and Windows file version 3.1.1.1 identify this rebuild.

**What changed in v3.1.1** · [Release notes](Releases/v3.1.1.md) · [Verification checklist in Chinese](Parity.md#311-稳定性回归)

- On Mac, the editor uses less memory and gives each tab more room. The **效率工具** sidebar scrolls independently. The first close releases the editor. Repeated quick closes can keep one untouched wheel editor for 1.5 seconds. A separate empty panel can serve the next gesture for 2 seconds. [Editor measurements in Chinese](Performance.md#mac-连续唤起和快速重开)
- Mac session timing also shows the slowest of the last 256 visible gestures. It distinguishes creating a panel from reusing one and reports time spent asking the system to display it.
- If you copy something else while selecting a region, both platforms keep it until you click **复制图片**. Mac builds thumbnails in the background and keeps the full image for copying and recognition.
- Press Escape to cancel recognition. Sleep cancels pending captures and recognition while preserving text you’re already editing.
- Try your trigger without running an action. Turn on session timing in **偏好设置 → 触发与手势 → 本机诊断** to see how long the wheel takes to appear, including the hold. Mac measures up to the first drawing pass and Windows up to the first WPF content render. This build also reduces [idle polling and redundant saves](#background-activity-and-autosave).

For source builds, install stable Rust with Cargo. On macOS, install Xcode or the command line tools with Swift 5.9 or later. System translation requires a Swift 6 toolchain with the Translation framework.

```sh
git clone https://github.com/powerless520/Vekori.git
cd Vekori
swift test
bash Scripts/rust-macos.sh test
./build.sh
open Vekori.app
```

Install both Rust targets with `rustup target add aarch64-apple-darwin x86_64-apple-darwin`. Run `./Scripts/package-macos.sh` to produce a universal DMG and checksum in `dist/`. See the [Windows build instructions](Platforms.md#windows) and [Rust and native build steps](Development.md#共享核心与原生回退).

## Open source

Vekori is available under the [MIT License](../LICENSE). Keep the copyright and license notices when redistributing it.

[Media kit](Brand/README.md#english) · [Development guide](../CONTRIBUTING.md) · [Report an issue](https://github.com/powerless520/Vekori/issues/new/choose)
