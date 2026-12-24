# Rust 共享核心接口 v3

[头文件](../Core/include/orbit_ffi.h)定义 C ABI。[Rust 导出层](../Core/crates/orbit-ffi/src/lib.rs)使用 cdecl、自然对齐的 repr(C) 结构体和固定宽度整数。手势接口按值传递，方案接口在同步调用期间借用调用方的 UTF-8 缓冲区。这样 Swift 在松键前复制状态和直接划选时不会改变原始手势。第一阶段的 [Probe](../Scripts/BridgeProbe) 仍可单独运行，仅用于检查开发环境。

## 调用顺序

1. 构建时显式选择是否包含 Rust。启动 Rust 版本时校验 orbit_abi_version() 返回 3，OrbitState 占 56 字节，OrbitInput 占 64 字节。Windows 还会调用每个入口验证 DLL。选择引擎后整个进程保持一致。
2. 布局用一个 uint64_t 表示。每个分区占 8 位，低位是正上方的第 0 项，顺时针排列。直接动作及待配置项写 1，组写 3～8 个子项的数量，尾部空位为 0。布局必须有 3～8 个分区，不能有内部空位。四项轮盘且第一项含四个子项时编码为 0x01010104。
3. 初始状态为 last_ms = 0，open_ms = -1，root、branch、leaf 均为 -1，returned、anchor_x、anchor_y、turned 均为 0。每次移动或计时唤醒调用一次 orbit_v2_step，把返回状态留给下一次。松键时仍由平台层验证选择是否有效。
4. root = -2 表示状态或输入无效。双方清空选择，当前手势不再尝试执行，下一次唤起才初始化。首次装载失败、版本不匹配或指定 ORBITRING_ENGINE=native 时保留原生执行流程。

## 字段

| 结构 | 字段与顺序 | 语义 |
| --- | --- | --- |
| OrbitInput | double ms, dx, dy, travel, diameter | 单调毫秒，圆心相对位移，距起点的距离，实际直径。向右、向下为正，长度均为逻辑单位 |
| OrbitInput | uint32_t bounded, shifted | 限制在轮盘内、圆心已内移。只接受 0 或 1。移出有效屏幕时传 travel = 0 |
| OrbitInput | uint32_t dwell_ms, turn_angle | 悬停 100～600 毫秒。最小转角为 35～90 度，0 关闭连续划选 |
| OrbitInput | double turn_distance | 开启时第二段最小长度为 24～80 个逻辑单位 |
| OrbitState | double last_ms, open_ms | 上次时间、展开截止时间。-1 表示无截止时间 |
| OrbitState | int32_t root, branch, leaf | 根高亮、展开父项、子高亮。-1 表示缺失 |
| OrbitState | uint32_t returned | 回心后增加 4 个逻辑单位的重新选择余量 |
| OrbitState | double anchor_x, anchor_y | 转折点相对圆心的位置 |
| OrbitState | uint64_t turned | 1 表示已转向，子项以转折点为原点计算 |

连续划选只在圆心未内移且悬停计时尚未结束时启动。第一段至少到达直径的 24%，第二段转角达到设置值且小于 135° 时才可能展开。进入转向模式后，回到转折点附近清除子项，回到圆心或越出直径的 79% 清除整次选择。新手势从空状态开始。三个几何函数的签名不变，继续使用 v1 名称。

时间允许重复，拒绝回退、非有限值和非正直径。Windows 以本次轮盘的 Stopwatch 为准，Mac 把系统单调秒换算为毫秒。核心只返回索引，不执行动作。未配置项、未展开的组、取消、预览和失焦由客户端保留原有约束。

## 方案接口

`orbit_v1_config(op, input, len, output, capacity)` 的长度和容量均为字节数，字符串没有结束符。调用方在函数返回前保持输入可读、输出可写，两个区域互不重叠。Rust 不保留地址，也不要求调用方释放 Rust 内存。只有 [orbit-ffi](../Core/crates/orbit-ffi/src/lib.rs) 在边界读取或复制字节，[orbit-core](../Core/crates/orbit-core/src/profile.rs) 禁止 unsafe。

| op | 输入 | 输出 |
| --- | --- | --- |
| 1 | Windows 导入 v1～v7 | 去除本机绑定的 v7 方案 |
| 2 | Mac 导入 v1～v7 | 共享方案转换为 v7，本机方案保留原始字段供 Swift 校验和迁移 |
| 3 | 两端导出前的单一方案 | 仅含可移植字段的 v7 JSON |
| 4 | JSON 字符串数组，首项为待导入名称，其余是已有名称 | 添加必要后缀后的 UTF-8 名称 |

导入和方案输出上限为 512 KiB。导出前的临时数据和重名检查输入上限为 4 MiB。返回非负数表示输出长度，容量为 0 时只计算长度。负数 -1、-2、-3、-4 分别表示数据无效、版本或操作不受支持、数据过大、输出缓冲区不足。失败不写部分内容。装载失败可选择原生引擎，运行时校验失败则终止本次导入或导出。

## 其他入口

- orbit_v1_direction 处理方位和切换防抖，调用者先处理中心死区。无效输入返回 -1。
- orbit_v1_fit 接收短边可用长度、跨度倍率、边缘距离和额外留白，返回收缩后的直径，无效输入返回 0。
- orbit_v1_flick 只判断时间与距离，返回 0 或 1。显示器、起点留白和前台窗口检查由平台完成。
- 每个计算入口在返回 C 前捕获可展开的 Rust panic 并返回失败值。核心禁止 unsafe，不保留全局可变状态。
