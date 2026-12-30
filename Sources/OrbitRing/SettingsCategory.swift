import Foundation

enum SettingsCategory: String, CaseIterable, Identifiable {
    case gestures = "触发与手势"
    case appearance = "外观与反馈"
    case rules = "应用规则"
    case windows = "窗口管理"
    case textTools = "划词工具"
    case screenshots = "截图与贴图"
    case clipboard = "剪贴板"
    case files = "文件与访达"
    case plugins = "插件与工作流"
    case shortcuts = "快捷键"
    case general = "通用设置"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .gestures: return "hand.draw"
        case .appearance: return "paintpalette"
        case .rules: return "square.stack.3d.up"
        case .windows: return "macwindow.on.rectangle"
        case .textTools: return "text.cursor"
        case .screenshots: return "camera.viewfinder"
        case .clipboard: return "list.clipboard"
        case .files: return "folder"
        case .plugins: return "puzzlepiece.extension"
        case .shortcuts: return "keyboard"
        case .general: return "gearshape"
        }
    }

    var summary: String {
        switch self {
        case .gestures: return "选择唤出轮盘的方式，调整划选速度与停留时间。"
        case .appearance: return "调整轮盘的大小、主题、音效和触控板反馈。"
        case .rules: return "让不同应用使用专属轮盘或快捷操作。"
        case .windows: return "预览窗口布局，设置半屏、最大化和跨屏操作。"
        case .textTools: return "在其他应用选中文字后，按住触发键打开划词轮盘。"
        case .screenshots: return "管理截图后的缩略图、标注、贴图和最近截图。"
        case .clipboard: return "选择要保留的内容，管理隐私和取色工具。"
        case .files: return "选择默认终端、文件编辑器和访达拖拽方式。"
        case .plugins: return "管理插件、工作流和场景，控制导入方式。"
        case .shortcuts: return "查看编辑快捷键，为轮盘或场景分配按键。"
        case .general: return "管理登录启动、系统权限、版本和默认设置。"
        }
    }

    private var keywords: String {
        switch self {
        case .gestures: return "触发键 option alt ⌥ 鼠标 侧键 快速划选 连续划选 二级 分组停留 最小转角 转向距离 按住时长 试用轮盘 手势引擎 rust swift gesture 诊断 试按 练习 边界保护 防误触"
        case .appearance: return "轮盘直径 颜色 高亮 外观动效 透明度 音量 音色 声音 触控板触觉反馈 自定义音效 震动 theme sound"
        case .rules: return "绑定 方案 停用 前台 专属快捷键 应用专属快捷操作 应用操作 app rules"
        case .windows: return "组合布局 项目工作区 项目窗口 返回编辑器 返回终端 补开 窗口标题 检查匹配 自动排窗 还原整组 1/3 2/3 分屏 左半屏 右半屏 上半屏 下半屏 划选时预览窗口位置 最小化 置顶 取消置顶 居中 下一屏 显示器 还原 辅助功能 window"
        case .textTools: return "翻译 搜索 大写 小写 大小写 json 时间戳 辅助功能 selection"
        case .screenshots: return "预览 时长 相机 截屏 识字 ocr 翻译 保存 马赛克 框选 屏幕录制 历史 消失 缩略图停留时间 保留最近截图 冻结 快照 延时 指针 截图快捷键 screenshot"
        case .clipboard: return "剪切板 记录剪贴板历史 排除应用 图片 复制 粘贴 文字 置顶 取色 默认取色格式 最近颜色 hex rgb hsl clipboard paste"
        case .files: return "默认终端 工作目录 跟随访达当前目录 打开主目录 文件夹 拖动 文件拖拽轮盘 访达选中项菜单 授权 自动化 finder terminal ghostty iterm vscode"
        case .plugins: return "导入链接 预览 链接 撤销 自动化 plugin workflow scene"
        case .shortcuts: return "发送按键 发送快捷键 录制 撤销 重做 复制分区 command ⌘ 超级搜索 搜索快捷键 空格 keyboard shortcut search"
        case .general: return "开机自启 开机启动 启动项 输入监控 辅助功能 屏幕录制 版本 更新 重置 恢复默认轮盘 登录时启动 update"
        }
    }

    static func matches(_ query: String) -> [Self] {
        let terms = query.lowercased().split(whereSeparator: { $0.isWhitespace })
        guard !terms.isEmpty else { return allCases }
        return allCases.filter { category in
            let text = [category.rawValue, category.summary, category.keywords].joined(separator: " ")
            return terms.allSatisfy { text.contains($0) }
        }
    }
}
