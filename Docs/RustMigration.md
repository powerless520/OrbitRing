# Rust 迁移顺序

以 541a870 的原生客户端为行为基线。参见[架构边界](Architecture.md)、[接口约定](FFI.md)和[测试方法](Development.md)。

1. 先固定共享样本与原生结果。用独立探针验证 C#、Swift、Rust 的数据布局和链接方式，发布包不携带探针。
2. 第二阶段已在 [Core](../Core/Cargo.toml) 中建立 Cargo workspace。orbit-core 处理几何、手势状态和可移植方案、插件清单和工作流状态，orbit-ffi 负责 C ABI。第一批迁移方向、防抖和快速划选，接着迁移二级导航。坐标、屏幕范围和时钟转换保留在平台端。
3. 让新旧核心读取相同样本，逐步比较每个事件后的根分区、展开分支、子分区及可执行性。双端现有差异须有具体用例和原因。新增差异应阻止切换默认实现。
4. 在调试构建中并行对照，保持唯一动作执行方。启动时检查原生库架构及接口版本。装载失败时选旧路径，手势中途失败时取消本次操作。在下一次唤起前才能切换实现。
5. 双端回放、真实显示器操作、打包和性能验收后，逐个平台开放 Rust 默认路径。至少一个稳定版本后再考虑移除原生备份。保持旧 JSON 可读。配置、工作流和插件分开迁移。

Windows 支持独立 x64 Rust 包和含 x86、x64、ARM64 DLL 的多架构包，AnyCPU 客户端在架构不匹配时保留原生路径。Mac 分别静态链接 Intel、Apple Silicon，再合成通用文件。构建脚本同时覆盖 SwiftPM 测试和 build.sh 直接调用 swiftc 的路径。当前仅完成两个 Rust 静态库的交叉编译，Swift 集成须在 Mac 验收。

## 同类实现观察

| 源码 | 观察 | 对 OrbitRing 的影响 |
| --- | --- | --- |
| [Kando GestureDetector](https://github.com/kando-menu/kando/blob/cb6171b86cf2c73bd5e0d677604f0cd10ab67ae2/src/menu-renderer/input-methods/gesture-detector.ts#L95-L157) | 对足够长的轨迹过滤末端抖动，在转向时以先前端点作选择，还支持按固定距离触发 | 后续把连续划选设为独立模式，先用折线、缓弯和短抖动回放校准阈值 |
| [CursorPie Gesture](https://github.com/sebastvnd/cursorpie/blob/3d56939b7b88060bd2cc59d4524f4dc2e9b06d69/src/tap/gesture.rs#L25-L56) | 等待、二次按下、激活、拖动透传分别建模，激活状态携带菜单路径 | 扩展鼠标触发前测试原生拖动、单击和释放的归属，保持手势与系统输入分层 |
| [Fly-Pie SelectionWedges](https://github.com/Schneegans/Fly-Pie/blob/28ea7f4c810fa692eaa2f4629f87b227a0c37a19/src/extension/SelectionWedges.js#L480-L581) | 支持转角与停顿识别，清理轨迹时移除计时器 | 在取消、回心、换父分区及重新唤起后丢弃旧定时回调 |

以上仅用于设计对照。第一阶段沿用 250 ms 悬停规则，不增加连续划选行为。
