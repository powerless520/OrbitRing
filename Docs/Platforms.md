# Vekori 安装包与平台支持

[Vekori v3.1.1 发布页](https://github.com/powerless520/Vekori/releases/tag/v3.1.1)提供 Mac 通用 DMG、Windows 便携 ZIP 和对应的 SHA-256 文件。旧版 OrbitRing 如果无法检查更新，可直接打开此页。升级前退出旧程序，保留原设置目录。若在 Windows 注册过导入链接，先在旧程序中注销协议，再从新版本重新注册。

| 平台 | 当前状态 | 交付方式 |
| --- | --- | --- |
| macOS 14+，Apple 芯片 | 完整版 | 通用 DMG |
| macOS 14+，Intel | 已交叉编译，未在 Intel 硬件上验证 | 同一份通用 DMG |
| Windows 10 / 11 | WPF 预览版，已在 Windows 构建机启动并检查渲染 | .NET Framework 4.8 AnyCPU 便携 ZIP |
| Linux | 规划中 | 暂无安装包 |

## 引擎与回退

v3.1.1 重打包后，Mac 和 Windows 的正式安装包默认选用 Rust 核心，界面和权限处理保留在平台端。用户无需安装 Rust。已下载旧版 v3.1.1 的用户请手动重新下载并使用对应的新校验文件。查看[当前引擎与临时回退](Guide.md#查看引擎与临时回退)。

## macOS

先退出旧版，打开 DMG 并将应用拖入「应用程序」。macOS 版使用临时签名，没有 Developer ID 签名或 Apple 公证。从源码编译需要 Xcode、Rust 和 Cargo。执行 `rustup target add aarch64-apple-darwin x86_64-apple-darwin` 补齐双架构目标，再用 `./build.sh` 编译本机应用。运行 `./Scripts/package-macos.sh` 生成通用安装包。

在同一目录下载 DMG 和校验文件后运行以下命令。

```sh
shasum -a 256 -c Vekori-*.dmg.sha256
```

## Windows

完整解压 ZIP，保留同目录中的配置文件、TinyPinyin.dll 和 `native` 目录，启动 `Vekori.exe`。应用使用当前账户权限，配置保存到 `%LOCALAPPDATA%\OrbitRing\settings-v2.json`。升级前从托盘退出旧版，再解压新版本。程序未做 Authenticode 签名。需要 [.NET Framework 4.8 或更新版本](https://learn.microsoft.com/en-us/dotnet/framework/install/on-windows-and-server)。

在 PowerShell 中核对下载的 ZIP。以下示例只检查一个安装包。

```powershell
$zip = Get-ChildItem -File Vekori-*-Windows-portable.zip | Select-Object -First 1
$expected = (Get-Content -Raw ($zip.FullName + '.sha256')).Split(' ')[0]
if ((Get-FileHash -Algorithm SHA256 $zip.FullName).Hash -ne $expected) { throw "校验失败" }
```

在 Windows 开发环境的项目根目录运行以下命令。需要 .NET 8 SDK、.NET Framework 4.8 编译引用、稳定版 Rust MSVC 工具链和对应的 Visual C++ 构建工具与 Windows SDK。

```powershell
rustup target add x86_64-pc-windows-msvc i686-pc-windows-msvc aarch64-pc-windows-msvc
dotnet run --project Windows/Tests/Tests.csproj
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
./Scripts/package-windows.ps1
```

Windows 工作流在独立机器上执行应用自检。测试渲染轮盘编辑器、方案列表、插件管理、工作流编辑器和浏览器选择界面，使用测试窗口自身验证绑定与停用，检查本机浏览器发现，并打开再取消轮盘。测试不访问用户配置，也不触发真实快捷动作。实体键盘、混合缩放显示器与受限程序需要另行实机验证。

启用应用规则后，Windows 版仅在唤出时使用[前台程序路径查询](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-queryfullprocessimagenamew)匹配本机规则，不保存窗口标题或使用记录。浏览器列表从[已注册的浏览器](https://learn.microsoft.com/en-us/windows/win32/shell/start-menu-reg)和系统默认关联中解析，不修改注册表。未注册的便携浏览器可能不会出现在列表中。

## 方案迁移

[跨平台 JSON Schema](OrbitRingProfile.schema.json) 描述 v7 可移植文件。新导出写入 `portable: true`，旧 Windows 文件缺少此字段仍可读取。Mac 完整备份和本机设置保留各自的格式。导入只创建副本，原文件、默认轮盘、应用规则和插件设置不变。

方案版本 7 使用 `format: OrbitRing`，`platform` 为 `macOS` 或 `windows`，每个分区保留 ID、名称、顺序、图标提示和动作类型。导入时生成新的 ID，防止与原方案混淆。两层分区分别支持 3 到 8 个项目，整个文件上限为 512 KB。

跨平台方案名最多 24 个 Unicode 标量，分区名称和图标提示各最多 128 个。两端按 NFC 规范化后的文本计数，文件保留原始写法。例如 `😀` 和 `é` 各占 1 个，`👩‍💻` 占 3 个。重名导入会为 ` (2)` 等后缀预留空间。Rust 版本按完整字素截取前缀，避免把肤色、国旗和连写表情拆开。旧版本的 Windows 可能仍会拒绝含有较多表情的名称。

- 两端互通的动作包括截图、截图到剪贴板、默认浏览器、HTTP(S) 网址、回收站、窗口布局、二级轮盘、终端与常用文件夹。
- 通用位置为 `~`、`~/Downloads`、`~/Desktop` 与 `~/Documents`。终端可不指定目录。
- 指定浏览器、本机程序、非通用路径与系统专属动作会变为 `unassigned`。不传输可执行程序、不猜测本地快捷键、不自动运行动作。
- Windows 兼容旧版 Mac 方案，在导入时进行同样的转换。Mac 完整导出仍可保留平台原有动作。
- [五分区基础方案](../Shared/Five.orbitring.json)使用版本 7 格式，截图复制为 `captureClipboard`，手动选择保存到桌面仍使用 `screenshot`。已保存的动作保留原有含义。
- 共享测试样例包括 [macOS 导出](../Shared/Example.orbitring.json) 和 [Windows 导出](../Shared/FromWindows.orbitring.json)。

### 旧版方案兼容性

导入旧版 Mac 方案时，可根据方案中的动作检查所需的最低客户端版本。包含多种动作时，以要求最高的一项为准。

| 方案包含的内容 | 最低版本 |
| --- | --- |
| 指定浏览器 | v1.4 |
| 发送快捷键 | v1.5 |
| 收藏夹、最近文件、剪贴板历史入口 | v1.7 |
| 划词工具入口 | v1.8 |
| 窗口布局 | v1.9 |
| 跨平台方案或待配置分区 | v2.0 |

升级会保留旧版预设的 Safari 分区设置。Windows 从 v2.0 升级时，原来选中的方案会成为默认轮盘。

## 插件交换

两端从 v2.3 开始支持 [OrbitRingPlugin v1](Plugins.md)。可对照 [Mac 导出的开发助手](../Shared/Plugins/Developer.plugin.json)和 [Windows 导出的日常工作台](../Shared/FromWindows.plugin.json)验证兼容性。启用状态和本机应用绑定仅保存在当前设备上。所有方案导出方式（包括 macOS 完整方案）都把插件动作转为待配置分区。换机时请单独导出插件，导入后重新核对并绑定。

## 主题格式

两端从 v2.2 开始读写 `OrbitRingTheme` 格式，版本号为 1。主题 JSON 独立于方案 JSON，最大 16 KB。可参考 [macOS 导出的极夜](../Shared/PolarNight.theme.json) 和 [Windows 导出的玫瑰玻璃](../Shared/RoseGlass.theme.json)。

| 字段 | 取值 |
| --- | --- |
| `theme` | `classic`、`glass`、`neon`、`graphite` |
| `tint` | `violet`、`blue`、`green`、`orange`、`pink` |
| `customRGB` | 可省略，0 至 16777215 的 RGB 整数，优先于预设色 |
| `motion` | `pop`、`fade`、`spin`、`off` |
| `durationMS` | 80 至 320 毫秒 |
| `frostPercent` | 38 至 92，玻璃主题不透明度百分比 |
| `soundTheme` | `glass`、`tactile`、`synth` |

不在主题文件中储存音频、路径和用户操作。自定义音频只保存在各自电脑的 OrbitRing 应用数据目录。Windows 使用 16 位 PCM WAV，macOS 还支持部分其他系统可解码格式。

## 发布流程

手动运行 **Test and package Vekori** 可构建两个平台，但不会自动发布。正式发布步骤如下。

1. 同步 `Resources/Info.plist`、`Windows/Core.cs`、`Windows/Program.cs` 和 `Windows/OrbitRing.manifest` 的版本。准备 `Docs/Releases/vX.Y.Z.md`，核对 `README.md`、`Docs/Guide.md` 和 `Docs/English.md` 中的安装包与示例下载链接。
2. 运行两端测试和打包脚本，检查待发布提交后推送版本标签。
3. GitHub Actions 校验版本和 Rust 核心，构建两个平台。在 DMG 中验证默认 Rust、强制 Swift 与两种架构的核心符号，在解压的 ZIP 中验证 Rust、强制 C#、WOW64、DLL 缺失、版本不兼容和架构错误。独立发布任务在两端成功后复核校验值，将 DMG、ZIP、两个 SHA-256 文件、五分区方案、两份示例主题和两份示例插件发布到 GitHub Releases。若该版本已发布，任务会保留原有附件。
4. 从公开发布页重新下载，分别核对校验文件。磁盘映像和 ZIP 可能包含构建时间，请使用对应发布的校验文件。
5. 两端的「检查更新」只在手动点击后请求 GitHub 最新版本地址，核对仓库与版本号后提示用户。下载和安装由用户决定。

### 构建中断时的发布检查

[OR-15](Requirements.md#or-15-发布与更新) 建议先在隔离环境演练以下情况。现有工作流不会自动改为本机发布。

- **没有获取运行器**　保留旧版下载。核实标签对应的提交和两端任务状态。可等待重试，或在可用的对应平台用同一提交的干净快照补做测试、构建和包检查，记录每个附件的来源。
- **实际检查失败**　停止发布，保留失败证据。排查代码、环境或依赖后重跑失败项，不用另一提交的成功包替代。
- **准备人工发布**　先核对是否已有发布、草稿或其他发布任务。检查提交署名与附件内容，核对两端版本和许可。优先在草稿中核对远端文件清单与校验值，通过后再公开。若同一标签已发布，保留原附件。
- **公开后**　从未登录入口验证 Latest、两端下载和校验文件。打开 DMG 检查双架构和签名，完整解压 ZIP 检查主程序、配置和依赖，再核对两种语言的下载入口。历史发布清理与更新分开处理。
