# 开发检查

从仓库根目录运行。常规构建不依赖 Rust。可选 Rust 构建需要稳定版 Rust、Cargo 和对应目标的链接工具。工具输出放在 .build、win-out 或各项目的 bin 和 obj 中。

## Windows x64

准备 .NET 8 SDK、.NET Framework 4.8 运行时及编译引用。探针另需 Rust MSVC 工具链、Visual C++ x64 链接器、CRT 与 Windows SDK 库。使用已加载 MSVC 环境的 PowerShell。

```powershell
dotnet run --project Windows/Tests/Tests.csproj -c Release
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
./Scripts/BridgeProbe/windows.ps1
./Scripts/package-windows.ps1
```

在交互式桌面运行自检，程序会在工作目录生成演示截图。使用新目录可排除历史文件干扰，先复制 Shared/Plugins 下的示例到相同相对路径。

```powershell
$p = Start-Process -FilePath ./win-out/OrbitRing.exe -WorkingDirectory (Get-Location).Path -ArgumentList '--self-test' -WindowStyle Hidden -PassThru
if (!$p.WaitForExit(45000) -or $p.ExitCode -ne 0 -or !(Test-Path windows-preview.png) -or (Test-Path smoke-error.txt)) {
    throw 'WPF self-test failed'
}
```

## macOS

准备支持 macOS 14 目标的 Xcode 工具链，完整功能需要 Swift 6。探针编译两套静态库和调用端，检查通用二进制并运行本机架构。

```sh
swift test
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash Scripts/BridgeProbe/macos.sh
bash Scripts/Benchmarks/macos.sh --build-only
./Scripts/package-macos.sh
```

## 第二阶段可选 Rust 构建

在 Core 目录执行以下命令。运行时两个 crate 只使用标准库。serde_json 仅用于测试。

```sh
cargo fmt --all --check
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
```

Windows 从仓库根目录执行下列命令。验证脚本自动构建核心和 WPF，生成独立的 Windows-rust-x64.zip，并在新目录里检查默认 Rust、强制原生、缺少 DLL 和不兼容版本。测试使用演示数据。

```powershell
./Scripts/check-rust-windows.ps1
dotnet build Windows/Benchmarks/Baseline.csproj -c Release -p:OrbitRust=true
```

单独构建桌面程序时，使用 `dotnet build Windows/OrbitRing.csproj -c Release -p:OrbitRust=true -o .build/windows-rust`。打包使用 `./Scripts/package-windows.ps1 -BuildDirectory .build/windows-rust -WithRust`。保持 DLL 与 EXE 在一起。

Mac 从仓库根目录执行以下命令。SwiftPM 测试使用独立的 scratch 目录，避免和原生构建共用缓存。

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash Scripts/rust-macos.sh test
ORBITRING_BUILD_RUST=1 ./Scripts/package-macos.sh
```

Rust 构建默认使用共享核心。启动前设置环境变量 `ORBITRING_ENGINE=native` 可切回原生，重启生效。测试进程可另设 `ORBITRING_EXPECT_ENGINE=rust`，意外回退时必须报错。普通构建与发布标签保持原生路径。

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

## 第三阶段真机检查

1. 在试用轮盘中建一个右侧含四个子项的分组。打开连续划选，先向右移动约 110 个逻辑单位，再向上移动 60。确认外圈上方高亮，回心无动作。关闭开关后同一轨迹应等待悬停。试用不得执行动作。
2. 用三种鼠标键分别长按、短按、滚动中断、按 Esc、切换前台应用。独占时不应同时触发浏览器后退或中键关闭标签。改用修饰键加点击、暂停监听和在指定应用停用时应透传。Mac 另测只给输入监控权限时键盘可用，未授辅助功能时不接管鼠标。
3. 分别按不同顺序按下和松开组合键，第一次松开只执行一次。保持部分键按下再补齐，不得重触发。加入其他键后松开、锁屏后返回和切换触发方式都应取消。
4. 在两台显示器边缘及不同缩放下检查圆心内移时只使用悬停，跨屏取消。还需实测鼠标厂商将侧键重映射为系统快捷键的情形。

## CI

指向 master 的相关 PR 通过 macos.yml 复用 windows.yml，并行验证双端。手动运行 macos.yml 可检查同一套流程。基准程序仅编译，性能采样在固定桌面执行。标签发布沿用原有流程，不依赖实验探针。Windows 合入 master 后还会对相关路径独立执行检查。

- [性能采样](Performance.md)
- [Rust 迁移](RustMigration.md)
- [当前进度](Roadmap.md)
