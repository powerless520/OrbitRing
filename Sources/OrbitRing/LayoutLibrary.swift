import AppKit
import ApplicationServices

struct LayoutFailure: LocalizedError {
    let message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
    static func describe(_ error: Error) -> String {
        (error as? LayoutIssue)?.message ?? error.localizedDescription
    }
}

// Only match complete title components. A substring like "demo" can also
// occur in "demo-old". Never persist the list of open window titles.
enum LayoutTitle {
    static func matches(_ title: String, _ rule: String?) -> Bool {
        guard let rule, !rule.isEmpty else { return true }
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == rule { return true }
        let parts = [" — ", " – ", " - ", " | ", " • "].reduce([text]) { parts, separator in
            parts.flatMap { $0.components(separatedBy: separator) }
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        // In a standard editor title the first field can be a file from another project.
        if parts.count >= 2, let suffix = parts.last, ["Cursor", "Visual Studio Code", "Visual Studio Code Insiders"].contains(suffix) {
            return parts[parts.count - 2] == rule
        }
        return parts.contains(rule)
    }
}

struct LayoutWorkspace: Codable, Equatable {
    let reference: String
    let directory: String
    let editor: String

    init?(_ draft: WorkflowDraft) {
        let steps = draft.current.steps.filter(\.enabled)
        guard let directory = draft.project, !directory.isEmpty,
              let app = steps.first(where: { $0.kind == .projectApp }),
              let editor = draft.bindings[app.value],
              steps.contains(where: { $0.kind == .projectTerminal }) else { return nil }
        self.directory = directory
        self.editor = URL(fileURLWithPath: editor).resolvingSymlinksInPath().path
        reference = draft.file.id + "/" + draft.current.id
    }

    var projectName: String { URL(fileURLWithPath: directory).lastPathComponent }
}

struct LayoutSlot: Codable, Identifiable, Equatable {
    var id = UUID()
    var path: String
    var screen = ""
    var titleRule: String?
    var placement: WindowPlacement? = .left { didSet { recorded = nil } }
    var x = 0 { didSet { recorded = nil } }
    var y = 0 { didSet { recorded = nil } }
    var width = 50 { didSet { recorded = nil } }
    var height = 100 { didSet { recorded = nil } }

    // Keep percentages editable and readable by older versions, but avoid rounding on capture.
    struct RecordedRegion: Codable, Equatable {
        let relative: CGRect
        let size: CGSize

        func target(in area: CGRect) -> CGRect? {
            guard size.width > 0, size.height > 0, !relative.isEmpty,
                  CGRect(origin: .zero, size: size).insetBy(dx: -4, dy: -4).contains(relative) else { return nil }
            if size == area.size { return relative.offsetBy(dx: area.minX, dy: area.minY) }
            func horizontal(_ x: CGFloat) -> CGFloat { (x * area.width / size.width).rounded() }
            func vertical(_ y: CGFloat) -> CGFloat { (y * area.height / size.height).rounded() }
            let left = horizontal(relative.minX), top = vertical(relative.minY)
            let right = horizontal(relative.maxX), bottom = vertical(relative.maxY)
            guard right > left, bottom > top else { return nil }
            return CGRect(x: area.minX + left, y: area.minY + top, width: right - left, height: bottom - top)
        }
    }
    private(set) var recorded: RecordedRegion?

    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    static let tiles: [WindowPlacement] = [.left, .right, .leftThird, .leftTwoThirds, .rightThird, .rightTwoThirds,
                                         .top, .bottom, .topLeft, .topRight, .bottomLeft, .bottomRight, .maximize]
    var valid: Bool {
        guard path.hasPrefix("/"), path.lowercased().hasSuffix(".app") else { return false }
        if let rule = titleRule, !rule.isEmpty {
            guard rule.utf16.count <= 256, rule == rule.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rule.contains(where: { $0.isNewline }) else { return false }
        }
        if let placement { return Self.tiles.contains(placement) }
        return (0...99).contains(x) && (0...99).contains(y) &&
            (1...100-x).contains(width) && (1...100-y).contains(height)
    }

