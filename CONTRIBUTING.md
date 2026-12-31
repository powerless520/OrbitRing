# 参与 Vekori · 维刻

欢迎报告问题、讨论新的轮盘动作、改进安装文档或提交代码。跨平台工作可先看[平台支持与安装说明](Docs/Platforms.md)。

提出新功能前可先查阅[需求与迭代计划](Docs/Requirements.md)。已有对应需求时，在 Issue 或 PR 中引用编号，并按[验收记录模板](Docs/Requirements.md#验收记录模板)注明各平台的验证结果和未测项。

## 同步使用说明

修改用户可见的功能、默认布局、图标、安装包或版本时，在同一次改动中更新 [中文首页](README.md) 和 [英文说明](Docs/English.md)。涉及 Windows 的安装或操作时，同时核对 [Windows 说明](Windows/README.md)。下载链接指向已发布版本，尚未发布的功能放进开发版章节。首页不列个人贡献或排名。

## 报告问题

请使用 [Issue 模板](https://github.com/powerless520/Vekori/issues/new/choose)。描述操作步骤、预期行为和实际结果，附上操作系统版本、处理器架构及 Vekori 版本。轮盘问题请补充触发键、是否开启快速划选、出现问题时的前台应用和屏幕位置。

公开提交截图或 JSON 前，请移除个人目录、工作文件名、私人网址和快捷指令中的敏感信息。不要公开上传访问令牌或密钥。

## 编写插件

从[插件开发指南](Docs/Plugins.md)和[示例](Shared/Plugins)开始。贡献示例时，请写清每一步会打开什么，以及用户需要绑定哪些应用。提交前请检查网址和参数中是否含有私人信息。

## 本地开发

如果只想在本机运行，可以直接克隆仓库。准备提交改动时，请在自己的 Fork 中从最新的 `master` 创建分支。

### 从 OrbitRing 仓库切换

已克隆的仓库可以保留本地目录和未提交改动。若 `origin` 指向原仓库，运行以下命令。使用个人 Fork 时，仅更新指向主仓库的远端。

```sh
git remote set-url origin https://github.com/powerless520/Vekori.git
git fetch origin
```

产品名与安装包使用 Vekori。Swift 模块、C# 命名空间、数据目录、URL 协议和 JSON 格式保留原有标识，便于升级与互导。

### macOS

先安装稳定版 Rust 和 Cargo。使用 Xcode 打开 `Package.swift`，或安装含 Swift 5.9 及以上版本的命令行工具。系统翻译需要包含 Translation 框架的 Swift 6 工具链。

```sh
git clone https://github.com/powerless520/Vekori.git
cd Vekori
swift test
bash Scripts/rust-macos.sh test
./build.sh
open Vekori.app
```

`swift test` 覆盖独立的 Swift 实现。桌面程序由 `./build.sh` 生成，默认静态链接 Rust 核心。需要同时支持 Apple 芯片和 Intel 时，先执行 `rustup target add aarch64-apple-darwin x86_64-apple-darwin`，再运行 `./build.sh --universal`。运行 `./Scripts/package-macos.sh` 可在 `dist/` 生成通用 DMG 和 SHA-256 校验文件。

### Windows

Windows 版使用 C#、WPF 和 .NET Framework 4.8，默认加载 Rust 核心。构建需要 Rust MSVC 工具链。请按 [Windows 构建说明](Docs/Platforms.md#windows)运行核心测试、构建程序并生成便携包。

### 代码导航

跨平台行为优先在 [Rust 核心](Core/crates/orbit-core/src/)中实现，接口放在 [orbit-ffi](Core/crates/orbit-ffi/src/lib.rs)。SwiftUI / AppKit 和 WPF 继续负责界面、权限与系统操作。参见[架构边界](Docs/Architecture.md)、[迁移顺序](Docs/RustMigration.md)和[开发检查](Docs/Development.md)。

Mac 代码位于 [Sources/OrbitRing](Sources/OrbitRing)，Windows 代码位于 [Windows](Windows)。以下是常用的入口文件。

| 功能 | macOS | Windows |
| --- | --- | --- |
| 触发键和划选 | `TriggerMonitor.swift`、`Geometry.swift`、`WheelGesture.swift` | `Native.cs`、`Core.cs`、`WheelMotion.cs` |
| 轮盘和动作编辑 | `WheelOverlay.swift`、`RingView.swift`、`ActionEditor.swift`、`Actions.swift` | `Wheel.cs`、`Studio.cs`、`Snip.cs` |
| 设置、应用规则与浏览器 | `Configuration.swift`、`ConfigurationSaver.swift`、`ProfilesView.swift`、`BrowserCatalog.swift` | `Core.cs`、`SettingsWriter.cs`、`RulesView.cs` |
| 方案交换 | `ProfileArchive.swift` | `Core.cs` 中的 `Archive` |
| 主题与音效 | `Appearance.swift`、`ThemeArchive.swift`、`RingAudio.swift`、`SoundLibrary.swift` | `AppearanceView.cs`、`DialStyle.cs`、`Theme.cs`、`CuePlayer.cs` |
| 插件管理 | `PluginManifest.swift`、`PluginLibrary.swift`、`PluginCenter.swift` | `Plugins.cs`、`PluginView.cs` |
| 工作流编辑与试运行 | `WorkflowDraft.swift`、`WorkflowEditor.swift`、`WorkflowTrial.swift` | `WorkflowDraft.cs`、`WorkflowEditor.cs`、`WorkflowTrial.cs` |
| 场景与导入 | `SceneRecipe.swift`、`SceneCheck.swift`、`PortableImport.swift` | `Scenes.cs`、`SceneLaunch.cs`、`ConfigImport.cs` |
| 窗口管理 | `WindowLayout.swift`、`WindowManager.swift`、`WindowPicker.swift`、`WindowGuide.swift` | `Native.cs` |

Mac 的快捷键录制和发送可从 `ChordRecorder.swift` 和 `KeySender.swift` 开始。划词相关逻辑见 `SelectionReader.swift` 和 `TextOperations.swift`，效率工具见 `Toolbox.swift` 和 `ClipboardHistory.swift`。

## 提交改动

1. 修改跨平台规则时，先在 [Shared/Fixtures](Shared/Fixtures/) 补充输入和预期结果，用同一批样本验证核心与两个客户端。涉及平台差异时，说明原因、受影响的操作和未验证的平台。
2. 通过「试用轮盘」检查指向、取消、屏幕边缘和二级分区。测试全局监听前先退出其他版本，只保留一份应用运行。
3. 运行 `git diff --check`。在 Pull Request 中写明用户能感受到的变化、测试结果和未验证的平台。界面改动可附上使用演示数据的截图。

发布版本时请参考[发布流程](Docs/Platforms.md#发布流程)。

## 许可

本项目使用 [MIT License](LICENSE)。提交贡献时请确保有权按此协议提供相关代码或素材，并保留适用的版权与许可声明。
