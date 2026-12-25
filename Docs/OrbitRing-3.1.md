# OrbitRing 3.1 计划与开发交接

更新于 2026-12-25。Windows 3.1.0 Preview 1 的首轮提交为 `b474b07`，基于 `288de28`，尚未发布。操作步骤见 [Windows 使用指南](../Windows/README.md)。

## 换机后从这里开始

已有仓库时先检查 `git status`，保留另一台电脑上的本地改动。在干净的工作区执行：

```sh
git switch master
git pull --ff-only origin master
git log -2 --oneline
```

新电脑可直接执行 `git clone -b master https://github.com/powerless520/OrbitRing.git`。个人设置和本机应用绑定不随 Git 迁移。Windows 本机配置在 `%LOCALAPPDATA%\OrbitRing\settings.json`，升级或回退前备份整个设置目录。旧版无法识别 3.0 的场景分区。

Windows 桌面项目使用 .NET 8 SDK 和 .NET Framework 4.8 引用程序集。在仓库根目录按需执行：

```powershell
dotnet build Windows/OrbitRing.csproj -c Release -o win-out
dotnet run --project Windows/Tests/Tests.csproj -c Release
dotnet build Windows/OrbitRing.csproj -c Release -p:OrbitRust=true -o win-rust
```

第三条需 Rust 的 x86_64-pc-windows-msvc 工具链和 MSVC 链接器。多架构打包参见 [Windows 工作流](../.github/workflows/windows.yml)。macOS 开发请先读 [开发指南](Development.md)，Rust 构建命令为 `ORBITRING_BUILD_RUST=1 ./build.sh`。日常小改动先编译并验证受影响的路径。

## 已完成的 Windows 3.0 预览版

- [场景模型](../Windows/Scenes.cs)、[编辑器](../Windows/SceneEditor.cs) 和 [运行入口](../Windows/SceneView.cs) 支持五套模板、轮盘分区、独立快捷键及多步启动。另有 [10 个可导入示例](../Windows/Examples/Scenes/)。场景目前最多 8 步，等待合计最多 5 秒。
- [AI 助手](../Windows/AssistantView.cs) 支持点选用途、工具和优先项，生成提示词交给外部 AI。外部客户端决定是否能显示可点击的问题。用户复制结果后在 OrbitRing 点击「粘贴并预览」，确认后保存。
- [场景快捷键](../Windows/SceneHotkeys.cs) 支持 Ctrl+Alt+1 至 9。文本默认手动复制，可在本机选择完成后复制，或[预填末步新进程的空白编辑框](../Windows/ScenePrefill.cs)。预填依赖 Windows UI Automation，不按回车。
- 保留左 Alt 长按重复事件修复、已有浏览器窗口激活和最小化恢复、资源管理器当前选项卡目录、Git Bash 优先及自定义终端。
- [当前格式](../Windows/Scenes.cs) 为 `OrbitRingScene` v1，轮盘为 [OrbitRing v7](../Windows/Core.cs)。本机程序路径、全局热键、剪贴板与预填授权须留在本机。Rust 手势与工作流核心沿用原版本。

## 3.1 开发进度

### 本机工作流编辑器

- Windows 与 macOS 已接入应用选择、保存和恢复草稿、单步试运行、整条预检、共享项目目录以及脚本确认。详见[工作流指南](Plugins.md)。场景的单步试运行不会复制或预填文本。
- 可分享的插件和场景仍限原有六类步骤。项目与脚本只存本机，执行前审阅，取消时不派发第一步。新增类型由平台端解析，保留原有 Rust 调度和可分享格式校验。
- 插件管理中的「＋ 项目工作区」生成共用目录的三个动作，支持打开编辑器与终端或单独打开其一。预检一次列出应用和目录问题，执行中显示每步状态。可单独重试失败步骤，重试脚本需重新确认。
- Windows 已验证本机应用、脚本确认、取消、失败和超时。使用真实 VS Code 按 A → B → A → B 切换含空格、中文和 & 的目录，最终两个项目各一个窗口。终端工作目录由测试程序核对。尚未验证 Cursor 或真实终端是否会复用已有项目窗口。Mac 本轮未构建，待实机验证。

### 试按和方向练习

- 从托盘或菜单栏选「试按触发键」，在 12 秒内回到目标应用按住再松开。只观察这次尝试，不拦截目标应用的正常输入，不派发轮盘动作。可在同一菜单取消。
- 切换默认轮盘或改绑应用前，按旧主分区的中心角显示新命中结果。正上方是 0°。可取消、确认切换，或「切换并练习」。练习使用新轮盘，只对可选且行为变化的方向出题。Esc 退出练习，已经确认的切换保留。

### 配置分享与导入

