# 原生客户端与 Rust 核心的边界

**跨平台规则优先在 Rust 实现，系统操作由原生客户端执行。** 统一后的目标是让用户在 Mac 上制作轮盘和场景，换到 Windows 并重新绑定本机目标后，仍能使用相同的方向、步骤顺序和取消操作。两端各自处理系统权限、快捷键、图标与窗口交互。

- [orbit-core](../Core/crates/orbit-core/src/lib.rs) 已实现几何、手势状态、可移植轮盘、场景 v1 与预检顺序、搜索排序、插件校验和工作流判断。新增共用规则优先放在这里，输入使用可重放的数据，输出为决定或待执行的操作。
- [orbit-ffi](../Core/crates/orbit-ffi/src/lib.rs) 负责 C ABI、数据布局、边界检查与错误转换。接口约定见 [FFI](FFI.md)。
- macOS 与 Windows 负责采集输入、接收用户确认、调用系统 API 并报告结果。原生 UI 直接使用本地状态渲染，后台不新增常驻的核心服务。

## 当前实现

[Swift 桥接](../Sources/OrbitRing/WheelGesture.swift)和 [Windows 桥接](../Windows/RustCore.cs)默认调用共享核心。Mac 应用静态链接 Rust，Windows 便携包按进程架构加载对应 DLL。保留 Swift 和 C# 回退，详见[开发检查](Development.md#共享核心与原生回退)。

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
| 搜索 | SearchIndex、QuickSearch | QuickSearch、SearchFiles | 操作 11 排序候选。平台负责数据来源、候选缓存和启动动作，实时文件与剪贴板保留各自的筛选方式 |
| 项目窗口 | LayoutGroup、ProjectWindows | ProjectWindows | 当前共享测试样例。拟对照[返回与补开](RustMigration.md#项目窗口判断)，身份核对和实际操作留在平台端 |
| 保存与恢复 | SettingsWriter | ConfigurationStore、ConfigurationSaver | 本地持久化继续独立，保留恢复提示与旧数据 |
| 插件清单 | Plugin、InstalledPlugin | PluginManifest、InstalledPlugin | Rust 校验 v1 清单和选定动作。平台在第一步前解析全部本机绑定 |
| 工作流 | PluginFlow、Native.Run | PluginLibrary、ActionRunner | Rust 推进步骤及等待、失败、取消状态。平台负责授权、计时、取消信号和实际执行 |

## 场景分工

| 任务 | Rust 负责 | 原生客户端负责 |
| --- | --- | --- |
| 导入场景（已接入） | 格式和版本、字段与步骤校验、重复名称、导出内容 | 接收文件和链接，列出待绑定角色并显示预览，确认后保存或撤销 |
| 执行前检查（已接入） | [操作 12](FFI.md#场景预检)接收每行的检查结果，返回失败行或完整顺序 | 核实应用、目录、权限和能力，交叉核对返回行号并提供修复入口 |
| 运行场景（部分接入） | [串行状态机](../Core/crates/orbit-core/src/workflow.rs)和[操作 20～23](../Core/crates/orbit-core/src/automation.rs)处理条件、文本交付资格、失败策略与并行范围 | 安排并行和混合任务，执行计时、停止、确认与重试，核对焦点和本机授权后才复制或预填 |

正式包默认启用 Rust，并在启动时探测各项能力。启动时缺少可选能力可按约定回退，运行时校验失败不得换另一套规则继续执行。

例如，用户选中项目 B，两端都把“编辑器未绑定”和“目录不存在”作为带步骤编号的结果交给核心。核心一次返回两项问题。修复绑定后，由用户再次触发，平台复查目标再执行。导入文件不能授予剪贴板或输入框写入权限。

## 已确认的差异

- WPF 向 Aim 传入相对圆心的位移除以直径，向下为正。AppKit 的屏幕坐标向上为正，WheelGesture 先翻转 Y，再以点为单位计算。共享轨迹使用向下为正的逻辑单位，转换只做一次。
- Windows 的普通轮盘与含组轮盘跨度分别是直径的 1.08 和 1.64 倍，快速划选要求起点到边界至少为半跨度加 1。Mac 分别为 1 和 1.58 倍，加 16 点。直径 330 时，普通轮盘阈值为 179.2 和 181，含组为 271.6 和 276.7。
- Windows 的适配尺寸按工作区短边扣除 10 计算，Mac 按可见区短边扣除 40。边缘缩小都最多约 18%。不要在迁移方向判定的同时统一布局。
- Windows 用整数毫秒和截止时间，Mac 用秒差及定时回调。测试在 249 和 250 ms 分别喂入同位置样本。真实界面定时器调度可能更晚。
- Windows 按触发状态切换轮询间隔，选择鼠标触发时另装鼠标钩子。Mac 键盘模式使用只读事件监听，鼠标模式通过可过滤的事件监听独占指定裸键。核心处理事件顺序，不假设固定帧率。

## 执行约束

每次唤起固定一份布局。只有平台确认手势仍有效、目标已配置且正常松键，才允许执行一次。预览、取消、跨屏失效和接口错误均不得执行。回放和新旧算法对照只比较结果，不打开程序或文件。
