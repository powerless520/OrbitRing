<p align="center"><img src="Docs/Icon.png" width="108" alt="OrbitRing"></p>
<h1 align="center">OrbitRing</h1>
<p align="center"><a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-6547ec.svg" alt="MIT License"></a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="https://github.com/powerless520/OrbitRing/issues/new/choose">反馈问题</a></p>
<p align="center">按住快捷键，指向工具，松开执行。<br>A radial launcher for macOS and Windows. Hold, point, release.</p>
<p align="center"><a href="https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/OrbitRing-2.4.0-macOS-universal.dmg"><strong>下载 macOS 通用版</strong></a> · <a href="https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/OrbitRing-2.4.0-Windows-portable.zip"><strong>下载 Windows 预览版</strong></a> · <a href="https://github.com/powerless520/OrbitRing/releases/latest">v2.4.0 与校验文件</a></p>
<p align="center"><a href="#安装">安装</a> · <a href="#插件与工作流">插件与工作流</a> · <a href="#分享主题">分享主题</a> · <a href="#跨平台方案">方案迁移</a> · <a href="#快捷操作">快捷操作</a> · <a href="Docs/Platforms.md">平台支持</a> · <a href="Docs/English.md">English</a></p>

![OrbitRing 轮盘编辑器](Docs/Editor.png)

## 安装

两端使用简体中文界面。macOS 为完整版，Windows 为公开预览版。Linux 仍在规划中。

### Windows 10 / 11 预览版