让用户从外部 AI 得到场景或轮盘后，能直接在 OrbitRing 核对并保存。保留不用联网、无需内置模型的手动导入方式。

### 1. 先统一导入与预览

[ConfigImport.cs](../Windows/ConfigImport.cs) 负责解析、重名处理、未绑定项和摘要。[ImportView.cs](../Windows/ImportView.cs) 复用场景编辑器与轮盘预览。剪贴板、链接与 MCP 共用校验，确认前不写设置、不启动应用。文件入口保留旧版对本机路径的迁移处理。提交前等候已有设置写入完成，再轮换备份。可在设置未变且未退出的情况下撤销最近一次导入。

### 2. 一键链接导入

格式为 `orbitring://import?data=<base64url>`，载荷为 UTF-8 JSON，最长 8000 个字符。[LocalBridge.cs](../Windows/LocalBridge.cs) 提供当前用户的协议注册和注销。[Program.cs](../Windows/Program.cs) 冷启动时打开预览，已运行时通过命名管道转交。

- 只接受导入，拒绝未知操作、重复参数、无效编码、超限内容和外部文件路径。不要通过协议运行场景、执行命令或下载远程配置。
- 链接只适合短且不敏感的配置。可从 Windows 场景详情、轮盘方案或 AI 助手直接复制。链接太长时改用 JSON，不支持协议唤起时仍可粘贴链接。

### 3. 本机 MCP 接入

[McpServer.cs](../Windows/McpServer.cs) 使用 [MCP stdio](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports)，以 `OrbitRing.exe --mcp` 启动。管道按用户及登录会话隔离，接收端在桌面线程核对权限。协议注册、MCP 和摘要授权均默认关闭。

| 接口 | 第一版行为 |
| --- | --- |
| `get_capabilities` | 返回平台、版本、动作类型、格式限制和示例 |
| `list_scenes` | 仅在授权后返回场景摘要，默认省略路径、网址和模板正文 |
| `preview_config` | `json` 接受场景、跨平台轮盘 JSON 或导入链接，校验后显示本机预览 |
| `apply_config` | 仅接受已预览且由用户确认的草稿，保存前核对版本并备份 |

用户在预览中批准后，Agent 仅能用返回的 `draft_id` 保存该份草稿。批准五分钟内有效，成功后失效。关闭权限、撤销批准或预览新草稿会清除之前的批准。暂不支持启动应用、运行场景或自动填写。

### 4. macOS 同步

