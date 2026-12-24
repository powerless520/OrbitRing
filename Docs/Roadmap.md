# 共享核心迭代路线

Windows 3.1 预览版已接入配置导入、链接和本机 MCP。macOS 开发版已加入场景编辑、轮盘绑定、独立快捷键、链接预览和本机 MCP，待 Mac 编译和实机验证。请先阅读 [3.1 计划与开发交接](OrbitRing-3.1.md)。下表保留共享核心的原始里程碑，标签需等验收通过后再创建。

| 阶段 | 计划周期 | 交付 |
| --- | --- | --- |
| v2.5.4 | 第 1 周 | 工具链、原生基线、跨平台回放与独立 ABI 探针 |
| v2.6.0 | 第 2～3 周 | Cargo workspace、方向计算、手势状态机、双端桥接与可选回退 |
| v2.7.0 | 第 4 周 | 连续划选、鼠标触发和误触验证 |
| v2.8.0 | 第 5 周 | 公共配置、Unicode、方案交换和历史样本 |
| v2.9.0 | 第 6 周 | 插件校验、工作流状态及平台动作适配 |
| v3.0.0 beta | 第 7 周 | 编辑器与交互优化 |
| v3.0.0 | 第 8 周 | 双端真实设备、压力测试、兼容与发布检查 |

## 第一阶段验收

| 编号 | 证据 | 状态 |
| --- | --- | --- |
| T01 | [开发命令](Development.md) | Windows x64 本地 .NET、Cargo、MSVC 链接可用。Mac 由独立构建机验证 |
| T02 | [三份竞品实现对照](RustMigration.md) | 已记录转向、停顿、鼠标透传及取消处理 |
| T03 | [平台差异表](Architecture.md) | 已明确坐标、边界和时间约定 |
| T04 | [性能记录](Performance.md) | Windows 已采样，Mac 需在登录桌面运行 |
| T05 | [共享样本](../Shared/Fixtures) | Windows 通过，Swift 测试已接入，待执行 |
| T06 | [ABI 约定](FFI.md) | Windows x64 已验证，Mac 双架构链接待验 |
| T07 | [双端 CI](../.github/workflows/macos.yml) | 工作流已配置，待远端执行。Windows 本地构建、自检和打包通过 |

## 第二阶段验收

| 编号 | 实现与结果 |
| --- | --- |
| T08～T09 | [Cargo workspace](../Core/Cargo.toml)、无指针的输入与状态结构、锁定的依赖 |
| T10～T13 | [方向、防抖、缩放、快速划选](../Core/crates/orbit-core/src/geometry.rs)和[二级轮盘状态机](../Core/crates/orbit-core/src/gesture.rs) |
| T14～T15 | [共享轨迹](../Core/crates/orbit-core/tests/replay.rs)和 [C ABI](FFI.md)，8 项 Rust 测试通过 |
| T16 | Windows x64 DLL 与 .NET Framework、.NET 8 调用均已验证 |
| T17～T18 | Windows 可选 ZIP 已自检。Mac 两个目标的 Rust 静态库已交叉编译，SwiftPM 测试、通用应用和 DMG 待 Mac 验证 |
| T19 | [Windows 对照](../Windows/Tests/EngineComparison.cs)通过 52,569 个采样点。见[性能记录](Performance.md) |
| T20 | Windows 原生、Rust、缺库和版本不符四种场景均已自检。独立审查、远端 CI 和双端真机操作仍待验收 |

## 第三阶段开发与验收

