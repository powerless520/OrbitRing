<p align="center"><img src="Docs/Icon.png" width="104" alt="Vekori 维刻应用图标"></p>
<h1 align="center">Vekori · 维刻</h1>
<p align="center"><strong>以光标为原点，一划直达。</strong></p>
<p align="center">macOS 和 Windows 的开源手势启动器 · <a href="Docs/English.md">English</a> · <a href="LICENSE">MIT</a></p>

在 Mac 上按住 <kbd>⌥ Option</kbd>，在 Windows 上按住 <kbd>左 Alt</kbd>。轮盘就在鼠标旁展开，划向目标，松开执行。想取消，把指针移回圆心再松开。

**Vekori** 取意于 Vector（向量）和 Origin（原点）。光标决定从哪里出发，方向决定做什么。向右上截图，向下搜索，或者把打开项目、启动终端和排列窗口放进同一个手势。

**OrbitRing 已更名为 Vekori。** 下方可下载的正式版仍叫 **OrbitRing v2.5.3**，默认五个分区。[Vekori 3.1 开发版](#31-开发版) 使用新图标和八项轮盘，已有自定义方案可以继续使用。

<p align="center">
  <a href="https://github.com/powerless520/Vekori/releases/download/v2.5.3/OrbitRing-2.5.3-macOS-universal.dmg"><strong>macOS 通用版</strong></a> ·
  <a href="https://github.com/powerless520/Vekori/releases/download/v2.5.3/OrbitRing-2.5.3-Windows-portable.zip"><strong>Windows 便携预览版</strong></a> ·
  <a href="https://github.com/powerless520/Vekori/releases/tag/v2.5.3">v2.5.3 发布说明与校验文件</a>
</p>

![Vekori 3.1 操作示意，按住触发键，向右下方划选屏幕取色，松开并点击颜色复制 HEX](Docs/Vekori.gif)

上图演示 **3.1 开发版** 的屏幕取色。轮盘由 Mac 界面渲染，背景色卡和鼠标移动为示意。

[安装](#安装) · [第一次划选](#快捷操作) · [自定义轮盘](#自定义轮盘) · [工作流](#插件与工作流) · [常见问题](#常见问题) · [完整指南](Docs/Guide.md) · [3.1 开发版](#31-开发版)

## 安装

| 平台 | 安装 v2.5.3 | 默认触发键 |
| --- | --- | --- |
| macOS 14 及以上，Apple 芯片或 Intel | 打开 DMG，将 OrbitRing 拖入「应用程序」，从那里启动 | <kbd>⌥ Option</kbd> |
| Windows 10 / 11 预览版 | 完整解压 ZIP，保留同目录的 `OrbitRing.exe.config`，运行 `OrbitRing.exe` | <kbd>左 Alt</kbd> |

两端均提供简体中文界面。Windows 需要 .NET Framework 4.8 或更高版本，无需管理员权限。

Mac 版使用临时签名，未经 Apple 公证。Windows 版未做 Authenticode 签名。[安装包校验](Docs/Platforms.md) · [从源码构建](CONTRIBUTING.md#本地开发)

## 快捷操作

下面以 **OrbitRing v2.5.3** 为例。使用新版本请看 [Vekori 的八项轮盘](#31-开发版)。

<details>
<summary>查看 v2.5.3 五分区轮盘的操作动图</summary>

![v2.5.3 五分区示例，按住 Option 唤出轮盘，向左上方划到「下载」，松开后打开下载文件夹](Docs/OrbitRing.gif)

</details>

1. **先练习**　点「试用轮盘」，移动鼠标并点选「下载」。练习时不会执行动作，按 <kbd>Esc</kbd> 可退出。
2. **看右上角**　显示「监听中」就可以用了。Mac 首次使用时，点「启用全局快捷键」，在「系统设置 → 隐私与安全性 → 输入监控」里允许 OrbitRing。
3. **打开下载文件夹**　切到其他应用，按住触发键约 220 毫秒。轮盘出现后，指向左上方的「下载」并松键。想取消就移回圆心再松键。

| ↑ 上 | ↗ 右上 | ↘ 右下 | ↙ 左下 | ↖ 左上 |
| :---: | :---: | :---: | :---: | :---: |
| 终端 | 选区截图 | 浏览器 | 主目录 | 下载 |

**截图后直接粘贴**　划向右上角的相机，松键后拖动框选，再按 <kbd>⌘V</kbd> 或 <kbd>Ctrl</kbd> + <kbd>V</kbd> 粘贴。想保存 PNG，可以把动作改为「截图存桌面」。

升级前先从菜单栏或系统托盘退出旧版。升级会保留原有布局和截图去向。使用 v2.0 及以上版本时，可[下载五分区方案](https://github.com/powerless520/Vekori/releases/download/v2.5.3/Five.orbitring.json)，[导入为独立方案](Docs/Guide.md#跨平台方案)后点「设为默认」。

## 自定义轮盘

在「轮盘编辑」里点选一个分区，就能在右侧改动作、名称和图标。每层可放 3 到 8 个分区。

| 你想做的事 | 设置方法 |
| --- | --- |
| 把桌面、文稿和下载放在一个方向 | 选择「二级轮盘」，点「编辑二级轮盘」。使用时在父分区停留片刻，再往外划。[二级轮盘](Docs/Guide.md#二级轮盘与快捷指令) |
| 写代码时用开发轮盘，玩游戏时停用 | 在「轮盘方案」里为[不同应用指定方案](Docs/Guide.md#应用专属轮盘)，或选择「在此应用中停用」。 |
| 用指定浏览器打开工作网站 | 选择「打开网址」，填入链接，再为这个分区[选择浏览器](Docs/Guide.md#指定浏览器)。 |
| 把窗口移到左半屏或另一台显示器 | 选择「窗口管理」，挑选[窗口布局](Docs/Guide.md#窗口管理)或跨屏移动。 |

<details>
<summary>查看 Mac 和 Windows 编辑器</summary>

![Mac 轮盘编辑器，左侧是五个分区，右侧是动作设置](Docs/Editor.png)

![Windows 预览版轮盘编辑器](Docs/Windows.png)

</details>

还可以开启[快速划选](Docs/Guide.md#快速划选与取消)、[自定义音效](Docs/Guide.md#外观动效与自定义音效)，或在「外观动效」里导入[极夜](https://github.com/powerless520/Vekori/releases/download/v2.5.3/PolarNight.theme.json)和[玫瑰玻璃](https://github.com/powerless520/Vekori/releases/download/v2.5.3/RoseGlass.theme.json)主题。

v2.5.3 的 Mac 版还支持[发送快捷键](Docs/Guide.md#把快捷键放进轮盘)、[划词翻译与搜索](Docs/Guide.md#划词工具)、[收藏夹和剪贴板历史](Docs/Guide.md#效率工具)。[查看平台差异](Docs/Guide.md#平台差异)

## 插件与工作流

用[日常工作台插件](https://github.com/powerless520/Vekori/releases/download/v2.5.3/Desk.plugin.json)，一次划选就能打开下载文件夹，并在这个目录里启动终端。

1. 在轮盘上选好要替换的分区，点「插件 → 导入文件」，选择 `Desk.plugin.json`。
2. 核对步骤和网址，点「安装插件」，再手动启用。
3. 找到「下载工作区」，点「绑定当前分区」并确认。下次划向这个方向就能运行整组动作。

**「运行第 N 步」会实际执行这一步。** 如果只想练习方向，请点「试用轮盘」。要中止后续步骤，从菜单栏或托盘选择「停止工作流」。

[编写第一个插件](Docs/Plugins.md) · [下载开发助手](https://github.com/powerless520/Vekori/releases/download/v2.5.3/Developer.plugin.json) · [查看插件源码](Shared/Plugins/)

## 常见问题

**按住键没有反应？** 先检查是否显示「监听中」。Mac 上如果已经打开输入监控，请从菜单栏彻底退出，再从「应用程序」重新打开已授权的那一份。系统权限列表里可能显示 Vekori，也可能保留旧名称 OrbitRing。只在某个应用中失效时，检查它的[应用规则](Docs/Guide.md#应用专属轮盘)。

**截图后找不到文件？** 先在聊天窗口粘贴。如果没有出现框选光标，请退出「试用轮盘」。Mac 首次截图还需要单独授予[屏幕录制权限](Docs/Guide.md#mac-要开哪些权限)。

**关掉窗口后怎么回来？** Mac 点菜单栏图标，选「编辑轮盘」。Windows 双击系统托盘图标。关闭编辑器后轮盘仍在后台运行。

## 3.1 开发版

[从 `master` 构建 Vekori](CONTRIBUTING.md#本地开发)。Mac 打开 `Vekori.app`，Windows 运行 `Vekori.exe`。新装默认使用[新图标](Docs/IconDesign.md)和下方的八项轮盘。已有方案不会自动插入取色或剪贴板。想保留原布局，可以在「轮盘方案 → 新建」选择「八项通用工具」，试用后再决定是否设为默认。

| ↖ 窗口管理 | ↑ 终端 | ↗ 选区截图 |
| :---: | :---: | :---: |
| **← 剪贴板** | 回到圆心取消 | **浏览器 →** |
| **↙ 文件** | **↓ 超级搜索** | **↘ 屏幕取色** |

![Mac 3.1 开发版的八项轮盘，选中右下方的屏幕取色](Docs/Editor-3.1.png)

<details>
<summary>查看 Windows 3.1 编辑器（六项基础工具示例）</summary>

![Windows 的 Vekori 3.1 编辑器，左侧为六项轮盘，右侧为终端设置](Docs/Windows-3.1.png)

</details>

**第一次用开发版？** 在 Mac 新手练习中，按住 Option，向左下方的「文件」划动后松开。练习不需要授权，也不会打开文件夹。两端都可在偏好设置里[练习八个方向](Docs/Guide.md#方向练习与本机诊断)。

- **找应用或动作**　向下划开[超级搜索](Docs/Guide.md#超级搜索双端开发版)，试着输入 `zbp` 找「左半屏」。在编辑器里也能按 ⌘K 或 Ctrl+K 打开。
- **取色和截图**　右下取色默认复制 HEX，停留可选 RGB、HSL 或最近 12 种颜色。右上截图仍然直接复制，裁剪后可继续[调整标注](Docs/Guide.md#截图后去哪里找图片)。
- **截图识字**　在 Mac 上点截图缩略图里的「识字」，或从相机的二级菜单直接选「截图识字」。文字在本机识别，校对后点「复制并关闭」。
- **切换项目**　从菜单栏或托盘选择[项目轮盘](Docs/Guide.md#项目轮盘)，返回编辑器和终端，或用[组合布局](Docs/Guide.md#组合布局)一起排列多个窗口。
- **复用工作流**　在[脚本库和流程图](Docs/Plugins.md#脚本库和流程图)里设置条件与失败处理。用[场景包](Docs/Guide.md#跨平台场景包)带走轮盘、可移植的场景和主题。脚本与本机绑定留在原设备，导入后先核对再启用。

**从 OrbitRing 升级**　先退出旧程序，再打开 Vekori。首次启动会读取原来的轮盘，后续设置分开保存。原有的轮盘、插件、场景包和 `orbitring://` 导入链接仍可用。[查看迁移与回退方式](Docs/Guide.md#从旧版升级和回退)。场景运行失败时不会自动复制或预填文本。Mac 和 Windows 会复用当前搜索窗口的候选列表，剪贴板和文件仍按需查询。

Mac 使用 SwiftUI 和 AppKit，Windows 使用 WPF。常规构建使用原生引擎，启用 Rust 后两端共享手势判断、搜索排序、轮盘交换、场景校验和工作流状态处理。[架构说明](Docs/Architecture.md) · [开发进度](Docs/OrbitRing-3.1.md) · [双端功能检查](Docs/Parity.md)

## 隐私

轮盘配置保存在本机。全局监听不记录键入的文字，自动划词和剪贴板历史默认关闭。网页翻译和搜索会把原文放进网址，分享前请检查链接、模板文字和路径。[权限与数据说明](Docs/Guide.md#隐私)

## 许可证

Vekori 采用 [MIT 许可证](LICENSE)。允许商用、修改和分发，请保留版权与许可声明。

[品牌与介绍素材](Docs/Brand/README.md) · [开发指南](CONTRIBUTING.md) · [报告问题或提出建议](https://github.com/powerless520/Vekori/issues/new/choose)
