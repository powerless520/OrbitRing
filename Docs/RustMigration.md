# Rust 迁移顺序

[路线图](Roadmap.md#下一阶段建议)将场景 v1 作为下一批共享规则。优先迁移能用同一份输入反复验证的判断。平台权限、窗口操作和数据落盘继续由原生客户端负责，详见[架构边界](Architecture.md)。

早期手势迁移以 [541a870](https://github.com/powerless520/OrbitRing/commit/541a870a123b59ac14342f2f26f2ada8fbf9b190) 为基线，见[整合记录](RustIntegration.md)。接下来的场景迁移以[当前 3.1 开发版](OrbitRing-3.1.md)为起点。

## 从场景导入开始

当前 [Swift 场景模型](../Sources/OrbitRing/SceneRecipe.swift)与 [C# 场景模型](../Windows/Scenes.cs)在支持[场景 v1 操作](FFI.md#场景-v1)的 Rust 构建中调用同一套规则，保留原生回退。[Mac 测试](../Tests/OrbitRingTests/SceneRecipeTests.swift)和 [Windows 测试](../Windows/Tests/Program.cs)已经读取[同一批示例](../Windows/Examples/Scenes/)，可以直接作为有效输入。这 10 份示例共有 25 步，其中网页 20 步、应用 3 步、文件夹 2 步。[共享回归用例](../Shared/Fixtures/scenes.json)已补齐终端、默认浏览器、等待及以下边界。原生引擎保留平台既有名称比较行为，标有 `rustOnly` 的 4 个 Unicode 名称用例由两端的 Rust 路径核对。

| 测试输入 | 对照结果 |
| --- | --- |
| 相同场景通过文件、粘贴内容或链接导入 | 比较名称、文本、步骤顺序和待绑定角色。生成的本机 ID 可以不同。取消预览后不保存、不运行 |
| 名称接近 32 个 UTF-16 单元，包含组合字符、大小写或重名后缀 | 明确重名判定，追加后缀时不切断字素。场景 v1 和轮盘 v7 各自沿用已有格式约定 |
| 0、1、8、9 个步骤，单次等待 3000 或 3001 毫秒，累计等待 5000 或 5001 毫秒，末步等待 | 核对数量和时长边界。非法步骤报告相同的错误类别和从 1 开始的步骤编号 |
| 超过 64 KiB、未知字段、携带本机绑定或预填选择的场景 v1 | 拒绝输入。校验失败时不得换另一个解析器重试 |
| 同一应用代号出现两次，且本机未绑定 | 导入只列出一个待绑定角色，执行前检查分别标出两个受影响步骤，不派发任何动作 |

[Rust 场景模块](../Core/crates/orbit-core/src/scene.rs)已复用[插件的步骤校验](../Core/crates/orbit-core/src/plugin.rs)。后续执行计划可以沿用[工作流状态机](../Core/crates/orbit-core/src/workflow.rs)。场景名称、文本和导入限制独立维护，不直接套用插件清单的限制。重名判断要同时核对 [Mac 方案名称比较](../Sources/OrbitRing/ProfileArchive.swift)与 [Windows 导入规则](../Windows/ConfigImport.cs)，把当前差异记入测试样本。

## 接入与回退

1. 在 `orbit-core` 实现并测试纯规则，先不改现有用户文件。用统一的错误类别和步骤编号传递结果，提示文案由客户端提供。
2. 通过 [C ABI](FFI.md)接入两端，明确版本与能力检测。v4 配置操作已覆盖轮盘、插件与场景。扩展时同步头文件、Swift、C# 和测试，明确旧库缺失相应能力时的行为。
3. 对照新旧引擎时只比较计划。启动程序、写剪贴板、预填等实际操作只执行一次。执行中发生错误就停止本次操作，禁止切换引擎重放已执行步骤。

Mac 分别静态链接 Apple 芯片和 Intel 版本，合并为通用包。Windows 保留独立 x64 包和包含 x86、x64、ARM64 DLL 的多架构包。验证时记录实际加载的引擎，命令见[开发检查](Development.md#第二阶段可选-rust-构建)。

## 切换默认引擎的条件

- **一致性**　同一批样本在 Rust、Mac、Windows 上的结果一致，保留的系统差异有说明和测试。用相同场景核对预览、取消、错误定位及确认后单次执行。
- **可靠性与性能**　按[手势验收](Requirements.md#or-02-手势可靠性)和[同机复测方法](Performance.md#复测)比较真实唤起耗时、误执行、空闲 CPU、常驻内存和安装包大小。性能预算沿用 [D-03](Requirements.md#待决策事项)，由实测确定。
- **交付**　Mac 验证 Apple 芯片与 Intel 通用包，Windows 验证目标进程架构及 DLL 缺失、版本不匹配时的回退。分别记录编译、自动化测试和真机结果。通过验收后逐个平台切换，至少保留一个稳定版本的原生回退。

## 同类实现观察

| 源码 | 观察 | 对 OrbitRing 的影响 |
| --- | --- | --- |
| [Kando GestureDetector](https://github.com/kando-menu/kando/blob/cb6171b86cf2c73bd5e0d677604f0cd10ab67ae2/src/menu-renderer/input-methods/gesture-detector.ts#L95-L157) | 对足够长的轨迹过滤末端抖动，在转向时以先前端点作选择，还支持按固定距离触发 | 后续把连续划选设为独立模式，先用折线、缓弯和短抖动回放校准阈值 |
| [CursorPie Gesture](https://github.com/sebastvnd/cursorpie/blob/3d56939b7b88060bd2cc59d4524f4dc2e9b06d69/src/tap/gesture.rs#L25-L56) | 等待、二次按下、激活、拖动透传分别建模，激活状态携带菜单路径 | 扩展鼠标触发前测试原生拖动、单击和释放的归属，保持手势与系统输入分层 |
| [Fly-Pie SelectionWedges](https://github.com/Schneegans/Fly-Pie/blob/28ea7f4c810fa692eaa2f4629f87b227a0c37a19/src/extension/SelectionWedges.js#L480-L581) | 支持转角与停顿识别，清理轨迹时移除计时器 | 在取消、回心、换父分区及重新唤起后丢弃旧定时回调 |

以上仅用于设计对照。连续划选目前由 Rust 版本提供，默认关闭，常规悬停默认值为 250 ms。