下载 Windows 便携 ZIP，完整解压到可写目录后运行 `OrbitRing.exe`。保留同目录中的 `.exe.config`。无需管理员权限，需 [.NET Framework 4.8 或更高版本](https://learn.microsoft.com/en-us/dotnet/framework/install/on-windows-and-server)。程序没有 Authenticode 签名。

默认按住**左 Alt** 约 220 毫秒，移动选择，松开执行。可在偏好设置改用左 Ctrl 或左 Shift。关闭编辑器后常驻系统托盘，双击托盘图标重新打开，右键暂停或退出。截图只覆盖鼠标所在显示器。

![Windows 预览版实机渲染](Docs/Windows.png)

| 功能 | macOS | Windows 预览版 |
| --- | --- | --- |
| 按住唤出、二级轮盘、试用与多套方案 | 支持 | 支持 |
| 选区截图到桌面或剪贴板、文件夹、终端、应用、网址 | 支持 | 支持 |
| 窗口布局 | 13 种，带目标框预览 | 13 种，部分窗口受系统限制 |
| 自定义名称、图标、按住时长、直径 | 支持 | 支持 |
| 按应用切换或停用 | 按应用标识匹配 | 按本机程序完整路径匹配 |
| 浏览器和网址 | 跟随系统或单独指定 | 跟随系统或选择已注册的浏览器 |
| 外观、动效与主题分享 | 支持 | 支持 |
| 插件与多步工作流 | 支持 | 支持 |
| 自定义音效 | WAV、AIFF、MP3、M4A 等 | 16 位 PCM WAV |
| 划词、剪贴板历史、快捷键发送 | 支持 | 暂未提供 |

#### Windows 外观与声音

在「外观动效」切换经典、磨砂玻璃、霓虹或极简暗色。点「自选」更改高亮颜色。「轻弹」「淡入」「旋入」可调节为 80–320 毫秒，也可以关闭。Windows 使用半透明渐变和高光表现玻璃质感，无需截取桌面。系统禁用窗口动画或开启高对比度时，唤出动画会关闭。

| 霓虹 | 磨砂玻璃 |
| --- | --- |
| ![Windows 霓虹](Docs/WindowsNeon.png) | ![Windows 磨砂玻璃](Docs/WindowsGlass.png) |

打开「自定义音效」，可以选择清透玻璃、轻机械或电子脉冲，调节音量并按操作试听。唤出、切换、确认和取消都可单独替换成 16 位 PCM WAV，支持 8–192 kHz 单声道或双声道。单个文件最多 2 MB，切换音效最长 0.5 秒，其他最长 2 秒。自定义音效优先于内置音色，点「恢复」即可切回。

<details><summary>查看 Windows 音效设置</summary>

![Windows 自定义音效](Docs/WindowsAudio.png)

</details>

#### Windows 应用规则

1. 点击「轮盘方案」新建或选择方案。编辑、试用或导入只改变编辑器中的选择。从 2.0 升级后，原来选中的方案会成为默认轮盘。
2. 点击「添加应用」，选择要绑定的本机 `.exe`。例如为代码编辑器指定「开发工具」，同时把游戏设为「在此应用中停用」。
3. 在右侧列表切换绑定，或点击「移除」恢复跟随默认。全局轮盘可通过「设为默认」或托盘右键菜单切换。

程序移动后需要重新绑定。设置过规则时，如果无法确认前台应用的路径，本次唤出会取消。切换前台窗口同样会取消正在进行的手势。

![Windows 应用规则](Docs/WindowsRules.png)

#### Windows 浏览器选择

在「打开浏览器」或「打开网址」中选择「跟随系统」或已安装的浏览器。切换这两种动作时会保留浏览器。列表来自 Windows 的 HTTP 和 HTTPS 注册信息，可点「刷新」重新读取。指定浏览器不可用时会提示重新选择，不会改用其他浏览器。

<details><summary>查看 Windows 浏览器选择界面</summary>

![Windows 浏览器选择](Docs/WindowsBrowser.png)

</details>

### macOS 14 及以上

在 [Releases](https://github.com/powerless520/OrbitRing/releases/latest) 的 Assets 区域下载以 `.dmg` 结尾的文件，打开磁盘映像，将 OrbitRing 拖入 Applications，再从「应用程序」启动。升级前先从菜单栏退出旧版。

当前应用使用本地临时签名，未使用 Developer ID 签名或 Apple 公证。如果 macOS 阻止运行，请检查源码后在本机编译。下载同名的 `.dmg.sha256` 文件可[核对安装包](Docs/Platforms.md#macos)。

### 从源码安装 macOS 版

安装 Xcode 或包含 Swift 5.9 及以上版本的命令行工具。在终端执行以下命令。

```sh
git clone https://github.com/powerless520/OrbitRing.git
cd OrbitRing
./build.sh
open OrbitRing.app
```

默认针对本机架构编译，生成的 `OrbitRing.app` 可直接运行。长期使用建议先把应用拖入「应用程序」再授权。升级时先从菜单栏退出旧版，替换原应用，再重新启动。

Windows 构建命令见 [Windows 说明](Windows/README.md)。

## 插件与工作流

想在查看下载文件时顺手打开终端？可以把这两步放进同一个分区。macOS 和 Windows 使用同一份 `.plugin.json` 文件。

### 用表单创建工作流

从 v2.4 起，在「插件」里点「新建」或「新建插件」，就能在表单里编辑示例工作流。把两个目录都改成「文档」，即可让文件管理器和终端打开同一个文档目录。

- 左侧管理插件名称和动作，右侧编辑执行顺序。拖动序号或点上下箭头可以排序。
- 点击「添加步骤」后选择操作。编辑器会提示有问题的步骤，例如网址缺少域名或最后一步是等待。
- 「逐步试运行」会先显示目标。**点击「运行第 N 步」会实际执行该步**，可跳过或返回编辑。试运行时选择的应用只用于当前步骤。
- 点「预览步骤」核对所有动作，确认安装后再启用并绑定分区。替换已有插件会清除本机应用绑定并停用。

![在 macOS 上编辑工作流](Docs/Workflow.png)

<details><summary>查看 Windows 工作流编辑器和 Mac 试运行窗口</summary>

![Windows 工作流编辑器](Docs/WindowsWorkflow.png)

![逐步试运行](Docs/Trial.png)

</details>

### 直接使用示例插件

1. 下载[日常工作台](https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/Desk.plugin.json)，在轮盘编辑器里选中准备替换的分区，点击「插件 → 导入文件」。
2. 核对预览中的步骤和网址，点击「安装插件」，再手动启用。安装和启用都不会运行工作流。
3. 在「下载工作区」旁点击「绑定当前分区」，确认替换。下次划向该分区并松手，就会打开下载文件夹，等待 350 毫秒，再在同一目录打开终端。

另一个示例[开发助手](https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/Developer.plugin.json)提供「开始开发」和「项目入口」。前者需要先给 `editor` 选择本机编辑器，后者会打开项目主页和问题列表。可从菜单栏或系统托盘选择「停止工作流」取消剩余步骤。

![macOS 插件管理](Docs/Plugins.png)

<details><summary>查看 Windows 插件管理</summary>

![Windows 插件管理](Docs/WindowsPlugins.png)

</details>

点击「编辑 JSON」可以查看或修改源码。插件只允许组合六种内置操作，不接受脚本和命令行。导出插件会保留网址，分享前请检查。导出轮盘方案时，插件分区统一标为「待配置」，需另行导入插件并绑定。[查看插件开发指南](Docs/Plugins.md) · [JSON Schema](Docs/OrbitRingPlugin.schema.json)

## 分享主题

从 v2.2 起，macOS 与 Windows 使用同一种主题文件。进入「外观动效」，点击「导出主题」即可保存 `.theme.json`。另一台电脑点击「导入主题」，先用自己的轮盘预览、重播，再选择「应用主题」或取消。

| 示例主题 | 外观 | 动效 | 内置音色 |
| --- | --- | --- | --- |
| [下载极夜](https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/PolarNight.theme.json) | 霓虹、自选蓝色 | 旋入 190 ms | 电子脉冲 |
| [下载玫瑰玻璃](https://github.com/powerless520/OrbitRing/releases/download/v2.4.0/RoseGlass.theme.json) | 磨砂玻璃、玫红色、54% 不透明度 | 淡入 220 ms | 轻机械 |

主题对当前设备上的所有轮盘生效。导入只更新外观、高亮色、动效、不透明度和内置音色。不会更改分区、应用规则、触发键、静音、音量和本机音频。主题文件上限为 16 KB，与「导出方案」生成的动作配置分开使用。

<p align="center"><img src="Docs/ThemePreview.png" width="410" alt="在 macOS 上预览来自 Windows 的玫瑰玻璃主题"></p>

## 跨平台方案

1. 在 Mac 选择「轮盘方案 → 导出方案 → 跨平台」，或在 Windows 点「导出」。只在 Mac 之间使用时，可选择「macOS 完整方案」保留原生动作。
2. 在目标电脑点「导入方案」或「导入」，检查预览后确认。导入会创建独立副本，不会自动切换到该方案或执行动作。
3. 从方案列表选中副本，点击「定位待配置」可依次跳转到缺失动作的主分区或子分区。重新选择本机动作和目标，原来的显示名称和图标提示会保留。

<details><summary>查看二级轮盘待配置分区示例</summary>

![定位待配置的子分区](Docs/Pending.png)

</details>

通用 JSON 保留分区顺序、名称、二级结构、截图、系统默认浏览器、普通 HTTP(S) 网址、回收站和窗口布局。主目录、桌面、文档、下载目录会映射到另一端的对应位置。专属应用、指定浏览器、非通用路径及平台特有动作只保留位置和标签。网址及显示名称可能含私人信息，分享前请检查。两端图标库不同，外观可能有所差异。

可先试用[通用示例方案](Shared/Example.orbitring.json)。Windows 也能读取旧版 macOS 方案 1–6。通用方案格式 7 需使用 OrbitRing 2.0 或更高版本。

## 检查更新

macOS 从菜单栏或「偏好设置」进入，Windows 从编辑器或托盘进入「检查更新」。仅在点击后查询 GitHub 最新正式版本，确认后打开发布页，不后台下载或安装。更新前从菜单栏或托盘退出旧版。

## 快捷操作

以下操作说明和界面以 macOS 版为例。

1. 在编辑器中点击「试用轮盘」。可以按住 ⌥ Option 移动后松开，也可以点击分区。试用不执行实际动作，无需授权。
2. 点击右上角「启用全局快捷键」，在「系统设置 → 隐私与安全性 → 输入监控」中允许 OrbitRing。若系统提示重启应用，请从菜单栏退出后再打开。
3. 看到「监听中」后，在其他应用中按住 **⌥ Option 约 220 毫秒**，将鼠标移向高亮分区，**松键执行**。无需点击鼠标。
4. 想取消时，移回圆心再松开，或按 Esc。鼠标点击、滚动和其他快捷键也会取消。OrbitRing 不拦截事件，下层应用仍能收到点击和按键。

关闭编辑器后应用常驻菜单栏，可随时暂停、恢复、编辑或退出。屏幕边缘的轮盘会向内移动，此时需要把鼠标移入实际分区。

| 默认方向 | 动作 |
| --- | --- |
| 上 | 框选截图，PNG 保存至桌面 |
| 右上 | 打开下载文件夹 |
| 右下 | 打开系统终端，可指定工作目录 |
| 下 | 打开浏览器，新建轮盘默认跟随系统，可单独指定 Safari 或第三方浏览器 |
| 左下 | 在访达打开主目录 |
| 左上 | 框选截图并复制到剪贴板 |

首次截图可能需要在「隐私与安全性 → 屏幕与系统录音」中另行授权。不使用截图时，无需授予该权限。

## 窗口管理

在「轮盘方案 → 新建」里选择「窗口管理」，设为默认轮盘或绑定目标应用。也可以将原有分区的动作类型切换到「窗口管理」，从 13 种布局里任选一种。升级不会替换已有轮盘。

![窗口布局选择和八方向轮盘](Docs/WindowLayouts.png)

1. 点击「试用布局」查看目标区域。试用使用示例窗口大小，不会移动真实窗口，也无需辅助功能权限。
2. 跨应用调整需要「系统设置 → 隐私与安全性 → 辅助功能」中的 OrbitRing 授权。回到目标窗口，按住触发键，指向布局，确认高亮框后松键。回到圆心或按 Esc 取消。
3. 在预设的底部「更多」停留约 250 毫秒，向外滑动选择居中、上一屏、下一屏或还原窗口。上下半屏可以在编辑器里自行添加。

<p align="center"><img src="Docs/WindowMore.png" width="410" alt="更多布局的二级轮盘"></p>

| 操作 | 行为 |
| --- | --- |
| 左右半屏、上下半屏、四角 | 以可用桌面为基准，避开菜单栏和 Dock。跨屏窗口以占用面积最大的显示器为准。 |
| 最大化、居中 | 最大化填满可用桌面，不进入 macOS 全屏空间。居中尽量保留原尺寸。 |
| 上一屏、下一屏 | 在扩展显示器之间循环切换，按目标屏幕可用空间等比换算各轴的位置与尺寸。仅一块显示器时给出提示。 |
| 还原窗口 | 连续使用多次布局后，可回到首次调整前的窗口位置和大小。手动移动后重新布局会以新位置为起点，原显示器断开时尽量让标题栏保持可见。 |

布局只对唤出轮盘时的前台窗口生效。窗口或焦点变化会取消操作。全屏窗口、对话框和部分应用自定义窗口可能无法调整，最小尺寸限制也可能让结果与预览略有差异。启用自动划词后，若系统返回选区，将优先出现划词轮盘。

还原记录仅在当前 OrbitRing 会话中保存，最多记录最近 32 个已调整的窗口，不包含窗口标题或正文。轮盘 JSON 只保存布局操作，不含窗口坐标。含窗口布局的方案需使用 v1.9.0 或更高版本导入。

## 划词工具

在「效率工具 → 划词工具」里输入文字，或点击「示例」和「试用划词轮盘」。这里无需辅助功能权限。也可以在菜单栏或自定义分区中打开「划词工具」手动输入。

![使用划词工具排版 JSON](Docs/TextTools.png)

跨应用使用时，打开右上角「选中文字时使用划词轮盘」，允许 macOS 辅助功能权限，再回到目标应用中选中文字，按住轮盘触发键。指向一个分区松手，先预览结果，再决定是否复制或打开网页。没有选区、读取失败、安全输入或未授权时，仍使用原轮盘。设置了「在此应用中停用」的应用不会唤出任一轮盘。

<p align="center"><img src="Docs/TextWheel.png" width="380" alt="翻译、搜索、大小写、JSON 和时间戳六个分区"></p>

| 操作 | 用法 |
| --- | --- |
| 系统翻译 | 在支持的 macOS 14.4 及以上版本中点击「使用系统翻译」，由 macOS 处理。自行构建时需使用包含 Translation 框架的 Swift 6 工具链。 |
| 网页翻译 | 选择目标语言后点击「打开 Google 翻译」，支持简体中文、英语、日语、韩语和法语。 |
| 网页搜索 | 选择 Google、Bing 或百度，检查原文并点击对应的搜索按钮。 |
| 大写、小写 | 本地转换大小写，保留空格和换行。 |
| JSON | 本地格式化或压缩，只调整字符串外部的空白，保留字段顺序、数字原文与转义。最多嵌套 64 层。 |
| 时间戳 | 在本机转换 Unix 秒、毫秒、含时区的 ISO 8601 或本地时间。可切换单位消除歧义，输出本地时间、UTC、秒和毫秒。 |

<details><summary>查看系统翻译和网页翻译面板</summary>

<p align="center"><img src="Docs/TextTranslation.png" width="610" alt="翻译方式选择和原文提交提示"></p>

</details>

自动划词默认关闭。开启后只在唤出轮盘时请求当前选区，最多 64 KB，不模拟复制，不把选区写入轮盘配置或导出文件。部分应用不向辅助功能提供选区，可用手动输入。网页按钮会将原文放入浏览器链接，可能留下浏览记录，请勿提交敏感信息。编码后的网页链接上限为 8 KB。含「划词工具」分区的方案需要 v1.8.0 及以上版本导入。

## 效率工具

在主窗口打开「效率工具」管理内容，或从菜单栏直接打开收藏夹、最近文件和剪贴板历史。想用轮盘访问它们，可以新建「日常效率」方案并设为默认，或把任意分区的「动作类型」换成相应工具。试用模式不会打开列表。

![管理收藏夹、剪贴板历史与登录启动](Docs/Tools.png)

在轮盘上选中任一工具后松键，鼠标旁会出现搜索面板。输入关键词，用 ↑ ↓ 选择，按 Return 打开或复制，按 Esc 关闭。选择历史文字只会把它复制回系统剪贴板，回到目标应用后按 ⌘V 粘贴。

<p align="center"><img src="Docs/QuickTools.png" width="514" alt="鼠标旁的快捷搜索面板"></p>

- **收藏夹**。从访达拖入文件、文件夹、应用，或添加 HTTP / HTTPS 网址。最多保存 100 项。向上箭头可将项目置顶，移除收藏不会删除原文件。
- **最近文件**。打开列表时通过 Spotlight 查询最近 30 天在桌面、文稿和下载目录使用过的已索引文件，最多显示 30 项。点击星标加入收藏。索引状态及文件访问权限会影响结果。
- **剪贴板历史**。默认关闭。打开后仅收录新复制的纯文本，自动去重，最多保留 20 条，每条不超过 16 KB。可单条删除或清空。关闭、休眠、退出应用或切换用户会话时清空历史，不会清空系统剪贴板。若系统限制自动读取，请在 macOS 的粘贴权限设置中检查 OrbitRing。
- **登录时启动**。建议先把 OrbitRing 放入「应用程序」，再打开左下角的开关。登录项由 macOS 管理，如提示需要批准，请点击设置入口。关闭开关即可取消注册。

剪贴板历史只保留在内存中，会跳过标记为保密或临时的内容，**没有标记的密码等敏感文本仍可能被记录**。收藏路径和网址只存在本机。导出的 JSON 只包含工具入口，不包含收藏内容、剪贴板数据、最近文件或开关状态。含效率工具的方案需要 v1.7.0 或更高版本导入。

## 外观动效与自定义音效

点击「外观动效」可切换经典、磨砂玻璃、霓虹或极简暗色。左侧按实际大小预览主轮盘，点击「试用轮盘」可在桌面上查看主轮盘和二级轮盘。主题对这台 Mac 上的全部方案生效。

| 磨砂玻璃 | 霓虹 | 极简暗色 |
| --- | --- | --- |
| ![磨砂玻璃](Docs/Theme-glass.png) | ![霓虹](Docs/Theme-neon.png) | ![极简暗色](Docs/Theme-graphite.png) |

- **高亮颜色**。在预设色右侧点彩色加号选择任意高亮色。磨砂玻璃可调节不透明度，极简暗色用浅色选区和高亮色描边。桌面模糊由 macOS 合成，无需录制屏幕。
- **唤出动效**。可选择轻弹、淡入、旋入或关闭，时长为 80 至 320 毫秒。点「重播」重新观察效果。系统的减少动态效果、降低透明度设置优先生效。动效时长不会改变触发延时。
- **声音**。在「偏好设置」中选择清透玻璃、轻机械或电子脉冲。点击「外观动效」页底部的「音效」或「偏好设置」里的「自定义音效」，可以为唤出、切换、确认和取消分别导入声音，按播放按钮试听，点回转箭头恢复内置音效。
- **文件限制**。支持系统可解码的 WAV、AIFF、MP3、M4A 等音频，每个文件不超过 2 MB。切换分区音效最长 0.5 秒，其他音效最长 2 秒。导入失败会保留原有音效。

自定义声音以本地副本保存在 `~/Library/Application Support/OrbitRing/Sounds/`，移动原文件不会影响使用。轮盘 JSON 不含外观、个人音频或其来源路径。恢复默认外观只重置主题、高亮色和动效，不改变分区、应用绑定、触发键或声音。

<details><summary>查看音效设置</summary>

<p align="center"><img src="Docs/Sounds.png" width="514" alt="按四种操作导入、试听和恢复音效"></p>

</details>

## 把快捷键放进轮盘

在「轮盘方案 → 新建」中选择「文本编辑」，就能获得复制、粘贴、查找、全选、撤销和重做六个分区。将方案绑定到常用编辑器，或设为默认后使用。新建方案本身不会更改现有绑定。

![文本编辑轮盘与快捷键设置](Docs/Keyboard.png)

1. 在「轮盘编辑」里选择分区，把动作类型设为「按下快捷键」。
2. 点击「录制」，按下一个组合键，例如 ⇧⌘P，或点选常用操作，再点「保存快捷键」。按 Esc 取消。可使用 ⌘、⌥、⌃、⇧ 搭配主键，或单独使用 F1 至 F20。按键按美式键盘物理位置标注。
3. 「试用轮盘」只展示快捷键。要向其他应用发送，请点击「开启辅助功能」，在「系统设置 → 隐私与安全性 → 辅助功能」中允许 OrbitRing。录制和试用无需该权限。
4. 回到目标窗口，按住轮盘触发键并移动到目标分区。圆心会显示即将发送的组合键，松开全部触发键后执行一次。

<p align="center"><img src="Docs/Recorder.png" width="450" alt="快捷键录制窗口"></p>

当应用或窗口改变、焦点无法确认，或触发键未在半秒内完全松开时，OrbitRing 会取消发送。部分应用、受保护输入框和系统保留快捷键可能无法响应。此功能面向应用内操作，每个分区只发送一组按键，不支持连续宏。含快捷键的方案需要 v1.5.0 或以上版本导入。

## 指定浏览器

每个分区独立选择浏览器，不会改变 macOS 的默认设置。比如工作台用 Chrome，个人书签用 Safari。

- **只启动浏览器**。点选底部「浏览器」分区，或将动作类型设为「打开浏览器」。在右侧「浏览器」下拉列表选择「跟随系统」、Safari 或另一款已安装的浏览器。
- **用指定浏览器访问网址**。选「打开网址」，输入完整的 HTTP 或 HTTPS 链接，在「网址」右侧选择浏览器。在两种动作之间切换会保留浏览器选择。
- **列表中找不到浏览器**。先打开一次新安装的浏览器，再点击列表右上角的刷新按钮。OrbitRing 列出向 macOS 注册了 HTTP 和 HTTPS 的浏览器。指定浏览器不可用时会提示重新选择，网址不会被自动交给其他浏览器。

升级后，旧版预设的 Safari 分区仍使用 Safari，旧网址动作仍跟随系统。方案导出时只记录指定浏览器的应用标识。含浏览器新功能的 JSON 方案请使用 v1.4.0 或更高版本导入。

![为 GitHub 分区单独选择 Safari](Docs/Website.png)

## 自定义动作

- **编辑轮盘**。每层容纳 3 到 8 个分区。拖动分区交换位置，或把一个应用、文件夹从访达拖到分区上，确认后替换。右侧可以改名称、图标与目标。「运行此动作」会实际执行。
- **二级轮盘**。将动作类型改为「二级轮盘」，点击「编辑二级轮盘」设置子分区。按住触发键时，在带箭头的分区停留约 250 毫秒，再向外滑到子分区松手。停在父分区直接松手不会执行动作。
- **接入自动化**。在 macOS「快捷指令」应用里创建指令，例如「进入开发」依次打开项目目录、编辑器与文档。在轮盘中选择「运行快捷指令」，填写相同的名称。请核对指令内容后再运行。
- **快速划选**。在「偏好设置」中手动开启。按住触发键迅速向目标方向移动，达到距离要求即可提前唤出，不必等满延时。屏幕边缘或短距离移动仍采用普通长按。
- **触发与反馈**。可设置 Option、Control、Shift 或 Option + Command，调整按住时长、直径、高亮色和声音。可选触控板触觉反馈，需要设备支持。快速划选与触觉反馈默认关闭。

<p align="center"><img src="Docs/Outer.png" width="460" alt="二级轮盘向外展开，选中下载文件夹"></p>

## 应用专属轮盘

「轮盘方案」里可以复制当前布局、从基础工具开始，或使用「开发与文件」预设。选中方案后点击「添加应用」，可以从正在运行的应用或访达中选择。每个应用可绑定一个方案，也可以选择「在此应用中停用」。

编辑某个方案不会自动将其设为全局默认。通过菜单栏的「默认轮盘」可以直接切换方案，指定应用的规则仍优先。切换前台应用会取消正在进行的手势。所有更改都自动保存在本机。

Mac 上也可以切到目标应用，点菜单栏里的 OrbitRing →「当前应用」，选择专属方案、停用或「跟随默认轮盘」。后者会移除该应用的单独规则，今后随全局默认方案变化。

在「轮盘方案」左下角可导入或导出单个 JSON 方案。用户主目录会缩写成 `~`。导出不含应用绑定和全局偏好，分享前仍请检查文件中的路径、网址和快捷指令名称。导入前可预览所有动作，确认后创建独立副本，不会自动执行或切换默认轮盘。

![按应用切换轮盘方案](Docs/Profiles.png)

<details><summary>查看偏好设置</summary>

![偏好设置](Docs/Settings.png)

</details>

## 隐私

全局监听仅判断事件类型、修饰键状态、指针位置和前台应用标识，不记录键入的文字。快捷键录制仅在录制窗口获得焦点时进行，只保存用户确认的组合键。发送快捷键时，OrbitRing 通过辅助功能核对目标窗口。自动划词和剪贴板历史分别需要主动开启。只有启用自动划词后，轮盘才会尝试读取前台应用的选中文字。路径、网址、组合键、快捷指令名称和应用规则保存在本机。OrbitRing 不上传配置、剪贴板历史或文件列表。系统翻译由 macOS 处理，网页搜索和网页翻译只在点击相应按钮后由浏览器打开。

## 开发和打包

macOS 版使用 Swift、AppKit 与 SwiftUI。可通过 Xcode 打开 `Package.swift`。Windows 版使用 C#、WPF 与 .NET Framework 4.8。

```sh
swift test
./build.sh --universal
./Scripts/package-macos.sh
```

打包脚本在 `dist/` 生成通用 DMG 及 SHA-256 校验文件。GitHub Actions 的 **Test and package OrbitRing** 工作流手动运行时生成两端构建产物。推送与应用版本匹配的正式标签会在两端均验证通过后[创建 GitHub Release](Docs/Platforms.md#发布流程)。

| 模块 | 职责 |
| --- | --- |
| `TriggerMonitor.swift` | 监听修饰键、处理组合键和手势取消 |
| `Geometry.swift`、`WheelGesture.swift` | 区域命中、快速划选、二级轮盘状态 |
| `WheelOverlay.swift`、`RingView.swift` | 悬浮窗口和轮盘绘制 |
| `Configuration.swift`、`ProfilesView.swift` | 配置迁移、方案和应用规则 |
| `Actions.swift`、`ActionEditor.swift` | 动作定义、输入校验、执行和编辑 |
| `BrowserCatalog.swift`、`BrowserPicker.swift` | 已安装浏览器、默认浏览器和分区选择 |
| `KeyChord.swift`、`ChordRecorder.swift`、`KeySender.swift` | 组合键录制、校验与原窗口定向发送 |
| `Appearance.swift`、`AppearanceEditor.swift`、`ThemeArchive.swift` | 主题导入导出、桌面毛玻璃、高亮色与动效 |
| `PluginManifest.swift`、`PluginLibrary.swift`、`PluginCenter.swift` | 插件格式校验、工作流执行和插件管理 |
| `WorkflowDraft.swift`、`WorkflowEditor.swift`、`WorkflowTrial.swift` | 可视化编辑、步骤排序、参数校验和逐步试运行 |
| `RingAudio.swift`、`SoundLibrary.swift`、`SoundEditor.swift` | 本地合成、导入和试听声音 |
| `ClipboardHistory.swift`、`Toolbox.swift`、`ToolboxView.swift`、`ToolPanel.swift` | 效率工具、临时面板与登录项 |
| `SelectionReader.swift`、`TextOperations.swift`、`TextWorkbench.swift`、`TextPanel.swift` | 选区读取、划词轮盘、文本转换与结果面板 |
| `WindowLayout.swift`、`WindowManager.swift`、`WindowPicker.swift`、`WindowGuide.swift` | 布局计算、窗口定位、预览与还原 |

从 1.0 升级后，原布局会成为「通用轮盘」，旧配置保留在原键下。由于临时签名会随代码变化，重新构建后 macOS 可能要求重新授权。

## 参与贡献与许可

欢迎通过 [Issues](https://github.com/powerless520/OrbitRing/issues) 报告问题或讨论新功能，提交代码前可参考[贡献指南](CONTRIBUTING.md)。

OrbitRing 采用 [MIT License](LICENSE)，Copyright (c) 2026 powerless520。允许使用、修改、分发和商用。分发软件副本或实质性部分时，请保留版权声明和许可声明。完整协议随应用和 DMG 一起提供，可从菜单栏「开源许可 · MIT」查看。
