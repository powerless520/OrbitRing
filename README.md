<p align="center"><img src="Docs/Icon.png" width="88" alt="OrbitRing 图标" /></p>
<h1 align="center">OrbitRing</h1>
<p align="center"><strong>按住一个键，轮盘就在鼠标旁展开。划向目标，松开执行。</strong></p>
<p align="center">macOS 和 Windows 的开源快捷轮盘 · <a href="Docs/English.md">English</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <a href="https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-macOS-universal.dmg"><strong>下载 macOS 通用版</strong></a> ·
  <a href="https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-Windows-portable.zip"><strong>下载 Windows 预览版</strong></a> ·
  <a href="https://github.com/powerless520/OrbitRing/releases/tag/v2.5.3">v2.5.3 发布说明与校验文件</a>
</p>

![按住 Option 唤出轮盘，向左上方划到「下载」，松开后打开下载文件夹](Docs/OrbitRing.gif)

Mac 按住 <kbd>⌥ Option</kbd>，Windows 按住 <kbd>左 Alt</kbd>。左上打开下载文件夹，右上截图，正上方打开终端。

[安装](#安装) · [第一次划选](#快捷操作) · [自定义轮盘](#自定义轮盘) · [工作流](#插件与工作流) · [常见问题](#常见问题) · [完整指南](Docs/Guide.md) · [3.1 开发版](#31-开发版) · [贡献者](#贡献者)

## 安装

| 平台 | 安装 v2.5.3 | 默认触发键 |
| --- | --- | --- |
| macOS 14 及以上，Apple 芯片或 Intel | 打开 DMG，将 OrbitRing 拖入「应用程序」，从那里启动 | <kbd>⌥ Option</kbd> |
| Windows 10 / 11 预览版 | 完整解压 ZIP，保留同目录的 `OrbitRing.exe.config`，运行 `OrbitRing.exe` | <kbd>左 Alt</kbd> |

两端均提供简体中文界面。Windows 需要 .NET Framework 4.8 或更高版本，无需管理员权限。

Mac 版使用临时签名，未经 Apple 公证。Windows 版未做 Authenticode 签名。[安装包校验](Docs/Platforms.md) · [从源码构建](CONTRIBUTING.md#本地开发)

## 快捷操作

1. **先练习**　点「试用轮盘」，移动鼠标并点选「下载」。练习时不会执行动作，按 <kbd>Esc</kbd> 可退出。
2. **看右上角**　显示「监听中」就可以用了。Mac 首次使用时，点「启用全局快捷键」，在「系统设置 → 隐私与安全性 → 输入监控」里允许 OrbitRing。
3. **打开下载文件夹**　切到其他应用，按住触发键约 220 毫秒。轮盘出现后，指向左上方的「下载」并松键。想取消就移回圆心再松键。

默认轮盘的五个方向按顺时针排列。

| ↑ 上 | ↗ 右上 | ↘ 右下 | ↙ 左下 | ↖ 左上 |
| :---: | :---: | :---: | :---: | :---: |
| 终端 | 选区截图 | 浏览器 | 主目录 | 下载 |

**截图后直接粘贴**　划向右上角的相机，松键后拖动框选，再按 <kbd>⌘V</kbd> 或 <kbd>Ctrl</kbd> + <kbd>V</kbd> 粘贴。想保存 PNG，可以把动作改为「截图存桌面」。

升级前先从菜单栏或系统托盘退出旧版。升级会保留原有布局和截图去向。使用 v2.0 及以上版本时，可[下载五分区方案](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Five.orbitring.json)，[导入为独立方案](Docs/Guide.md#跨平台方案)后点「设为默认」。

## 自定义轮盘

在「轮盘编辑」里点选一个分区，就能在右侧改动作、名称和图标。每层可放 3 到 8 个分区。

| 你想做的事 | 设置方法 |
| --- | --- |
| 把桌面、文稿和下载放在一个方向 | 选择「二级轮盘」，点「编辑二级轮盘」。使用时在父分区停留片刻，再往外划。[二级轮盘](Docs/Guide.md#二级轮盘与快捷指令) |
| 写代码时用开发轮盘，玩游戏时停用 | 在「轮盘方案」里为[不同应用指定方案](Docs/Guide.md#应用专属轮盘)，或选择「在此应用中停用」。 |
| 用指定浏览器打开工作网站 | 选择「打开网址」，填入链接，再为这个分区[选择浏览器](Docs/Guide.md#指定浏览器)。 |
| 把窗口移到左半屏或另一台显示器 | 选择「窗口管理」，从 [13 种布局](Docs/Guide.md#窗口管理)中选一个。 |

<details>
<summary>查看 Mac 和 Windows 编辑器</summary>

![Mac 轮盘编辑器，左侧是五个分区，右侧是动作设置](Docs/Editor.png)

![Windows 预览版轮盘编辑器](Docs/Windows.png)

</details>

还可以开启[快速划选](Docs/Guide.md#快速划选与取消)、[自定义音效](Docs/Guide.md#外观动效与自定义音效)，或在「外观动效」里导入[极夜](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/PolarNight.theme.json)和[玫瑰玻璃](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/RoseGlass.theme.json)主题。

Mac 还支持[发送快捷键](Docs/Guide.md#把快捷键放进轮盘)、[划词翻译与搜索](Docs/Guide.md#划词工具)、[收藏夹和剪贴板历史](Docs/Guide.md#效率工具)。[查看平台差异](Docs/Guide.md#平台差异)

## 插件与工作流

用[日常工作台插件](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Desk.plugin.json)，一次划选就能打开下载文件夹，并在这个目录里启动终端。

1. 在轮盘上选好要替换的分区，点「插件 → 导入文件」，选择 `Desk.plugin.json`。
2. 核对步骤和网址，点「安装插件」，再手动启用。
3. 找到「下载工作区」，点「绑定当前分区」并确认。下次划向这个方向就能运行整组动作。

**「运行第 N 步」会实际执行这一步。** 如果只想练习方向，请点「试用轮盘」。要中止后续步骤，从菜单栏或托盘选择「停止工作流」。

[编写第一个插件](Docs/Plugins.md) · [下载开发助手](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Developer.plugin.json) · [查看插件源码](Shared/Plugins/)

## 常见问题

**按住键没有反应？** 先检查是否显示「监听中」。Mac 上如果已经打开输入监控，请从菜单栏彻底退出，再从「应用程序」重新打开已授权的 OrbitRing。只在某个应用中失效时，检查它的[应用规则](Docs/Guide.md#应用专属轮盘)。

**截图后找不到文件？** 先在聊天窗口粘贴。如果没有出现框选光标，请退出「试用轮盘」。Mac 首次截图还需要单独授予[屏幕录制权限](Docs/Guide.md#mac-要开哪些权限)。

**关掉窗口后怎么回来？** Mac 点菜单栏图标，选「编辑轮盘」。Windows 双击系统托盘图标。关闭编辑器后轮盘仍在后台运行。

## 3.1 开发版

上方下载的是 **v2.5.3**。要体验下列功能，请[从 `master` 构建开发版](CONTRIBUTING.md#本地开发)。

- **项目工作区**　选好项目目录和编辑器（VS Code 或 Cursor），一次打开项目和对应的终端。工作流会列出失效的目标，失败后可只重试出错的一步。[工作区设置](Docs/Plugins.md#31-预览版--用同一个目录开始开发)
- **方向练习**　切换轮盘前先看哪些方向变了，切换后只练变化的方向。还可以在目标应用中「试按触发键」，不执行轮盘动作。[操作说明](Docs/OrbitRing-3.1.md#试按和方向练习)
- **场景分享**　从文件或链接预览场景，确认后再保存。换电脑后重新绑定本机应用。本机项目和脚本步骤无法随场景分享。[10 个场景示例](Windows/Examples/Scenes/) · [脚本确认规则](Docs/Plugins.md#本机脚本的边界)
- **Mac 图标模式**　跟随应用显示原生图标，保留极简符号，或拖入图片自定义。[查看效果](Docs/Guide.md#mac-图标模式)

Mac 使用 SwiftUI 和 AppKit，Windows 使用 WPF。常规构建默认使用原生引擎。启用 Rust 后，两端共用手势判断、轮盘交换、场景校验和工作流状态处理。[架构说明](Docs/Architecture.md) · [开发进度](Docs/OrbitRing-3.1.md) · [需求与迭代计划](Docs/Requirements.md)

## 隐私

轮盘配置保存在本机。全局监听不记录键入的文字，自动划词和剪贴板历史默认关闭。网页翻译和搜索会把原文放进网址，分享前请检查链接、模板文字和路径。[权限与数据说明](Docs/Guide.md#隐私)

## 贡献者

<table>
  <tr>
    <th align="center" width="50%"><a href="https://github.com/powerless520"><img src="https://avatars.githubusercontent.com/u/42666787?s=112&amp;v=4" width="56" height="56" alt="" /><br />@powerless520</a></th>
    <th align="center" width="50%"><a href="https://github.com/hind3ight"><img src="https://avatars.githubusercontent.com/u/83194637?s=112&amp;v=4" width="56" height="56" alt="" /><br />@hind3ight</a></th>
  </tr>
  <tr>
    <td valign="top">发起并维护 OrbitRing，开发了 <a href="https://github.com/powerless520/OrbitRing/commit/e12207c75fa2b3b7490c96d62ab747e4ade6d157">Mac 轮盘</a>、<a href="https://github.com/powerless520/OrbitRing/commit/e2c6fc0de800ec5f2fc8019bb5676e7f930123ee">新手练习</a>和<a href="https://github.com/powerless520/OrbitRing/commit/d9c862b7a9733e02e1881ec0142c89696d233944">两端共用的 Rust 场景模块</a>。</td>
    <td valign="top">贡献了 <a href="https://github.com/powerless520/OrbitRing/pull/1">Windows 设置恢复</a>、<a href="https://github.com/powerless520/OrbitRing/pull/2">字符计数与空闲优化</a>、<a href="https://github.com/powerless520/OrbitRing/pull/3">Rust 手势与工作流集成</a>，以及<a href="https://github.com/powerless520/OrbitRing/pull/5">应用图标和自动构建</a>。</td>
  </tr>
</table>

[所有贡献者](https://github.com/powerless520/OrbitRing/graphs/contributors) · [贡献指南](CONTRIBUTING.md) · [报告问题或提出建议](https://github.com/powerless520/OrbitRing/issues/new/choose)

## 许可证

OrbitRing 采用 [MIT 许可证](LICENSE)。允许商用、修改和分发，请保留版权与许可声明。