- [统一预览](../Sources/OrbitRing/PortableImport.swift) 识别跨平台轮盘 v7 与场景 v1。可从「场景」或「轮盘方案」粘贴 JSON 和链接。完整 macOS 轮盘继续使用原文件导入入口。
- [场景管理](../Sources/OrbitRing/SceneCenter.swift) 支持导入文件、五套模板和同名副本。在「轮盘编辑」选中主分区或二级分区，切到「场景」，点「绑定当前分区」。确认时核对轮盘和分区，替换后可按 ⌘Z 撤销。删除场景会把关联分区改为待配置。导出轮盘不包含场景内容，场景需单独分享。
- 点「检查场景」可检查应用包及其可执行文件、普通目录、终端和默认浏览器。网址只检查格式。详情、轮盘与快捷键每次运行都会重新[逐步检查](../Sources/OrbitRing/SceneCheck.swift)。检查失败时会列出步骤号，未启动任何步骤。从菜单栏或「场景」可停止后续步骤，已打开的项目会保留。
- 默认请求 macOS 使用已打开的应用。取消「优先使用已打开的应用」后会请求新实例，部分应用只支持单实例。每一步等待系统处理打开请求，应用内部加载和网页渲染可能仍在继续。文本默认手动复制。「复制到剪贴板」只在全部步骤成功时复制，用 ⌘V 自行粘贴。
- [自动预填](../Sources/OrbitRing/ScenePrefill.swift) 需将末步设为「本机应用」，在编辑器选择「预填末步应用」，绑定程序并填写单行文字。保存后点「检查场景」，按提示授予辅助功能权限。检查只核对配置和权限。实际运行会请求新开末步应用，最多等约 5 秒，仅向焦点稳定的空白可写输入框插入文字。已有内容、密码框、排除的应用、复用旧进程、焦点改变或不支持辅助功能写入时会跳过。预填不改剪贴板、不模拟按键或回车。不要在模板中存放密码或密钥。
- 应用复用、复制及预填选择只保存在本机。更换末步绑定后需重新开启预填。导入链接、JSON 和 MCP 草稿不会开启预填。[预填测试](../Tests/OrbitRingTests/ScenePrefillTests.swift) 覆盖本机授权、顺序、取消、超时和 AppKit 文本视图焦点切换。跨进程写入还需用已授予辅助功能权限的 Mac 验证。
- 从「场景」或「轮盘方案」打开 [AI 助手](../Sources/OrbitRing/AssistantView.swift)。可生成入门练习、场景设计、轮盘设计或优化提示词。优化时仅引用当前主分区的类型。用户主动复制提示词到外部 AI，返回后可校验并预览结果。
- macOS 应用包声明 `orbitring` 协议。首次使用时在「偏好设置」开启「允许从链接预览场景或轮盘」。关闭时系统仍可能唤起应用，但不会打开配置预览。
- [配置存储](../Sources/OrbitRing/ConfigurationStore.swift) 使用 v12，保留原 v11 和它的备份。场景模板与应用绑定只存在本机配置中，分享场景时会包含模板，不包含应用路径。
- [场景编辑器](../Sources/OrbitRing/SceneEditor.swift) 可新建、修改和拖动排序步骤，编辑文本模板，指定 [⌃⌥1–9 快捷键](../Sources/OrbitRing/SceneShortcuts.swift)。快捷键只在本机保存，暂停监听、预览轮盘或进入排除的应用时释放。重命名时跟随更新轮盘上的原始名称，保留自定义名称。
- 在「偏好设置」打开「本机 MCP」并点击「复制 MCP 配置」，将配置粘贴到支持 stdio 的客户端。保持桌面应用运行。客户端以 `OrbitRing.app/Contents/MacOS/OrbitRing --mcp` 启动[协议进程](../Sources/OrbitRing/MCPServer.swift)，通过[当前用户的 Unix 套接字](../Sources/OrbitRing/MCPTransport.swift)请求桌面端处理上表四个工具。MCP 和场景摘要权限默认关闭。
- [桌面批准](../Sources/OrbitRing/MCPDesktop.swift)只针对当前预览的副本。设置变动、关闭服务或撤销批准会使草稿失效。手动导入和 MCP 共用备份、保存和撤销流程。设置未改动时，可在本次运行期间从场景、轮盘方案或偏好设置撤销最近一次导入。
- [场景测试](../Tests/OrbitRingTests/SceneRecipeTests.swift) 使用 Windows 的十份示例，覆盖二级分区绑定与撤销。[运行测试](../Tests/OrbitRingTests/SceneRunTests.swift) 使用本机目录和终端检查，记录打开和复制请求，覆盖多个错误、通过后再失效、重复触发和取消。[MCP 测试](../Tests/OrbitRingTests/MCPTests.swift) 覆盖握手、参数、取消、过期、一次性保存、摘要权限和撤销。仍需在 Mac 桌面验证冷启动、菜单栏驻留、窗口复用、快捷键冲突和真实客户端连接。

## Windows 场景回归

- [场景详情](../Windows/SceneView.cs) 的「检查场景」和三个运行入口共用[逐步检查](../Windows/Scenes.cs)。按步骤列出失效的应用、目录、终端和默认浏览器，任何一步检查失败都不会启动前面的步骤。网址只检查格式。实测字符映射表接失效终端、修复后复查、通过后再次失效和两步同时失效。桌面自测另覆盖窗口隐藏时运行失败后返回对应场景。
- [场景启动](../Windows/SceneLaunch.cs) 对新开的本机应用等待主窗口，对文件夹在独立 STA 线程核对资源管理器当前目录。每步最多等约 2.5 秒，超时继续执行，完成后列出未确认的步骤。新场景默认复用同路径应用窗口。旧配置缺少 `reuseApps` 时保持原行为，导出场景不携带此字段。预填末步始终单独启动。
- Windows 11 实测使用独立配置。字符映射表接系统版本窗口，检查先后顺序、重复运行、恢复最小化和关闭复用。下载目录接文档目录，检查资源管理器实际路径。文档目录接等待和独立测试编辑器，检查空框预填、已有文字保护和中途停止。

- [核心测试](../Windows/Tests/Program.cs) 遍历随包提供的十个场景，校验链接与 JSON 的一致性、同名处理、应用绑定、执行顺序与撤销。另覆盖五个内置模板。
- [桌面自测](../Windows/Program.cs) 使用独立配置，检查取消草稿、重复使用模板、快捷键冲突修正、停止后续步骤、补齐应用绑定、轮盘预览和 MCP 一次性批准。步骤调度使用真实工作流，最后的应用或网页打开操作由记录器替代。运行 `OrbitRing.exe --self-test` 时工作目录需包含 `Shared/Plugins` 下的示例插件。

## 实机验收场景

使用 [专注学习示例](../Windows/Examples/Scenes/08-learn.json) 分别从剪贴板、链接和 MCP 导入。三个入口应给出一致的步骤预览。取消不改变配置，确认只新增一份场景，不自动运行。再验证无效内容、重复名称、应用未绑定及托盘驻留时的行为。跨平台发布前同步 macOS 的交互和格式测试。
