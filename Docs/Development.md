# 开发检查

从仓库根目录运行。桌面应用和正式包默认启用 Rust，需要稳定版 Rust、Cargo 和对应目标的链接工具。单独的 SwiftPM 与 C# 测试项目仍可验证无 Rust 依赖的原生路径。工具输出放在 .build、win-out 或各项目的 bin 和 obj 中。

## Windows x64

准备 .NET 8 SDK、.NET Framework 4.8 运行时及编译引用。应用需要 Rust MSVC 工具链、Visual C++ 链接器、CRT 与 Windows SDK 库。正式 ZIP 需要 x86、x64、ARM64 三组工具。使用已加载 MSVC 环境的 PowerShell。

```powershell
rustup target add x86_64-pc-windows-msvc i686-pc-windows-msvc aarch64-pc-windows-msvc
dotnet run --project Windows/Tests/Tests.csproj -c Release
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
./Scripts/BridgeProbe/windows.ps1
./Scripts/package-windows.ps1
```

在交互式桌面运行自检，程序会在工作目录生成演示截图。使用新目录可排除历史文件干扰，先复制 Shared/Plugins 下的示例到相同相对路径。

```powershell
$p = Start-Process -FilePath ./win-out/Vekori.exe -WorkingDirectory (Get-Location).Path -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
if (!$p.WaitForExit(45000) -or $p.ExitCode -ne 0 -or !(Test-Path windows-preview.png) -or (Test-Path smoke-error.txt)) {
    throw 'WPF self-test failed'
}
```

### Windows 本机截图识字

在 Windows 10 或 11 上可单独运行[识字检查](../Windows/Benchmarks/OcrProbe.cs)。它只使用内存中的数字图片，复用客户端的识字路径，不采集桌面或读写系统剪贴板。该入口只编入测试程序。

```powershell
dotnet build Windows/Benchmarks/Baseline.csproj -c Release
./Windows/Benchmarks/bin/Release/net48/Baseline.exe --ocr
```

非标签构建会检查预先取消和超大图片拒绝。有匹配的系统语言包时，再核对九个数字的识别结果。没有匹配语言包时日志会明确标记跳过，不能据此判定实际识字通过。真实中文、代码标点和多屏框选需另做实机验证。

## macOS

准备支持 macOS 14 目标的 Xcode 工具链，完整功能需要 Swift 6。探针编译两套静态库和调用端，检查通用二进制并运行本机架构。

```sh
swift test
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash Scripts/BridgeProbe/macos.sh
bash Scripts/Benchmarks/macos.sh --build-only
./Scripts/package-macos.sh
```

## 共享核心与原生回退

在 Core 目录执行以下命令。运行时两个 crate 只使用标准库。serde_json 仅用于测试。

```sh
cargo fmt --all --check
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
```

Windows 从仓库根目录执行下列命令。验证脚本构建默认的 WPF 应用，生成 `Windows-portable.zip` 便携包，并在解压后的目录里检查默认 Rust、强制原生、缺少 DLL、版本不兼容和架构错误。测试使用演示数据。

构建多架构包时需安装 MSVC x86、x64 和 ARM64 工具及对应 Windows SDK。执行 `rustup target add i686-pc-windows-msvc aarch64-pc-windows-msvc`，再运行 `./Scripts/check-rust-windows.ps1 -MultiArch`。脚本检查三份 DLL 的 PE 架构，在 x64 主机上额外以 32 位 WPF 进程验证 x86 包。ARM64 真机验证独立进行。

```powershell
./Scripts/check-rust-windows.ps1
dotnet build Windows/Benchmarks/Baseline.csproj -c Release -p:OrbitRust=true
```

常规构建默认启用 Rust。用于对照的纯 C# 构建请指定 `-p:OrbitRust=false` 和独立的输出目录。打包时使用相同目录和 `-WithRust:$false`，生成带 `native-portable` 后缀的包。只需要 x64 的开发者可以在 x64 主机用 `-MultiArch:$false` 打包。标准多架构包保留 `native/x86`、`native/x64` 和 `native/arm64`，按进程架构加载。

