<p align="center"><img src="Docs/Icon.png" width="88" alt="OrbitRing 图标"></p>
<h1 align="center">OrbitRing</h1>
<p align="center"><strong>按住一个键，轮盘就在鼠标旁展开。指向目标，松开执行。</strong></p>
<p align="center">适用于 macOS 和 Windows 的开源快捷轮盘 · <a href="Docs/English.md">English</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <a href="https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-macOS-universal.dmg"><strong>下载 macOS 通用版</strong></a> ·
  <a href="https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/OrbitRing-2.5.3-Windows-portable.zip"><strong>下载 Windows 预览版</strong></a> ·
  <a href="https://github.com/powerless520/OrbitRing/releases/tag/v2.5.3">v2.5.3 发布说明与校验文件</a>
</p>

![按住 Option 在鼠标旁唤出轮盘，划向左上方的「下载」，松键后打开下载文件夹](Docs/OrbitRing.gif)

按住 <kbd>⌥ Option</kbd>（Mac）或 <kbd>左 Alt</kbd>（Windows），向左上方划到「下载」，松开就能打开下载文件夹。想发张截图？划向右上方的相机，松键后框选，再粘贴到对话里。

[安装](#安装) · [第一次划选](#快捷操作) · [自定义轮盘](#自定义轮盘) · [工作流](#插件与工作流) · [常见问题](#常见问题) · [使用指南](Docs/Guide.md) · [需求与迭代计划](Docs/Requirements.md) · [贡献者](#贡献者)

> **3.1 开发进度**　[Windows](Windows/README.md) 和 [macOS](Docs/OrbitRing-3.1.md#4-macos-同步) 开发版支持场景编辑、统一导入预览、导入链接和可选的本机 MCP。可先用「检查场景」找出需要修复的步骤，再绑定轮盘或设置独立快捷键。Mac 分区支持[原生应用图标、极简符号和自定义图片](Docs/Guide.md#mac-图标模式)。试用 [10 个场景示例](Windows/Examples/Scenes/)。上方下载链接仍指向已发布的 2.5.3。

## 安装

两个平台的界面均为简体中文。升级前，先从菜单栏或系统托盘退出旧版。

| 平台 | 安装步骤 | 首次使用 |
| --- | --- | --- |
| macOS 14 及以上，Apple 芯片或 Intel | 打开 DMG，把 OrbitRing 拖入「应用程序」，再从那里启动 | 点击「启用全局快捷键」，在「系统设置 → 隐私与安全性 → 输入监控」中允许 OrbitRing |
| Windows 10 / 11 预览版 | 完整解压 ZIP，保留同目录的 `OrbitRing.exe.config`，运行 `OrbitRing.exe` | 需要 .NET Framework 4.8 或更高版本，无需管理员权限 |

Mac 版使用临时签名，未经 Apple 公证。Windows 版未做 Authenticode 签名。可查看[安装包校验方法](Docs/Platforms.md)或[从源码构建](CONTRIBUTING.md#本地开发)。

## 快捷操作

1. 点击 **「试用轮盘」**，移动鼠标熟悉各个方向。试用时不会打开程序、移动窗口或截图。
2. 退出试用，切到其他应用。**按住触发键约 220 毫秒**，等轮盘出现，指向左上方的「下载」并松键。下载文件夹就会打开。
3. 想取消时，**松键前移回圆心**，或按 <kbd>Esc</kbd>。

熟悉方向后，可在「偏好设置」开启[快速划选](Docs/Guide.md#快速划选与取消)。通用轮盘的五个默认动作从正上方开始，按顺时针排列。

| ↑ 上 | ↗ 右上 | ↘ 右下 | ↙ 左下 | ↖ 左上 |
| :---: | :---: | :---: | :---: | :---: |
| 终端 | 选区截图 | 浏览器 | 主目录（访达） | 下载 |

**默认截图直接复制到剪贴板**，按 <kbd>⌘V</kbd> 或 <kbd>Ctrl+V</kbd> 粘贴，桌面不会生成文件。要保留 PNG，把分区的「动作类型」改成「截图存桌面」。

升级会保留已有布局和截图去向。使用 v2.0 或更高版本，可以直接[下载五分区方案](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Five.orbitring.json)，[导入为独立方案](Docs/Guide.md#跨平台方案)后点「设为默认」。

## 自定义轮盘

在「轮盘编辑」里点选分区，再到右侧修改动作、名称或图标。每层可放 3 到 8 个分区。

<details>
<summary>查看五分区轮盘编辑器截图</summary>

![OrbitRing 编辑器左侧显示五分区轮盘，右侧可设置动作、名称和图标](Docs/Editor.png)

</details>

| 想做什么 | 怎么设置 |
| --- | --- |
| 一个分区收纳多个文件夹 | 选择「二级轮盘」，点「编辑二级轮盘」。在父分区内停留约 250 毫秒，外圈出现后再向外划。 |
| 在代码编辑器里用开发工具，在游戏里停用轮盘 | 在「轮盘方案」中点「添加应用」，为每个应用指定方案或选择「在此应用中停用」。[应用规则](Docs/Guide.md#应用专属轮盘) |
| 用指定浏览器打开工作网站 | 选择「打开网址」，填写链接，再为这个分区[指定浏览器](Docs/Guide.md#指定浏览器)。系统默认浏览器保持不变。 |
| 让窗口占半屏，或移到另一台显示器 | 选择「窗口管理」，从 13 种布局中挑一个。Mac 还可预览目标位置。[窗口布局](Docs/Guide.md#窗口管理) |
| 换成暗色轮盘或关闭声音 | 在「外观动效」中切换主题，在「自定义音效」中关闭「启用音效」。[主题与音效](Docs/Guide.md#外观动效与自定义音效) |

下载[极夜](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/PolarNight.theme.json)或[玫瑰玻璃](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/RoseGlass.theme.json)主题，在「外观动效 → 导入主题」里预览。应用主题会保留你的分区和触发键。

Mac 还支持[发送快捷键](Docs/Guide.md#把快捷键放进轮盘)、[划词翻译与搜索](Docs/Guide.md#划词工具)、[收藏夹、最近文件和剪贴板历史](Docs/Guide.md#效率工具)。[查看两端功能差异](Docs/Guide.md#平台差异)

## 插件与工作流

想一键打开下载文件夹和终端？下载[日常工作台](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Desk.plugin.json)插件，把「下载工作区」绑定到一个分区。下次划向它，文件管理器和终端就会打开同一个目录。

1. 先选中准备替换的分区，进入「插件 → 导入文件」。
2. 核对全部步骤和网址，安装后手动启用。
3. 在「下载工作区」旁点「绑定当前分区」，确认替换。

也可以用表单编排自己的工作流。**「逐步试运行」中的「运行第 N 步」会实际执行这一步**。[查看图文教程](Docs/Plugins.md) · [下载开发助手](https://github.com/powerless520/OrbitRing/releases/download/v2.5.3/Developer.plugin.json)

## 常见问题

**按住触发键没有反应？** 先看右上角是否显示「监听中」。在 Mac 上授权后，切回 OrbitRing 让它重新检查权限。若仍提示启用，从菜单栏彻底退出，再打开刚才授权的那份应用。只在某个应用里失效时，检查该应用是否被设为停用。[排查触发与授权问题](Docs/Guide.md#触发与权限)

**截图后找不到文件？** 新版默认把图片放进剪贴板。先在聊天窗口粘贴试试。若没有出现框选光标，确认已退出「试用轮盘」。Mac 首次截图还可能需要单独授予[屏幕录制权限](Docs/Guide.md#mac-要开哪些权限)。

**关掉编辑器后怎么再打开？** Mac 点菜单栏图标，选择「编辑轮盘」。Windows 双击系统托盘图标。关闭编辑器后仍可使用轮盘。

## 隐私

全局监听不记录键入的文字。自动划词和剪贴板历史默认关闭，截图复制无需开启历史。轮盘配置保存在本机。网页翻译和搜索会把原文放进网址，分享插件或方案前也请检查其中的链接和路径。[权限和数据说明](Docs/Guide.md#隐私)

## 贡献者

OrbitRing 由 [@powerless520](https://github.com/powerless520) 创建和维护。感谢 [@hind3ight](https://github.com/hind3ight) 贡献 [Windows 设置备份与恢复](https://github.com/powerless520/OrbitRing/pull/1)，并改进[跨平台字符计数与 Windows 空闲检测](https://github.com/powerless520/OrbitRing/pull/2)。

[所有贡献者](https://github.com/powerless520/OrbitRing/graphs/contributors) · [贡献指南](CONTRIBUTING.md) · [报告问题或提出建议](https://github.com/powerless520/OrbitRing/issues/new/choose)

OrbitRing 采用 [MIT 许可证](LICENSE)，允许商用、修改和分发。分发时请保留版权与许可声明。
