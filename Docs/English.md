# OrbitRing

OrbitRing is a native radial launcher for macOS 14 or later. The UI is currently in Simplified Chinese. Windows and Linux versions are planned.

![OrbitRing editor](Editor.png)

## Build and run

[Download the universal DMG](https://github.com/powerless520/OrbitRing/releases/download/v1.6.0/OrbitRing-1.6.0-macOS-universal.dmg) · [Latest release and checksum](https://github.com/powerless520/OrbitRing/releases/latest)

With Xcode or Swift 5.9+ command line tools installed, run these commands.

```sh
git clone https://github.com/powerless520/OrbitRing.git
cd OrbitRing
./build.sh
open OrbitRing.app
```

If you have a universal DMG, open it and drag OrbitRing to Applications. Quit any older copy first. Local builds use ad hoc signing and are not notarized. If macOS blocks a downloaded binary, review and build the source locally.

## Getting started

1. Choose **试用轮盘** to practice without running actions. Hold Option, point, and release. You can also click a sector.
2. Choose **启用全局快捷键** to enable global use. Grant Input Monitoring in System Settings, then relaunch if prompted. Screen capture requires separate permission only if you use screenshot actions.
3. Hold Option for about 220 ms and move toward a sector. Release to run it. Return to the center or press Escape to cancel. Mouse clicks still reach the app underneath.
4. Select a sector to change its action. Drag sectors to swap them, or drop an application or folder from Finder. Choose **二级轮盘** to create a submenu. Hover over its parent for 250 ms and move outward to choose an item.
5. Use **轮盘方案** to create profiles and assign apps. In **偏好设置**, adjust the trigger, size, sounds, and optional flick and haptic feedback.
6. Use **导出方案** to save a single profile as JSON. Review paths, URLs and Shortcut names before sharing. **导入方案** previews the actions and adds a new copy without assigning it to apps or changing the default. Switch the default from the menu bar.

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
