# 参与 OrbitRing

欢迎报告问题、讨论新的轮盘动作、改进安装文档或提交代码。跨平台工作可先看[平台支持与安装说明](Docs/Platforms.md)。

## 报告问题

请使用 [Issue 模板](https://github.com/powerless520/OrbitRing/issues/new/choose)。描述操作步骤、预期行为和实际结果，附上操作系统版本、处理器架构及 OrbitRing 版本。轮盘问题请补充触发键、是否开启快速划选、出现问题时的前台应用和屏幕位置。

公开提交截图或 JSON 前，请移除个人目录、工作文件名、私人网址和快捷指令中的敏感信息。不要公开上传访问令牌或密钥。

## 编写插件

从[插件开发指南](Docs/Plugins.md)和[示例](Shared/Plugins)开始。贡献示例时，请写清每一步会打开什么，以及用户需要绑定哪些应用。提交前请检查网址和参数中是否含有私人信息。

## 本地开发

如果只想在本机运行，可以直接克隆仓库。准备提交改动时，请在自己的 Fork 中从最新的 `master` 创建分支。

### 共享核心

v2.6 的轮盘命中与手势状态机位于 [Core](Core)，详见[接口说明](Docs/RustCore.md)。需要 Rust stable 和 Cargo，核心没有第三方 crate。改动后运行 Rust 测试和两端客户端测试。[性能与复测方法](Docs/Performance-v2.6.md)

### macOS

使用 Xcode 打开 `Package.swift`，或安装含 Swift 5.9 及以上版本的命令行工具。系统翻译需要包含 Translation 框架的 Swift 6 工具链。

```sh
git clone --branch feature/v2.6-rust-core https://github.com/powerless520/OrbitRing.git
cd OrbitRing
cargo test --manifest-path Core/Cargo.toml --locked --offline
./Scripts/build-core.sh
swift test
./build.sh
open OrbitRing.app
```

使用 SwiftPM 或 Xcode 前，先运行 `./Scripts/build-core.sh` 准备本机静态库。更改 Rust 文件后需要重建库并让 Swift 重新链接，可用新的 `--scratch-path` 验证。构建通用包前用 `rustup target add aarch64-apple-darwin x86_64-apple-darwin` 安装两种目标库。

`./build.sh` 自动编译 Rust 和 Swift，在项目根目录生成适用于本机架构的 `OrbitRing.app`。需要同时支持 Apple 芯片和 Intel 时，运行 `./build.sh --universal`。运行 `./Scripts/package-macos.sh` 可在 `dist/` 生成通用 DMG 和 SHA-256 校验文件。

### Windows

Windows 版使用 C#、WPF 和 .NET Framework 4.8。请按 [Windows 构建说明](Docs/Platforms.md#windows)运行核心测试、构建程序并生成便携包。

### 代码导航

Mac 代码位于 [Sources/OrbitRing](Sources/OrbitRing)，Windows 代码位于 [Windows](Windows)。两端通过 [C 接口](Core/include/orbit_core.h) 调用 [Rust 实现](Core/src/lib.rs)。以下是常用的原生入口。

| 功能 | macOS | Windows |
| --- | --- | --- |
| 触发键和划选 | `TriggerMonitor.swift`、`Geometry.swift`、`WheelGesture.swift` | `Native.cs`、`Core.cs`、`OrbitCore.cs`、`WheelMotion.cs` |
| 轮盘和动作编辑 | `WheelOverlay.swift`、`RingView.swift`、`ActionEditor.swift`、`Actions.swift` | `Wheel.cs`、`Studio.cs`、`Snip.cs` |
| 设置、应用规则与浏览器 | `Configuration.swift`、`ConfigurationSaver.swift`、`ProfilesView.swift`、`BrowserCatalog.swift` | `Core.cs`、`SettingsWriter.cs`、`RulesView.cs` |
| 方案交换 | `ProfileArchive.swift` | `Core.cs` 中的 `Archive` |
| 主题与音效 | `Appearance.swift`、`ThemeArchive.swift`、`RingAudio.swift`、`SoundLibrary.swift` | `AppearanceView.cs`、`DialStyle.cs`、`Theme.cs`、`CuePlayer.cs` |
| 插件管理 | `PluginManifest.swift`、`PluginLibrary.swift`、`PluginCenter.swift` | `Plugins.cs`、`PluginView.cs` |
| 工作流编辑与试运行 | `WorkflowDraft.swift`、`WorkflowEditor.swift`、`WorkflowTrial.swift` | `WorkflowDraft.cs`、`WorkflowEditor.cs`、`WorkflowTrial.cs` |
| 窗口管理 | `WindowLayout.swift`、`WindowManager.swift`、`WindowPicker.swift`、`WindowGuide.swift` | `Native.cs` |

Mac 的快捷键录制和发送可从 `ChordRecorder.swift` 和 `KeySender.swift` 开始。划词相关逻辑见 `SelectionReader.swift` 和 `TextOperations.swift`，效率工具见 `Toolbox.swift` 和 `ClipboardHistory.swift`。

## 提交改动

1. 修改动作、手势或方案格式时，为对应行为添加测试。涉及跨平台文件时，用 [Shared](Shared) 中的示例检查两端能否互相读写。
2. 通过「试用轮盘」检查指向、取消、屏幕边缘和二级分区。测试全局监听前先退出其他版本，只保留一份应用运行。
3. 运行 `git diff --check`。在 Pull Request 中写明用户能感受到的变化、测试结果和未验证的平台。界面改动可附上使用演示数据的截图。

发布版本时请参考[发布流程](Docs/Platforms.md#发布流程)。

## 许可

本项目使用 [MIT License](LICENSE)。提交贡献时请确保有权按此协议提供相关代码或素材，并保留适用的版权与许可声明。
