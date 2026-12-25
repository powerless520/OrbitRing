# 原生客户端与 Rust 核心的边界

**跨平台规则优先在 Rust 实现，系统操作由原生客户端执行。** 统一后的目标是让用户在 Mac 上制作轮盘和场景，换到 Windows 并重新绑定本机目标后，仍能使用相同的方向、步骤顺序和取消操作。两端各自处理系统权限、快捷键、图标与窗口交互。

- [orbit-core](../Core/crates/orbit-core/src/lib.rs) 已实现几何、手势状态、可移植轮盘、场景 v1、插件校验及工作流状态。新增共用规则优先放在这里，输入使用可重放的数据，输出为决定或待执行的操作。
- [orbit-ffi](../Core/crates/orbit-ffi/src/lib.rs) 负责 C ABI、数据布局、边界检查与错误转换。接口约定见 [FFI](FFI.md)。
- macOS 与 Windows 负责采集输入、接收用户确认、调用系统 API 并报告结果。原生 UI 直接使用本地状态渲染，后台不新增常驻的核心服务。

## 当前实现

[Swift 桥接](../Sources/OrbitRing/WheelGesture.swift)和 [Windows 桥接](../Windows/RustCore.cs)在启用 Rust 的构建中调用共享核心。普通构建仍使用原生路径，详见[开发检查](Development.md#第二阶段可选-rust-构建)。

| 输入或职责 | Windows | macOS | 迁移方向 |
| --- | --- | --- | --- |
| 按键与前台状态 | Native.cs 中的 Monitor | TriggerMonitor.swift | 平台层处理组合键、失焦、中断、时间来源和权限 |
| 轮盘位置、显示器、缩放 | Wheel.cs、Native.cs | WheelOverlay.swift、Geometry.swift | 平台层先算可用区域及留白，再向核心传逻辑坐标 |
| 方向与防抖 | Core.cs 中的 Aim.Direction | RingGeometry.selection | Rust 按投影判断方向，边界附近用角度和前一分区处理防抖 |
| 悬停与取消 | Aim.Track、Aim.Selected | WheelGesture.track、selection | 每次手势独立状态，平台层负责计时唤醒 |
| 转向与二级划选 | Aim 在唤起时复制参数 | WheelGesture 在唤起时复制参数 | Rust 按转折点计算子项。原生引擎保留可调悬停 |
| 快速划选 | WheelMotion.Flick、ReleaseFlick | Flick.qualifies、directSelection | 核心判断资格和目标，平台保留前台与屏幕检查 |
| 方案交换 | Archive、ProfileText | ProfileArchive | Rust 处理共享 v7、历史方案转移、NFC 长度和重名。平台负责本地 ID、应用绑定及导入确认 |
| 轮盘编辑 | Studio、WheelHistory、WheelMotion | ActionEditor、AppModel、WheelCanvas | 平台端保留最近 32 次分区编辑及选中位置，使用同一套方向计算。历史不进入方案或持久化设置 |
| 场景与导入 | Scenes、ConfigImport | SceneRecipe、PortableImport | Rust 统一场景 v1 的读取、校验、重名和导出。客户端处理链接、预览与本机绑定 |
| 保存与恢复 | SettingsWriter | ConfigurationStore、ConfigurationSaver | 本地持久化继续独立，保留恢复提示与旧数据 |
| 插件清单 | Plugin、InstalledPlugin | PluginManifest、InstalledPlugin | Rust 校验 v1 清单和选定动作。平台在第一步前解析全部本机绑定 |
| 工作流 | PluginFlow、Native.Run | PluginLibrary、ActionRunner | Rust 推进步骤及等待、失败、取消状态。平台负责授权、计时、取消信号和实际执行 |

## 场景分工

| 任务 | Rust 负责 | 原生客户端负责 |
| --- | --- | --- |
| 导入场景（已接入） | 格式和版本、字段与步骤校验、重复名称、导出内容 | 接收文件和链接，列出待绑定角色并显示预览，确认后保存或撤销 |
| 执行前检查（计划） | 根据各步骤检查结果汇总问题，存在阻塞项时不生成可执行计划 | 在本机核实应用、目录、权限和能力，向用户提供修复入口 |
| 运行场景（计划） | 决定下一步、超时、取消和终止条件，忽略过期回调 | 打开应用、定位窗口、确认焦点，按本机授权决定是否复制或预填 |

例如，用户选中项目 B，两端都把“编辑器未绑定”和“目录不存在”作为带步骤编号的结果交给核心。核心一次返回两项问题。修复绑定后，由用户再次触发，平台复查目标再执行。导入文件不能授予剪贴板或输入框写入权限。

## 已确认的差异

- WPF 向 Aim 传入相对圆心的位移除以直径，向下为正。AppKit 的屏幕坐标向上为正，WheelGesture 先翻转 Y，再以点为单位计算。共享轨迹使用向下为正的逻辑单位，转换只做一次。
- Windows 的普通轮盘与含组轮盘跨度分别是直径的 1.08 和 1.64 倍，快速划选要求起点到边界至少为半跨度加 1。Mac 分别为 1 和 1.58 倍，加 16 点。直径 330 时，普通轮盘阈值为 179.2 和 181，含组为 271.6 和 276.7。
- Windows 的适配尺寸按工作区短边扣除 10 计算，Mac 按可见区短边扣除 40。边缘缩小都最多约 18%。不要在迁移方向判定的同时统一布局。
- Windows 用整数毫秒和截止时间，Mac 用秒差及定时回调。测试在 249 和 250 ms 分别喂入同位置样本。真实界面定时器调度可能更晚。
- Windows 按触发状态切换轮询间隔，选择鼠标触发时另装鼠标钩子。Mac 键盘模式使用只读事件监听，鼠标模式通过可过滤的事件监听独占指定裸键。核心处理事件顺序，不假设固定帧率。

## 执行约束

每次唤起固定一份布局。只有平台确认手势仍有效、目标已配置且正常松键，才允许执行一次。预览、取消、跨屏失效和接口错误均不得执行。回放和新旧算法对照只比较结果，不打开程序或文件。