Mac 从仓库根目录执行以下命令。SwiftPM 测试使用独立的 scratch 目录，避免和原生构建共用缓存。

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash Scripts/rust-macos.sh test
./build.sh
./Scripts/package-macos.sh
./Vekori.app/Contents/MacOS/Vekori --print-engine
```

Mac 用 `ORBITRING_BUILD_RUST=0 ./build.sh` 生成纯 Swift 应用，或用 `ORBITRING_BUILD_RUST=0 ./Scripts/package-macos.sh` 生成带 `native-universal` 后缀的 DMG。直接运行 `swift test` 只验证 Swift 基线。`bash Scripts/rust-macos.sh test` 构建 Rust 链接版本，分别以默认设置和强制原生运行测试。

默认包在启动前设置 `ORBITRING_ENGINE=native` 可切回原生，重启生效。测试进程可另设 `ORBITRING_EXPECT_ENGINE=rust`，意外回退时必须报错。Mac 的 `--print-engine` 输出实际引擎。Windows 的 `--check-engine rust` 或 `--check-engine native` 在匹配时返回 0。这些检查不启动编辑器或监听。

## 共享手势回放

[Windows 测试](../Windows/Tests/GestureReplay.cs)与[Swift 测试](../Tests/OrbitRingTests/GestureReplayTests.swift)调用本次构建选择的引擎。每次修改预期前先核对调用方的实际坐标、跨度和时间单位。

- [geometry.json](../Shared/Fixtures/geometry.json) 覆盖 3～8 分区，正上方为 0，顺时针递增。previous 只在测试防抖时提供。
- [flicks.json](../Shared/Fixtures/flicks.json) 使用 1200 × 1000 工作区，默认起点为 (600, 500)。startX 改变横向位置，hasGroup 选择含子菜单的跨度。只有已记录的平台差异可使用 macExpected。
- [gestures.json](../Shared/Fixtures/gestures.json) 和 [navigation.json](../Shared/Fixtures/navigation.json) 采用直径 330 的四分区轮盘，父分区有四个子项。group 和 pending 是可选分区索引。每条轨迹重新初始化状态，按数组顺序比较每一步。
- [turns.json](../Shared/Fixtures/turns.json) 覆盖自定义停留时长、转弯、沿第二段改选、抖动、越界和回心。仅 Rust 路径执行 continuous 为 true 的轨迹。原生测试回放 57 个采样点，Rust 版回放 75 个。
- dx、dy 是从圆心出发的逻辑位移，向右、向下为正。ms 是相对时间，允许静止时重复坐标。root 为 -1 表示回到空选，branch、leaf 缺省表示无展开或无子选项。高亮父项或待配置项时，选中动作应为空。预览只检查候选，不执行动作。

## 方案交换检查

[历史格式样本](../Shared/Fixtures/Profiles) 为手工构造的 Mac v1～v6 最小文件，覆盖原预设 Safari、指定浏览器、按键、剪贴板历史、划词和窗口布局。三个测试入口共用这些文件，验证本机保留与跨平台降级。v7 使用 Shared 下的五分区、Mac 和 Windows 文件。

在 macOS 安装 .NET 8 后，可从仓库根目录运行下面的原生往返检查。Rust 版本由 CI 在独立 SwiftPM 构建中复用同一测试。

```sh
mkdir -p .build
export ORBIT_INTERCHANGE_INPUT="$PWD/.build/windows.orbitring.json"
export ORBIT_INTERCHANGE_OUTPUT="$PWD/.build/mac.orbitring.json"
dotnet run --project Windows/Tests/Tests.csproj -- --exchange Shared/Example.orbitring.json "$ORBIT_INTERCHANGE_INPUT"
swift test --filter CrossPlatformTests/testWindowsRunnerExportAndSwiftRoundTrip
dotnet run --project Windows/Tests/Tests.csproj --no-build -- --exchange "$ORBIT_INTERCHANGE_OUTPUT" .build/returned.json
```

通过 Node.js 22 与 Ajv 8 验证[导出格式](OrbitRingProfile.schema.json)。检查不需要访问个人设置。NFC 标量数、同层 ID 唯一性、目标地址有效性和实际字节数由导入器检查。

```sh
npm install --prefix .build/profile-schema --no-save --ignore-scripts --no-audit --no-fund ajv@8.20.0
NODE_PATH="$PWD/.build/profile-schema/node_modules" node Scripts/check-profile-schema.cjs .build/returned.json
```

## 场景交换检查

[Rust](../Core/crates/orbit-core/tests/scenes.rs)、[Swift](../Tests/OrbitRingTests/SharedSceneTests.swift) 和 [C#](../Windows/Tests/SharedSceneTests.cs) 共用 [31 个场景与 7 个名称用例](../Shared/Fixtures/scenes.json)。原生回退路径也检查全部场景的接受与拒绝结果及 3 个通用名称用例。启用 Rust 后还核对错误类别、步骤号与 4 个跨平台 Unicode 名称用例。其中 5 个用例验证项目目录、项目终端、项目应用、内联脚本和脚本文件只能保留在本机工作流中。测试只检查能否导入，不启动应用或执行脚本。

在装有 .NET 8 SDK 的 Mac 上，先执行 `bash Scripts/rust-macos.sh test`，再从仓库根目录运行以下命令。C# 从已知示例导出，Swift 导入后再导出，C# 对照原场景检查返回结果。

```sh
export ORBIT_SCENE_INPUT="$PWD/.build/windows.scene.json"
dotnet run --project Windows/Tests/Tests.csproj -- --exchange-scene Windows/Examples/Scenes/08-learn.json "$ORBIT_SCENE_INPUT"
for engine in native rust; do
  export ORBIT_SCENE_OUTPUT="$PWD/.build/mac-$engine.scene.json"
  ORBITRING_ENGINE="$engine" ORBITRING_EXPECT_ENGINE="$engine" swift test --scratch-path .build/swift-rust --skip-build --filter SharedSceneTests
  dotnet run --project Windows/Tests/Tests.csproj --no-build -- --exchange-scene "$ORBIT_SCENE_OUTPUT" ".build/returned-$engine.scene.json"
