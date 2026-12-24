# OrbitRing v2.6.0 共享手势核心对照

[实现与接口](RustCore.md) · [v2.5.3 基线](https://github.com/powerless520/OrbitRing/tree/v2.5.3) · [Windows 构建和回放](https://github.com/powerless520/OrbitRing/actions/runs/51500330293)

**结论**　建议保留共享手势核心。固定轨迹下，Mac 每个采样点的处理耗时中位数降低约 46%，Windows 降低约 2%。两端空闲内存都没有明显改善。当前收益主要是两端共用一套判断规则，不能据此推断整个应用唤出快了 46%。

## 同机对照

每组在同一台机器上运行 v2.5.3 和本分支各 5 次，交替先后顺序。下表取每个版本 5 个进程的中位数。两个平台的机器、计时器和内存口径不同，请在各自平台内比较。

| 指标 | Mac v2.5.3 | Mac v2.6.0 | Windows v2.5.3 | Windows v2.6.0 |
| --- | ---: | ---: | ---: | ---: |
| 手势计算 P50，纳秒/点 | 19.73 | 10.71 | 53.63 | 52.36 |
| 手势计算 P95，纳秒/点 | 39.31 | 20.84 | 54.65 | 54.44 |
| 每百万点 CPU 时间，毫秒 | 22.62 | 11.63 | 55.13 | 51.19 |
| 编辑器打开时的进程内存，MiB | 158.52 | 158.31 | 56.82 | 57.08 |
| 关闭编辑器后的进程内存，MiB | 44.44 | 44.36 | 56.91 | 57.15 |
| 关闭编辑器后每秒 CPU 时间，毫秒 | 0.209 | 0.199 | 低于计时精度 | 低于计时精度 |
| 安装包，字节 | 4,514,325 | 4,515,293 | 154,150 | 173,963 |

- **Mac** 在 Apple M5 Pro、macOS 27.0 上使用发布优化编译，内存取进程的 `phys_footprint`。关闭编辑器后的内存差约 0.08 MiB，落在运行间波动范围内。通用 DMG 增加 968 字节，包含 Apple 芯片与 Intel 两个架构。
- **Windows** 在 GitHub Actions Windows Server 2025 构建机上运行 .NET Framework 4.8 WPF 版本，内存取进程私有字节数。空闲期间的 CPU 计数没有足够精度，不应解读为零开销。活跃 CPU 指标也受到计时粒度限制。便携 ZIP 增加 19,813 字节，约 19.35 KiB，内含 x86、x64 和 ARM64 三份动态库。
- **用户可感知的速度**还受触发等待、系统输入分发、屏幕绘制和目标应用启动影响。默认按住 220 毫秒、二级轮盘停留 250 毫秒均未缩短。没有在真实桌面上拦截鼠标或执行系统动作，也没有测量整条链路的延迟、电池续航或长时间常驻开销。

## 测试方法与原始数据

[Mac 驱动](../Benchmarks/Mac.swift)和 [Windows 驱动](../Benchmarks/Win.cs)分别用相同的客户端代码路径比较两个版本。两端都创建原生编辑器，等待 800 毫秒后测量内存，关闭编辑器并预热手势，再等待 700 毫秒，采样约 4 秒空闲开销。测试用临时示例配置，不访问个人配置，不注册全局监听。空闲数据反映该隔离进程，不能代替开着全局监听的日常使用数据。

[固定轨迹](../Benchmarks/trace.csv)含 64 个带时间戳的合成采样点，直径 320，五个方向，顶部为四项子菜单。包含快速移动、分界抖动、回圆心、停留展开和子项切换。每轮计时前预热 200 遍。每个进程测 31 批，每批 2,000 遍，共计 3,968,000 点。P50、P95 是各批平均每点耗时的分位数，包含原生桥接与结果校验。它们不代表单个事件的尾延迟。

每步记录主分区、父分区和子分区的索引并累计校验值。各版本单遍值均为 `166605165`，计时批次累计为 `1152260336`。Rust 还针对 3–8 分区、5 个半径、3,600 个角度以及各个上次选中位置，逐项对照 702,000 个样例。

| 原始数据 | 说明 |
| --- | --- |
| [Mac 最终对照](Benchmarks/mac-benchmark.txt) | 上表 Mac 数据，核心提交 `db06756` |
| [Windows 最终对照](Benchmarks/win-benchmark.txt) | 上表 Windows 数据，打包与兼容性验证提交 `a9ec9ae` |
| [Mac 首轮](Benchmarks/mac-first.txt) · [Windows 首轮](Benchmarks/win-first.txt) | 最初移植时 Windows P50 从 35.53 升至 43.28 纳秒/点，约慢 22% |
| [Windows 优化后复测](Benchmarks/win-second.txt) | 同机 P50 从 53.61 降至 52.33 纳秒/点，与最终对照方向一致 |

为解决首轮回退，Windows 改为按引用传递手势状态，Rust 通过投影判断大多数方向，仅在边界附近计算精确角度。改动同时涉及算法和调用方式，不能把变化单独归因于编程语言。不同 Windows 作业使用不同虚拟机，跨作业比较绝对耗时会误导。

## 验证与限制

- Rust 7 项测试、Mac 141 项测试、Windows 750 项检查通过。Mac 还通过了 Clippy 检查和离屏渲染。Windows 的便携包在解压后完成 WPF 自检，另用 32 位进程实际调用打包的 x86 DLL。
- Mac 编辑器使用与 v2.5.3 相同的导出尺寸，截图逐字节一致。Windows 13 张样图中有 12 张逐字节一致，偏好设置页在 646,488 个像素中有 2 个像素颜色不同。
- Intel Mac 与 Windows ARM64 的产物已构建并核对架构，尚未在这两类硬件上运行。Mac 使用临时签名，未公证。Windows 为未签名预览包。包体以已发布的 v2.5.3 与本分支实测安装包比较，含打包和签名差异。

## 复测

先按[开发说明](../CONTRIBUTING.md#本地开发)准备 Rust 和本机工具链。在分支根目录运行。基线为 `v2.5.3`，即 `cc412acaf02d0deaed819f6fc01eb0a34e7353a4`。

### Mac

```sh
mkdir -p .build/compare26/base
git archive v2.5.3 | tar -x -C .build/compare26/base
./Benchmarks/compare-mac.sh .build/compare26/base
```

结果写入 `.build/compare26/mac-benchmark.txt`。

### Windows

```powershell
git worktree add --detach .build/baseline v2.5.3
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
./Benchmarks/compare-windows.ps1 -Baseline .build/baseline
```

结果写入 `windows-benchmark.txt`。Windows 构建机使用同样的基线提交和测试驱动。