    func rect(in area: CGRect) -> CGRect {
        if let placement { return WindowDesktop.tile(placement, window: area, in: area) }
        if let frame = recorded?.target(in: area) { return frame }
        func edge(_ value: Int, _ length: CGFloat) -> CGFloat { (length * CGFloat(value) / 100).rounded() }
        let left = edge(x, area.width), top = edge(y, area.height)
        return CGRect(x: area.minX + left, y: area.minY + top,
                      width: edge(x + width, area.width) - left, height: edge(y + height, area.height) - top)
    }

    mutating func record(_ rect: CGRect, in area: CGRect, screenID: String) throws {
        guard !area.isEmpty, !rect.isEmpty, area.insetBy(dx: -4, dy: -4).contains(rect) else {
            throw LayoutFailure("\(name) 超出工作区，请先移到一块屏幕内。")
        }
        func pct(_ distance: CGFloat, _ extent: CGFloat) -> Int {
            min(100, max(0, Int((100 * distance / extent).rounded())))
        }
        x = pct(rect.minX - area.minX, area.width)
        y = pct(rect.minY - area.minY, area.height)
        width = pct(rect.maxX - area.minX, area.width) - x
        height = pct(rect.maxY - area.minY, area.height) - y
        screen = screenID
        placement = nil
        guard valid else { throw LayoutFailure("窗口太小，无法记录。") }
        recorded = RecordedRegion(relative: rect.offsetBy(dx: -area.minX, dy: -area.minY), size: area.size)
    }
}

struct LayoutGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var slots: [LayoutSlot] = []
    var launch = false
    var automatic = false
    var timeout = 10
    var workspace: LayoutWorkspace?

    func linked(to draft: WorkflowDraft) -> Bool {
        guard let workspace else { return false }
        return LayoutWorkspace(draft) == workspace
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 32,
              (1...8).contains(slots.count), (2...60).contains(timeout) else {
            throw LayoutFailure("请输入 1–32 字名称，添加 1–8 个应用，等待时间为 2–60 秒。")
        }
        guard Set(slots.map(\.path)).count == slots.count else { throw LayoutFailure("同一应用只能添加一次。") }
        if let workspace, slots.contains(where: { $0.path == workspace.editor && ($0.titleRule ?? "").isEmpty }) {
            throw LayoutFailure("请为编辑器填写项目标题，避免移动其他项目窗口。")
        }
        for slot in slots where !slot.valid { throw LayoutFailure("\(slot.name) 的标题或区域无效，请检查标题首尾空格和位置、宽高。") }
    }
}

struct LayoutDisplay: Identifiable {
    let id: String
    let name: String
    let area: CGRect

    @MainActor static func all() -> [LayoutDisplay] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
            return Self(id: CFUUIDCreateString(nil, uuid) as String, name: screen.localizedName,
                        area: WindowDesktop.flip(screen.visibleFrame, at: top))
        }
    }
}

@MainActor
final class LayoutLibrary: ObservableObject {
    static let shared = LayoutLibrary(defaults: .standard, center: NSWorkspace.shared.notificationCenter)
    private let defaults: UserDefaults
    private let center: NotificationCenter
    private var enabled: (() -> Bool)?
    private let key = "orbit.windowGroups.v1"
    @Published private(set) var groups: [LayoutGroup] = []
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    private var task: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var notify: (String) -> Void = { _ in }
    private struct Move {
        let window: FocusedWindow
        let before: CGRect
        let area: CGRect
        let target: CGRect
        let name: String
        var applied: CGRect?
    }
    private var last: [Move] = []
    private var previousDesktop: WindowDesktop?
    var commands: [RingAction] {
        groups.map { RingAction(kind: .layoutRef, name: $0.name, target: $0.id.uuidString) } +
            [RingAction(kind: .layoutRef, name: "还原整组窗口", target: "undo")] +
            groups.filter { $0.workspace != nil }.flatMap { group in
                ProjectCommand.allCases.map { command in
                    RingAction(kind: .layoutRef, name: command.title + " · " + group.name, target: command.target(group.id))
                }
            }
    }