done
unset ORBIT_SCENE_INPUT ORBIT_SCENE_OUTPUT
```

场景引擎的测试期望默认沿用 `ORBITRING_EXPECT_ENGINE`。验证缺少操作 8–10 的旧版 v4 库时，另设 `ORBITRING_EXPECT_SCENES=native`，检查共享手势仍启用，场景走原生路径。该变量只用于断言，不改变实际引擎。

## 插件与工作流检查

Rust、Windows 和 Mac 共用 [21 个插件样例](../Shared/Fixtures/plugins.json)，覆盖六种步骤、32 步、单步 30 秒和累计 120 秒的限制、无效目标、隐藏格式字符等。运行各端现有测试即可。工作流测试注入模拟执行器，检查缺少绑定时零调用、失败中断、取消和试运行的步骤编号。

在 Mac 项目根目录运行以下命令。C# 导出开发助手，Swift 读入并绑定模拟路径，导出后由 C# 对照原始清单。CI 对两种 Swift 引擎各执行一次。

```sh
mkdir -p .build
export ORBIT_PLUGIN_INPUT="$PWD/.build/windows.plugin.json"
export ORBIT_PLUGIN_OUTPUT="$PWD/.build/mac.plugin.json"
dotnet run --project Windows/Tests/Tests.csproj -- --exchange-plugin Shared/Plugins/Developer.plugin.json "$ORBIT_PLUGIN_INPUT"
swift test --filter PluginTests/testWindowsExportCanBeEditedAndSharedWithoutLocalBindings
dotnet run --project Windows/Tests/Tests.csproj --no-build -- --exchange-plugin "$ORBIT_PLUGIN_OUTPUT" .build/returned.plugin.json
unset ORBIT_PLUGIN_INPUT ORBIT_PLUGIN_OUTPUT
```

真机验收时，在两端各试一次「打开文档、等待 3 秒、打开下载」。等待期间停止工作流，应保留文档窗口且不打开下载。再将最后一步改为未绑定的本机应用，确认正式运行时第一步也不会执行。逐步试运行应只执行确认过的单步，临时应用选择不应写入插件。

## 第六阶段编辑器检查

Windows 的核心测试与 Mac 的 WorkspaceTests 覆盖二级轮盘复制、独立标识、容量限制、输入合并、历史上限及切换方案。Windows 的 `--self-test` 通过 WPF 控件执行复制、撤销、重做，并调用交换回调，输出 `windows-history.png`。坐标测试独立检查 3～8 个分区的中心方向、圆心和外缘。

1. 在原生与 Rust 构建分别打开五分区轮盘，复制含子分区的分组。进入副本、改名、调整顺序，确认原组不变。逐步撤销直到回到主轮盘，再重做。检查选中项与子分区名称。
2. 编辑名称时按撤销，确认由文本框处理。退出输入框后使用轮盘快捷键，检查连续输入合并为一步。切换方案、卸载插件、关闭后重开均不应留下可恢复的旧记录。
3. 在不同缩放比例下拖动跨分区交换，检查高亮和松开位置。回到圆心、移出轮盘、Windows 按 Esc 或切换窗口时应取消。试用、外观页面和实际唤起轮盘均不应修改布局。检查快捷键录制窗口仍能捕获编辑器使用的组合键。
4. 复制到 8 项、移除至 3 项，检查按钮可用状态。退出后重新打开，确认自动保存的是最后一次编辑结果，文件中不含历史。

## 第三阶段真机检查

1. 在试用轮盘中建一个右侧含四个子项的分组。打开连续划选，先向右移动约 110 个逻辑单位，再向上移动 60。确认外圈上方高亮，回心无动作。关闭开关后同一轨迹应等待悬停。试用不得执行动作。
2. 用三种鼠标键分别长按、短按、滚动中断、按 Esc、切换前台应用。独占时不应同时触发浏览器后退或中键关闭标签。改用修饰键加点击、暂停监听和在指定应用停用时应透传。Mac 另测只给输入监控权限时键盘可用，未授辅助功能时不接管鼠标。
3. 分别按不同顺序按下和松开组合键，第一次松开只执行一次。保持部分键按下再补齐，不得重触发。加入其他键后松开、锁屏后返回和切换触发方式都应取消。
4. 在两台显示器边缘及不同缩放下检查圆心内移时只使用悬停，跨屏取消。还需实测鼠标厂商将侧键重映射为系统快捷键的情形。

## CI

指向 master 的相关 PR 通过 macos.yml 复用 windows.yml，并行验证双端。在 GitHub Actions 中选择 **Test and package Vekori → Run workflow**，选定分支即可手动运行同一套检查。Windows 合入 master 后还会对相关路径独立执行检查。

要单独测 Windows 桌面，在 **Windows desktop checks → Run workflow** 勾选 `measure_desktop`。它只在手动运行分支检查时生效。查看 **Measure desktop standby and wheel latency** 步骤，分别记录运行器上的待机占用和模拟长按结果。[测试条件与复测方法](Performance.md#真实划选和待机)

手动运行时可勾选 Intel 选项，适合验证 x86_64 或 Apple 芯片运行器繁忙时使用。PR 和标签构建继续使用 `macos-latest`。在运行摘要中查看 macOS 手势回放结果，从 Artifacts 下载同一次运行的文件。对比性能时请核对报告中的处理器架构。

| 产物 | 内容 |
| --- | --- |
| `Vekori-macOS-universal` | 默认 Rust 核心的通用 DMG 和 SHA-256 文件 |
| `Vekori-macOS-native-universal` | 纯 Swift 对照 DMG 和 SHA-256 文件 |
| `Vekori-macOS-benchmarks` | `summary.md` 汇总双引擎 P50、P95 和相对变化，`trace.csv` 保存各轮原始结果 |

解压安装包产物后，可在对应目录执行 `shasum -a 256 -c *.dmg.sha256`。CI 在上传前挂载每份 DMG，核对许可证、代码签名和[四个图标文件](IconDesign.md)。两种 DMG 均包含 arm64 和 x86_64，回放只在运行器当前架构上执行。标签发布默认分发含 Rust 核心的通用 DMG 和多架构 Windows ZIP。纯 Swift 对照包和性能报告仅在 PR 或手动构建中生成。

- [性能采样](Performance.md)
- [Rust 迁移](RustMigration.md)
- [当前进度](Roadmap.md)
