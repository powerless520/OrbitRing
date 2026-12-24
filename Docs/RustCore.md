# OrbitRing 手势核心

v2.6 让 SwiftUI/AppKit 和 WPF 调用同一份 Rust 手势逻辑。核心没有第三方 crate，不创建线程、窗口或计时器。每次划选的状态由各个原生轮盘持有。核心只接收坐标、布局数字和时间，不接收按键内容、应用路径或用户配置。

| 工作 | 负责的代码 |
| --- | --- |
| 角度、命中、防抖、回圆心取消、重新选中、二级轮盘停留和划选、边缘缩放、快速划选阈值 | [Rust](../Core/src/lib.rs) |
| 全局监听、组合键打断、屏幕坐标、窗口边距、显示器和权限 | Mac 的 `TriggerMonitor` 与 `WheelOverlay`，Windows 的 `Monitor` 与 `Overlay` |
| 绘制、声音、具体动作、配置存储、插件运行 | 各端原有的原生实现 |

## 调用约定

[C 头文件](../Core/include/orbit_core.h) 与 [C# 声明](../Windows/OrbitCore.cs) 对应同一 ABI。变更字段、大小或调用约定时必须同步两端并更新 ABI 版本。调用者持有 24 字节的 `OrbitState`。初始化时 `open_at_ms` 和三个索引为 -1，`rearm` 为 0。

- 原点是轮盘中心，横坐标向右增长，纵坐标向下增长。长度用逻辑点或 DIP，传入的是直径。Mac 翻转屏幕 Y 轴，Windows 将比例还原为 DIP。分区 0 朝上，顺时针编号。
- 每个父分区在 `groups` 中占 4 位，最低 4 位对应分区 0。0 代表普通分区，3 到 8 代表子分区数量。原生客户端在手势开始时确定布局。
- 时间使用同一轮手势内的单调毫秒值。核心给出展开截止时间，平台负责调度。越过屏幕时平台将移动距离传为 0，触发取消。边缘内移和预览分别限制有效距离。
- Swift 使用按值返回的 `orbit_track`。Windows 的 `orbit_update` 在调用期间借用状态，内部复用相同的计算。两端都只在松开时执行原生动作，待配置位置和未选中子项的父分区会取消。

命中判断先按垂直轴对称性，将指针的 Y 投影与分区边界比较。靠近边界时再计算角度，保留原有的 4 点、最多 3° 的防抖规则。修改这些常量时需同时复查快速判断和角度参考实现。

## 构建与验证

从仓库根目录运行。安装 Rust stable 和 Cargo 后，Rust 部分可离线编译。

```sh
cargo test --manifest-path Core/Cargo.toml --locked --offline
cargo clippy --manifest-path Core/Cargo.toml --all-targets --locked --offline -- -D warnings
```

- **Mac** 使用 [build-core.sh](../Scripts/build-core.sh) 将数值代码编译成独立目标文件和静态库，Swift 通过模块映射导入。正式程序没有外置 Rust 动态库。多架构构建分开编译后用 `lipo` 合并。
- **Windows** 由 [MSBuild](../Windows/Directory.Build.targets) 调用 Cargo 编译本机动态库。打包时生成 x86、x64 和 ARM64 三种 DLL，AnyCPU 客户端按进程架构加载对应文件。迁移便携版时请保留整个 `native` 目录。

[开发与打包](../CONTRIBUTING.md#本地开发) · [基准测试与复现](Performance-v2.6.md)