    init(defaults: UserDefaults, center: NotificationCenter) {
        self.defaults = defaults
        self.center = center
        if let data = defaults.data(forKey: key) {
            do { groups = try JSONDecoder().decode([LayoutGroup].self, from: data) }
            catch { status = "无法读取已保存的组合布局。" }
        }
    }

    func save(_ input: LayoutGroup, delete: Bool = false) throws {
        guard !busy else { throw LayoutFailure("请先停止当前布局。") }
        var next = groups
        if delete { next.removeAll { $0.id == input.id } }
        else {
            var group = input
            group.name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try group.validate()
            guard !next.contains(where: { $0.id != group.id && $0.name == group.name }) else {
                throw LayoutFailure("布局名称已存在。")
            }
            if let link = group.workspace, next.contains(where: { $0.id != group.id && $0.workspace?.reference == link.reference }) {
                throw LayoutFailure("该工作区已绑定其他布局，请先解除原绑定。")
            }
            if group.automatic { for i in next.indices { next[i].automatic = false } }
            if let i = next.firstIndex(where: { $0.id == group.id }) { next[i] = group }
            else { next.append(group) }
        }
        defaults.set(try JSONEncoder().encode(next), forKey: key)
        if delete || groups.first(where: { $0.id == input.id })?.workspace != input.workspace {
            ProjectWindows.shared.forget(input.id)
        }
        groups = next
        refreshWatcher()
        status = delete ? "布局已删除" : "已保存「\(input.name)」"
    }

    func start(enabled: @escaping () -> Bool, notice: @escaping (String) -> Void) {
        stop()
        notify = notice
        self.enabled = enabled
        refreshWatcher()
    }

