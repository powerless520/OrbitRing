# OrbitRing 3.1 计划与开发交接

更新于 2026-12-25。Windows 3.1.0 Preview 1 基于 `master` 的 `288de28` 开发，尚未发布。操作步骤见 [Windows 使用指南](../Windows/README.md)。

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
- [当前格式](../Windows/Scenes.cs) 为 `OrbitRingScene` v1；轮盘为 [OrbitRing v7](../Windows/Core.cs)。本机程序路径、全局热键、剪贴板与预填授权须留在本机。Rust 手势与工作流核心沿用原版本。新功能目前只在 Windows 实现，macOS 需要单独适配。

## 3.1 开发进度

让用户从外部 AI 得到场景或轮盘后，能直接在 OrbitRing 核对并保存。保留不用联网、无需内置模型的手动导入方式。

### 1. 先统一导入与预览

[ConfigImport.cs](../Windows/ConfigImport.cs) 负责解析、重名处理、未绑定项和摘要。[ImportView.cs](../Windows/ImportView.cs) 复用场景编辑器与轮盘预览。剪贴板、链接与 MCP 共用校验，确认前不写设置、不启动应用。文件入口保留旧版对本机路径的迁移处理。提交前等候已有设置写入完成，再轮换备份。可在设置未变且未退出的情况下撤销最近一次导入。

### 2. 一键链接导入

格式为 `orbitring://import?data=<base64url>`，载荷为 UTF-8 JSON，最长 8000 个字符。[LocalBridge.cs](../Windows/LocalBridge.cs) 提供当前用户的协议注册和注销。[Program.cs](../Windows/Program.cs) 冷启动时打开预览，已运行时通过命名管道转交。

- 只接受导入，拒绝未知操作、重复参数、无效编码、超限内容和外部文件路径。不要通过协议运行场景、执行命令或下载远程配置。
- 链接只适合短且不敏感的配置。首版可由本地工具生成链接，避免要求模型手算编码。链接太长或 AI 客户端不支持自定义协议时，提示使用「粘贴并预览」。

### 3. 本机 MCP 接入

[McpServer.cs](../Windows/McpServer.cs) 使用 [MCP stdio](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports)，以 `OrbitRing.exe --mcp` 启动。管道按用户及登录会话隔离，接收端在桌面线程核对权限。协议注册、MCP 和摘要授权均默认关闭。

| 接口 | 第一版行为 |
| --- | --- |
| `get_capabilities` | 返回平台、版本、动作类型、格式限制和示例 |
| `list_scenes` | 仅在授权后返回场景摘要，默认省略路径、网址和模板正文 |
| `preview_config` | 校验轮盘或场景，检查快捷键冲突，显示本机预览 |
| `apply_config` | 仅接受已预览且由用户确认的草稿，保存前核对版本并备份 |

用户在预览中批准后，Agent 仅能用返回的 `draft_id` 保存该份草稿。批准五分钟内有效，成功后失效。关闭权限、撤销批准或预览新草稿会清除之前的批准。暂不支持启动应用、运行场景或自动填写。

### 4. macOS 同步

[PortableWheel.swift](../Sources/OrbitRing/PortableWheel.swift) 与 [轮盘方案页](../Sources/OrbitRing/ProfilesView.swift) 已接入跨平台 v7 轮盘的粘贴预览与复制链接。macOS 原生完整方案继续从文件导入。后续在 Mac 上运行 `swift test` 和交互验收，再同步场景、系统协议唤起和 MCP。

## 首个验收场景

使用 [专注学习示例](../Windows/Examples/Scenes/08-learn.json) 分别从剪贴板、链接和 MCP 导入。三个入口应给出一致的步骤预览。取消不改变配置，确认只新增一份场景，不自动运行。再验证无效内容、重复名称、应用未绑定及托盘驻留时的行为。跨平台发布前同步 macOS 的交互和格式测试。