| 编号 | 实现与结果 |
| --- | --- |
| T21 | [连续划选](../Core/crates/orbit-core/src/gesture.rs)使用转折点确定第二段方向，支持松开选中、回心取消和回到转折点重新选。仅 Rust 构建可启用，默认关闭 |
| T22 | 防抖、最小转角、转向距离和折返过滤。3～8 个分区的各个父项均测试了两种起始半径和三种采样间隔，包含非正交轴上的阈值 |
| T23～T24 | [Windows](../Windows/Native.cs) 和 [Mac](../Sources/OrbitRing/TriggerMonitor.swift) 接入鼠标中键、侧键 1 和侧键 2。独占所选裸键，暂停、停用应用和带修饰键点击可透传。需要真机验证 |
| T25 | 可选两键、三键修饰键组合。额外输入中断，部分松开后须回到中立态。提供冲突提示，未做系统级快捷键占用检测 |
| T26 | [偏好设置](Guide.md#快速划选与取消)提供停留、角度、距离调节。旧设置默认保持原行为。[共享回放](../Shared/Fixtures/turns.json)已接入三个测试入口 |

Windows 本地运行通过 845 项检查，原生与 Rust 分别回放 57 和 75 个采样点。经典模式对照通过 52,569 个采样点。两个 Windows 包已生成，Rust 包的四种引擎加载场景自检通过。Rust 10 项测试与 Clippy 通过，两个 Mac 目标静态库交叉编译通过。Swift 编译、应用签名与权限、真实鼠标和多显示器仍待[真机检查](Development.md#第三阶段真机检查)。应用版本暂不变更。

## 第四阶段开发与验收

| 编号 | 实现与结果 |
| --- | --- |
| T27 | [共享配置模型](../Core/crates/orbit-core/src/profile.rs)和 [JSON Schema](OrbitRingProfile.schema.json) 沿用 v7 方案格式 |
| T28 | Serde 读写及分层校验。[ABI v3](FFI.md) 提供有长度上限的 UTF-8 接口，校验失败不重试其他引擎 |
| T29 | 名称按 NFC 标量计数，保留原文，按字素边界截断重名后缀前的文字 |
| T30 | [Windows](../Windows/Core.cs) 与 [Mac](../Sources/OrbitRing/ProfileArchive.swift) 接入 Rust。导入时重建身份，剥离私有目标与平台绑定 |
| T31 | [v1～v6 格式样本](../Shared/Fixtures/Profiles)和已有 v7 样例。Mac 完整方案仍由 Swift 校验，本机配置存储不变 |
| T32 | Rust 16 项测试和 Clippy 通过，Windows 原生和 Rust 各 917 项检查通过。已加入 [C# 与 Swift 往返和 Schema 检查](Development.md#方案交换检查) |

Windows 本地已验证原生与 Rust 互换文件、JSON Schema、打包和回退。Mac 两个目标的静态库已交叉编译，Swift 编译、原生与 Rust 双路径往返及真机验收仍待 Mac 环境执行。v2.8.0 是开发里程碑，未更改应用版本或创建标签。

## 第五阶段开发与验收

| 编号 | 实现与结果 |
| --- | --- |
| T33 | [插件清单](../Core/crates/orbit-core/src/plugin.rs)保留 v1 格式，校验字段、标识、名称、六种步骤和文件上限 |
| T34 | [工作流状态机](../Core/crates/orbit-core/src/workflow.rs)处理顺序、等待预算、失败和取消，拒绝过期回调 |
| T35 | [ABI v4](FFI.md) 增加插件读写、动作选择和按值传递的工作流状态。引擎在进程启动时确定 |
| T36 | [Windows](../Windows/Plugins.cs) 和 [Mac](../Sources/OrbitRing/PluginManifest.swift) 在正式运行前解析所有本机绑定。逐步试运行复用动作转换，错误保留原步骤编号 |
| T37 | [21 个共享样例](../Shared/Fixtures/plugins.json)和模拟执行测试。加入 [C# 与 Swift 插件往返检查](Development.md#插件与工作流检查) |
| T38 | Rust 23 项测试与 Clippy 通过，Windows 原生与 Rust 各 962 项检查通过。两个 Windows 包和 Rust 包的四种加载场景自检通过 |

Windows 本地验证了开发助手插件在原生与 Rust 之间往返一致。Mac 两种架构的 Rust 静态库已交叉编译。Swift 编译、跨端往返以及真实应用启动和取消仍待验收。v2.9.0 是开发里程碑，应用仍为 2.5.3，默认使用原生引擎。

## 第六阶段开发与验收

| 编号 | 实现与结果 |
| --- | --- |
| T39 | [Windows](../Windows/WheelHistory.cs) 与 [Mac](../Sources/OrbitRing/AppModel.swift) 提供当前轮盘最近 32 次分区编辑的撤销、重做。历史只存于内存 |
| T40 | [复制分区](Guide.md#分区复制与撤销开发版)支持整个二级轮盘，递归创建独立标识，自动选中顺时针插入的副本 |
| T41 | [Windows 编辑器](../Windows/Wheel.cs)支持拖动交换、目标高亮、移出取消和 Esc。Mac 在手势结束或中断时清除目标高亮 |
| T42 | 双端编辑按钮、快捷键、容量提示和删除分组确认。输入框保留文字编辑快捷键，连续输入合并为一次分区编辑 |
| T43 | 历史随方案切换、插件安装或卸载、编辑器关闭而清空。撤销时恢复编辑层级和选中位置，保留规则及其他设置 |
| T44 | Windows 两种引擎各 1,012 项检查通过，已加入 WPF 编辑控件自检和 [Swift 测试](../Tests/OrbitRingTests/WorkspaceTests.swift) |

Windows 两个包和 Rust 包的四种加载场景自检通过。Rust 23 项测试与 Clippy 通过，Mac 双架构静态库交叉编译通过。Swift 已做语法检查，仍待 Mac 编译及[双端真机交互验收](Development.md#第六阶段编辑器检查)。本阶段沿用 2.5.3 版本号，尚未发布 v3.0.0 beta。

## 第六阶段补充任务

| 编号 | 实现与结果 |
| --- | --- |
| T45 | Rust 方向命中改用向量投影，702,000 组角度对照通过。Windows 每次打开轮盘时固定布局，避免逐点编码 |
| T46 | ABI v4 增加可选的按引用更新入口，Windows 优先使用。已验证旧 DLL 按值调用兼容性 |
| T47 | 增加 x86、x64、ARM64 合包，验证 PE 架构和解压后的五种运行路径。ARM64 仍需真机运行 |
| T48 | 双端共用 64 点轨迹。已完成 Windows 四组对照和 16 轮 ABI 复测，Mac 待实测。详见[整合报告](RustIntegration.md) |

## 第七阶段 · 发布前验收

### T49　整合 macOS CI 与五分区玻璃图标

已整合[双引擎回放报告和双版本安装包](Development.md#ci)及[五分区图标](IconDesign.md)。手动构建可选 Intel Mac。PR 和手动构建分别上传原生版、Rust 版和性能报告，标签发布仍只分发原生版 Mac 安装包。

- Windows 原生版和 Rust 版各通过 1,012 项检查，52,569 个采样点结果一致。多架构包的五种加载场景均通过。两版可执行文件均包含九帧图标，编辑器预览已核对。
- macOS 图标包含十个 ICNS 图像条目，256 px 主图与 Windows、GitHub 一致。[此前的 Intel Mac 构建](https://github.com/powerless520/OrbitRing/actions/runs/51545576760)已验证三份产物上传。
- CI 增加了挂载后逐项比对应用、编辑器和菜单栏图标的检查。本地模拟覆盖双版本、标签发布和图片不匹配。整合后的真实 DMG 检查及不同缩放下的显示效果待 Mac 验证。

## 切换默认构建前

在 Mac 上验证 Swift 测试、探针、基准和通用包。记录执行架构，区分链接验证与真实硬件运行。任何未解释的手势差异都应先加入样本，再决定是否修改规则。普通构建继续使用原生算法，直到可选 Rust 版本完成验收。
