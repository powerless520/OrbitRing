# OrbitRing for Windows · Preview

Windows 10/11 桌面预览版，使用 .NET Framework 4.8 或更高版本。解压完整 ZIP，保留同目录中的配置文件和许可证，双击 `OrbitRing.exe`。无需管理员权限。二进制文件未进行 Authenticode 签名。

- 默认按住左 Alt 约 220 ms，移向目标，松键执行。回到中心、按 Esc、点击鼠标或使用其他组合键取消。
- 点击「试用轮盘」可以在不执行操作的情况下预览。点击环上的分区进行编辑，通过箭头调整位置。每层 3–8 个分区，悬停 250 ms 展开二级轮盘。
- 关闭编辑器后应用仍在托盘运行，双击图标打开，右键可暂停、检查更新或退出。
- 支持选区截图到桌面或剪贴板、目录、终端、应用、系统默认浏览器、HTTP(S) 网址、回收站、窗口布局、二级轮盘。截屏仅限鼠标所在显示器。全屏、受保护或管理员窗口可能不支持调整。
- 配置保存在 `%LOCALAPPDATA%\OrbitRing\settings.json`。导入方案会新建副本，请从左上方选择后使用。「待配置」分区不能执行。导出会移除本机专用路径，网址和显示名称仍会保留。
- 不读取剪贴板历史或选中的文字。按住触发键时只判断其他键鼠事件是否打断手势，不记录按键内容。「检查更新」仅在点击后查询公开 GitHub Release，不自动下载安装。

开发时在仓库根目录运行以下命令。需要 .NET 8 SDK 和 .NET Framework 4.8 开发包或对应编译引用。

```powershell
dotnet run --project Windows/Tests/Tests.csproj
dotnet build Windows/OrbitRing.csproj -c Release
```

Windows 验证工作流还会执行 `OrbitRing.exe --self-test`，使用默认示例绘制编辑器、打开并取消悬浮轮盘。自检不注册全局输入监听，不读写实际设置，不执行分区动作。
