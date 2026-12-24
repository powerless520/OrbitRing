# 安装包与平台支持

| 平台 | 当前状态 | 交付方式 |
| --- | --- | --- |
| macOS 14+，Apple 芯片 | 完整版 | 通用 DMG |
| macOS 14+，Intel | 已交叉编译，未在 Intel 硬件上验证 | 同一份通用 DMG |
| Windows 10 / 11 | WPF 预览版，已在 Windows 构建机启动并检查渲染 | .NET Framework 4.8 AnyCPU 便携 ZIP |
| Linux | 规划中 | 暂无安装包 |

v2.6 从源码构建时需要 Rust stable 与 Cargo。运行应用无需安装 Rust。两端保留各自的原生界面、触发键监听和系统权限流程，详见[共享核心说明](RustCore.md)。

## macOS

先退出旧版，打开 DMG 并将应用拖入「应用程序」。macOS 版使用临时签名，没有 Developer ID 签名或 Apple 公证。如果系统阻止启动，请先检查源码，再用 `./build.sh` 本地编译。运行 `rustup target add aarch64-apple-darwin x86_64-apple-darwin` 准备双架构 Rust 目标，再运行 `./Scripts/package-macos.sh` 生成通用安装包。

在同一目录下载 DMG 和校验文件后运行以下命令。

```sh
shasum -a 256 -c OrbitRing-*.dmg.sha256
```

## Windows

完整解压 ZIP，保留同目录中的配置文件和 v2.6 包内的 `native` 文件夹，启动 `OrbitRing.exe`。应用使用当前账户权限，配置保存到 `%LOCALAPPDATA%\OrbitRing\settings.json`。升级前从托盘退出旧版，再解压新版本。程序未做 Authenticode 签名。需要 [.NET Framework 4.8 或更新版本](https://learn.microsoft.com/en-us/dotnet/framework/install/on-windows-and-server)。

在 PowerShell 中核对下载的 ZIP。以下示例只检查一个安装包。

```powershell
$zip = Get-ChildItem -File OrbitRing-*-Windows-portable.zip | Select-Object -First 1
$expected = (Get-Content -Raw ($zip.FullName + '.sha256')).Split(' ')[0]
if ((Get-FileHash -Algorithm SHA256 $zip.FullName).Hash -ne $expected) { throw "校验失败" }
```

在 Windows 开发环境的项目根目录运行以下命令，需要 .NET 8 SDK、.NET Framework 4.8 编译引用和 MSVC C++ 构建工具。完整打包需要 x86、x64 和 ARM64 的链接工具与 Windows SDK。

```powershell
rustup target add i686-pc-windows-msvc x86_64-pc-windows-msvc aarch64-pc-windows-msvc
cargo test --manifest-path Core/Cargo.toml --locked --offline
dotnet run --project Windows/Tests/Tests.csproj
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
./Scripts/package-windows.ps1
```

Windows 工作流在独立机器上执行应用自检。测试渲染轮盘编辑器、方案列表、插件管理、工作流编辑器和浏览器选择界面，使用测试窗口自身验证绑定与停用，检查本机浏览器发现，并打开再取消轮盘。测试不访问用户配置，也不触发真实快捷动作。实体键盘、混合缩放显示器与受限程序需要另行实机验证。

启用应用规则后，Windows 版仅在唤出时使用[前台程序路径查询](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-queryfullprocessimagenamew)匹配本机规则，不保存窗口标题或使用记录。浏览器列表从[已注册的浏览器](https://learn.microsoft.com/en-us/windows/win32/shell/start-menu-reg)和系统默认关联中解析，不修改注册表。未注册的便携浏览器可能不会出现在列表中。

## 方案迁移

方案版本 7 使用 `format: OrbitRing`，`platform` 为 `macOS` 或 `windows`，每个分区保留 ID、名称、顺序、图标提示和动作类型。导入时生成新的 ID，防止与原方案混淆。两层分区分别支持 3 到 8 个项目，整个文件上限为 512 KB。

跨平台方案名最多 24 个 Unicode 标量，分区名称和图标提示各最多 128 个。两端按 NFC 规范化后的文本计数，文件保留原始写法。例如 `😀` 和 `é` 各占 1 个，`👩‍💻` 占 3 个。重名导入会为 ` (2)` 等后缀预留空间。旧版本的 Windows 可能仍会拒绝含有较多表情的名称。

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

手动运行 **Test and package OrbitRing** 可构建两个平台，但不会自动发布。正式发布步骤如下。

1. 同步 `Resources/Info.plist`、`Windows/Core.cs`、`Windows/Program.cs` 和 `Windows/OrbitRing.manifest` 的版本。准备 `Docs/Releases/vX.Y.Z.md`，核对 `README.md`、`Docs/Guide.md` 和 `Docs/English.md` 中的安装包与示例下载链接。
2. 运行两端测试和打包脚本，检查待发布提交后推送版本标签。
3. GitHub Actions 校验版本、执行测试并构建两个平台。独立发布任务在两端成功后复核校验值，将 DMG、ZIP、两个 SHA-256 文件、五分区方案、两份示例主题和两份示例插件发布到 GitHub Releases。若该版本已发布，任务会保留原有附件。
4. 从公开发布页重新下载，分别核对校验文件。磁盘映像和 ZIP 可能包含构建时间，请使用对应发布的校验文件。
5. 两端的「检查更新」只在手动点击后请求 GitHub 最新版本地址，核对仓库与版本号后提示用户。下载和安装由用户决定。