    private func refreshWatcher() {
        guard let enabled, groups.contains(where: \.automatic) else {
            if let observer { center.removeObserver(observer) }
            observer = nil
            return
        }
        guard observer == nil else { return }
        observer = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                      object: nil, queue: .main) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.busy, enabled(), let group = self.groups.first(where: \.automatic),
                      let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let path = app.bundleURL?.resolvingSymlinksInPath().path,
                      let slot = group.slots.first(where: { $0.path == path }) else { return }
                var single = group
                single.slots = [slot]
                single.launch = false
                self.begin(single, launched: app)
            }
        }
    }

    func stop() {
        task?.cancel()
        enabled = nil
        refreshWatcher()
    }
    func cancel() { task?.cancel() }

    private func applications(_ path: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path
        }
    }

    private func resolve(_ slot: LayoutSlot, displays: [LayoutDisplay], capture: Bool) throws -> Move {
        let apps = applications(slot.path)
        guard apps.count <= 1 else { throw LayoutFailure("多个实例，无法唯一定位。") }
        let window = try FocusedWindow(apps.first, forGroup: true, titleRule: slot.titleRule)
        let frame = try window.frame()
        guard let current = displays.max(by: { a, b in
            func score(_ screen: LayoutDisplay) -> CGFloat {
                let overlap = screen.area.intersection(frame)
                return overlap.isNull ? 0 : overlap.width * overlap.height
            }
            return score(a) < score(b)
        }), current.area.intersects(frame) else { throw LayoutIssue.noWindow }
        let area = try capture || slot.screen.isEmpty ? current.area : screen(slot, displays).area
        let goal = slot.rect(in: area)
        guard capture || window.permitsResize() || goal.size == frame.size else { throw LayoutIssue.unsupported }
        return Move(window: window, before: frame, area: area, target: goal, name: slot.name)
    }

    private func screen(_ slot: LayoutSlot, _ displays: [LayoutDisplay]) throws -> LayoutDisplay {
        guard let display = displays.first(where: { $0.id == slot.screen }) else {
            throw LayoutFailure("\(slot.name) 的显示器未连接。")
        }
        return display
    }

    func inspect(_ slot: LayoutSlot) throws -> String {
        guard AXIsProcessTrusted() else { throw LayoutIssue.permission }
        do {
            let match = try resolve(slot, displays: LayoutDisplay.all(), capture: true)
            let title = match.window.currentTitle ?? ""
            guard LayoutTitle.matches(title, slot.titleRule) else { throw LayoutIssue.noWindow }
            return "匹配到一个窗口，未移动。\n" + (title.isEmpty ? slot.name : title)
        } catch LayoutIssue.noWindow {
            throw LayoutFailure("未找到匹配的普通窗口，请检查应用、窗口状态和标题。")
        }
    }

    func capture(_ input: LayoutGroup) throws -> LayoutGroup {
        guard !input.slots.isEmpty else { throw LayoutFailure("请先添加应用。") }
        var result = input
        let displays = LayoutDisplay.all()
        for i in result.slots.indices {
            do {
                let move = try resolve(result.slots[i], displays: displays, capture: true)
                guard let display = displays.first(where: { $0.area == move.area }) else { throw LayoutIssue.noWindow }
                try result.slots[i].record(move.before, in: move.area, screenID: display.id)
            } catch { throw LayoutFailure("\(input.slots[i].name) · \(LayoutFailure.describe(error))") }
        }
        return result
    }

    func run(_ id: String) {
        guard !busy else { notify("正在排列窗口，请稍候。"); return }
        if id == "undo" { undo(); return }
        if let (command, uuid) = ProjectCommand.parse(id) {
            guard let group = groups.first(where: { $0.id == uuid && $0.workspace != nil }) else {
                notify("请重新关联项目工作区。"); return
            }
            ProjectWindows.shared.run(command, group: group, notice: notify)
            return
        }
        guard let group = groups.first(where: { $0.id == UUID(uuidString: id) }) else {
            notify("找不到组合布局，请重新绑定。"); return
        }
        begin(group)
    }

    func afterWorkspace(_ draft: WorkflowDraft, reference: String) {
        let matches = groups.filter { $0.workspace?.reference == reference }
        guard let group = matches.first else { return }
        guard matches.count == 1, group.linked(to: draft) else {
            notify("项目目录或编辑器已变化，未排列窗口。请重新绑定工作区。")
            return
        }
        guard !busy else { notify("已有布局正在运行，已跳过工作区布局。"); return }
        begin(group, fromWorkspace: true)
    }

    private func begin(_ group: LayoutGroup, launched: NSRunningApplication? = nil, fromWorkspace: Bool = false) {
        busy = true
        status = "正在准备「\(group.name)」…"
        task = Task {
            defer { busy = false; task = nil; notify(status) }
            do { try await arrange(group, launched: launched, fromWorkspace: fromWorkspace) }
            catch is CancellationError { status = "已停止，已打开的应用会保留。" }
            catch { status = LayoutFailure.describe(error) }
        }
    }

    private func arrange(_ group: LayoutGroup, launched: NSRunningApplication?, fromWorkspace: Bool) async throws {
        try group.validate()
        try Task.checkCancellation()
        guard AXIsProcessTrusted() else { throw LayoutIssue.permission }
        let desktop = WindowDesktop.current()
        let displays = LayoutDisplay.all()
        let workspace = NSWorkspace.shared
        let front = workspace.frontmostApplication
        let deadline = ContinuousClock.now.advanced(by: .seconds(group.timeout))
        var missing: [LayoutSlot] = []
        for slot in group.slots {
            if !slot.screen.isEmpty { _ = try screen(slot, displays) }
            guard FileManager.default.fileExists(atPath: slot.path) else { throw LayoutFailure("\(slot.name) 不存在。") }
            if applications(slot.path).isEmpty { missing.append(slot) }
            else {
                do { _ = try resolve(slot, displays: displays, capture: false) }
                catch LayoutIssue.noWindow { continue }
                catch { throw LayoutFailure("\(slot.name) · \(LayoutFailure.describe(error))") }
            }
        }
        guard missing.isEmpty || group.launch || fromWorkspace else {
            throw LayoutFailure("请先打开 " + missing.map(\.name).joined(separator: "、"))
        }
        for slot in missing where !fromWorkspace {
            try Task.checkCancellation()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            workspace.openApplication(at: URL(fileURLWithPath: slot.path), configuration: config) { _, _ in }
        }
        var prior: [Move] = []
        while true {
            try Task.checkCancellation()
            guard desktop == WindowDesktop.current() else { throw LayoutIssue.focusChanged }
            if launched?.isTerminated == true { throw LayoutIssue.focusChanged }
            if let now = workspace.frontmostApplication, now != front, now != launched,
               !(fromWorkspace ? group.slots : missing).contains(where: { $0.path == now.bundleURL?.resolvingSymlinksInPath().path }) {
                throw LayoutIssue.focusChanged
            }
            var moves: [Move] = []
            var waiting = ""
            for slot in group.slots {
                do { moves.append(try resolve(slot, displays: displays, capture: false)) }
                catch LayoutIssue.noWindow {
                    waiting = slot.name + (slot.titleRule.map { "「\($0)」" } ?? "")
                    break
                }
                catch { throw LayoutFailure("\(slot.name) · \(LayoutFailure.describe(error))") }
            }
            guard ContinuousClock.now < deadline else {
                throw LayoutFailure("等待 \(waiting.isEmpty ? group.name : waiting) 窗口就绪超时，未执行布局。")
            }
            if waiting.isEmpty && moves.count == prior.count &&
                zip(moves, prior).allSatisfy({ $0.window.key == $1.window.key && $0.before == $1.before }) {
                try apply(moves, desktop: desktop, front: workspace.frontmostApplication)
                return
            }
            prior = moves
            status = waiting.isEmpty ? "正在确认窗口位置…" : "等待 \(waiting) 就绪…"
            try await Task.sleep(nanoseconds: 220_000_000)
        }
    }

    private func apply(_ moves: [Move], desktop: WindowDesktop, front: NSRunningApplication?) throws {
        var changed: [Move] = []
        do {
            for var move in moves where !WindowDesktop.matches(move.target, move.before) {
                guard NSWorkspace.shared.frontmostApplication == front,
                      WindowDesktop.current() == desktop else { throw LayoutIssue.focusChanged }
                let actual = try WindowWriter.apply(move.target, before: move.before, to: move.window,
                                                    workArea: move.area, restoring: false)
                move.applied = actual
                changed.append(move)
            }
        } catch {
            let remaining = restore(changed)
            if !remaining.isEmpty { last = remaining; previousDesktop = desktop }
            throw LayoutFailure(LayoutFailure.describe(error) + (remaining.isEmpty ? "" : " 部分窗口未能回退。"))
        }
        if !changed.isEmpty { last = changed; previousDesktop = desktop }
        let limited = changed.compactMap { move -> String? in
            guard let actual = move.applied, !WindowDesktop.matches(actual, move.target) else { return nil }
            return move.name
        }
        status = "已排列 \(moves.count) 个窗口" + (limited.isEmpty ? "" : " · 尺寸受限 " + limited.joined(separator: "、"))
    }

    private func restore(_ moves: [Move]) -> [Move] {
        moves.filter { move in
            guard let applied = move.applied,
                  let frame = try? WindowWriter.apply(move.before, before: applied, to: move.window,
                                                      workArea: move.area, restoring: true) else { return true }
            return !WindowDesktop.matches(frame, move.before)
        }
    }

    private func undo() {
        if last.isEmpty { status = "还没有可还原的组合布局。" }
        else if previousDesktop != WindowDesktop.current() { status = "显示器已变化，请恢复原显示器后再试。" }
        else {
            last = restore(last)
            status = last.isEmpty ? "已还原整组窗口" : "窗口已变化，未还原 " + last.map(\.name).joined(separator: "、")
        }
        notify(status)
    }
}
