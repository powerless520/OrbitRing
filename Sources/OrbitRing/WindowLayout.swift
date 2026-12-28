import Foundation

enum WindowPlacement: String, CaseIterable, Codable, Identifiable {
    case topLeft, top, topRight, left, maximize, right, bottomLeft, bottom, bottomRight
    case previousDisplay, center, nextDisplay, restore, minimize, toggleTopmost

    case leftThird, rightThird, leftTwoThirds, rightTwoThirds
    var isThird: Bool { [.leftThird, .rightThird, .leftTwoThirds, .rightTwoThirds].contains(self) }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .topLeft: return "左上角"
        case .top: return "上半屏"
        case .topRight: return "右上角"
        case .left: return "左半屏"
        case .maximize: return "最大化"
        case .right: return "右半屏"
        case .bottomLeft: return "左下角"
        case .bottom: return "下半屏"
        case .bottomRight: return "右下角"
        case .previousDisplay: return "上一屏"
        case .center: return "居中"
        case .nextDisplay: return "下一屏"
        case .restore: return "还原窗口"
        case .minimize: return "最小化"
        case .toggleTopmost: return "置顶"
        case .leftThird: return "左 1/3"
        case .rightThird: return "右 1/3"
        case .leftTwoThirds: return "左 2/3"
        case .rightTwoThirds: return "右 2/3"
        }
    }

    var symbol: String {
        switch self {
        case .topLeft: return "arrow.up.left"
        case .top: return "rectangle.tophalf.filled"
        case .topRight: return "arrow.up.right"
        case .left: return "rectangle.lefthalf.filled"
        case .maximize: return "arrow.up.left.and.arrow.down.right"
        case .right: return "rectangle.righthalf.filled"
        case .bottomLeft: return "arrow.down.left"
        case .bottom: return "rectangle.bottomhalf.filled"
        case .bottomRight: return "arrow.down.right"
        case .previousDisplay: return "arrow.left.to.line"
        case .center: return "rectangle.center.inset.filled"
        case .nextDisplay: return "arrow.right.to.line"
        case .restore: return "arrow.uturn.backward"
        case .minimize: return "minus.rectangle"
        case .toggleTopmost: return "pin"
        case .leftThird, .leftTwoThirds: return "rectangle.lefthalf.filled"
        case .rightThird, .rightTwoThirds: return "rectangle.righthalf.filled"
        }
    }

    var isHalf: Bool { self == .left || self == .right || self == .top || self == .bottom }

    var changesState: Bool { self == .minimize || self == .toggleTopmost }
    var changesDisplay: Bool { self == .previousDisplay || self == .nextDisplay }

    static func preset() -> [RingAction] {
        func item(_ placement: Self) -> RingAction { RingAction(kind: .window, placement: placement) }
        var zoom = item(.maximize)
        zoom.togglesMaximize = true
        let minimize = item(.minimize)
        var more = RingAction(kind: .group, name: "最小化", symbol: "minus.rectangle")
        more.children = [minimize, item(.previousDisplay), item(.center), item(.restore),
                         item(.nextDisplay), item(.toggleTopmost)]
        more.primaryID = minimize.id
        return [zoom, item(.topRight), item(.right), item(.bottomRight),
                more, item(.bottomLeft), item(.left), item(.topLeft)]
    }
}

enum LayoutIssue: Error, Equatable {
    case permission, ownWindow, noWindow, fullScreen, unsupported, oneDisplay, noHistory, focusChanged, failed
    case noPinCommand
    var message: String {
        switch self {
        case .noPinCommand: return "当前应用没有可用的窗口置顶菜单命令。"
        case .permission: return "窗口管理需要辅助功能权限。请在系统设置中允许 OrbitRing。"
        case .ownWindow: return "请在要整理的应用中唤出轮盘。"
        case .noWindow: return "没有可整理的前台窗口。"
        case .fullScreen: return "请先退出 macOS 全屏模式。"
        case .unsupported: return "这个窗口不支持所选的移动或缩放操作。"
        case .oneDisplay: return "需要连接另一台扩展显示器。"
        case .noHistory: return "此窗口还没有可还原的位置。"
        case .focusChanged: return "窗口已切换，已取消此次操作。"
        case .failed: return "应用未接受这次窗口调整。"
        }
    }
}

/// Top-left global coordinates in logical points, as used by the Accessibility API.
struct WindowDesktop: Equatable {
    struct Screen: Equatable {
        let frame: CGRect
        let visible: CGRect
    }

    let screens: [Screen]
    let primaryTop: CGFloat

    init(screens: [Screen], primaryTop: CGFloat) {
        self.primaryTop = primaryTop
        self.screens = screens.filter { Self.valid($0.frame) && Self.valid($0.visible) }.sorted {
            if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
            return $0.frame.minY < $1.frame.minY
        }
    }

    static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.minX.isFinite && rect.minY.isFinite &&
            rect.maxX.isFinite && rect.maxY.isFinite && rect.size.width > 0 && rect.size.height > 0
    }

    /// This same reflection converts in either direction, including displays above the primary.
    static func flip(_ rect: CGRect, at top: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }

    func screenIndex(for window: CGRect) throws -> Int {
        guard Self.valid(window), !screens.isEmpty else { throw LayoutIssue.noWindow }
        func area(_ screen: Screen) -> CGFloat {
            let rect = screen.frame.intersection(window)
            return rect.isNull ? 0 : rect.width * rect.height
        }
        func distance(_ screen: Screen) -> CGFloat {
            hypot(window.midX - screen.frame.midX, window.midY - screen.frame.midY)
        }
        return screens.indices.min { a, b in
            let first = area(screens[a]), second = area(screens[b])
            return first == second ? distance(screens[a]) < distance(screens[b]) : first > second
        } ?? 0
    }

    func destination(_ placement: WindowPlacement, window: CGRect, original: CGRect? = nil) throws -> CGRect {
        guard !placement.changesState else { throw LayoutIssue.unsupported }
        let index = try screenIndex(for: window)
        let area = screens[index].visible
        if placement == .restore {
            guard let original, Self.valid(original) else { throw LayoutIssue.noHistory }
            // If the original monitor was disconnected, recover the title bar on the current display.
            let title = CGRect(x: original.minX, y: original.minY, width: original.width, height: min(24, original.height))
            if screens.contains(where: { screen in
                let part = screen.visible.intersection(title)
                return !part.isNull && part.width >= min(90, title.width) && part.height >= min(12, title.height)
            }) { return original }
            return Self.centered(original.size, in: area)
        }
        if placement.changesDisplay {
            guard screens.count >= 2 else { throw LayoutIssue.oneDisplay }
            let step = placement == .nextDisplay ? 1 : -1
            let next = screens[(index + step + screens.count) % screens.count].visible
            let width = min(next.width, max(1, (window.width * next.width / area.width).rounded()))
            let height = min(next.height, max(1, (window.height * next.height / area.height).rounded()))
            let x = ((window.minX - area.minX) * next.width / area.width).rounded()
            let y = ((window.minY - area.minY) * next.height / area.height).rounded()
            return CGRect(x: next.minX + max(0, min(x, next.width - width)),
                          y: next.minY + max(0, min(y, next.height - height)), width: width, height: height)
        }
        return Self.tile(placement, window: window, in: area)
    }

    private static func centered(_ size: CGSize, in area: CGRect) -> CGRect {
        let w = min(area.width, size.width), h = min(area.height, size.height)
        return CGRect(x: area.minX + floor((area.width - w) / 2),
                      y: area.minY + floor((area.height - h) / 2), width: w, height: h)
    }

    static func tile(_ placement: WindowPlacement, window: CGRect, in area: CGRect) -> CGRect {
        if placement == .center { return centered(window.size, in: area) }
        if placement.isThird {
            let left = placement == .leftThird || placement == .leftTwoThirds
            let units: CGFloat = placement == .leftThird || placement == .rightTwoThirds ? 1 : 2
            let edge = area.minX + (area.width * units / 3).rounded()
            return CGRect(x: left ? area.minX : edge, y: area.minY,
                          width: left ? edge - area.minX : area.maxX - edge, height: area.height)
        }
        let splitX = area.minX + floor(area.width/2), splitY = area.minY + floor(area.height/2)
        let left = [.left, .topLeft, .bottomLeft].contains(placement)
        let right = [.right, .topRight, .bottomRight].contains(placement)
        let top = [.top, .topLeft, .topRight].contains(placement)
        let bottom = [.bottom, .bottomLeft, .bottomRight].contains(placement)
        let x = right ? splitX : area.minX, y = bottom ? splitY : area.minY
        return CGRect(x: x, y: y, width: (left ? splitX : area.maxX) - x,
                      height: (top ? splitY : area.maxY) - y)
    }

    /// Respect an app's minimum size by anchoring the actual window to the chosen edge.
    static func anchored(_ actual: CGSize, target: CGRect, in area: CGRect) -> CGPoint {
        func axis(_ start: CGFloat, _ length: CGFloat, _ actual: CGFloat,
                  _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let end = start + length
            let aligned = abs(end - high) < 1 ? high - actual :
                (abs(start - low) < 1 ? low : start + floor((length - actual) / 2))
            return max(low, min(high - actual, aligned))
        }
        return CGPoint(x: axis(target.minX, target.width, actual.width, area.minX, area.maxX),
                       y: axis(target.minY, target.height, actual.height, area.minY, area.maxY))
    }

    static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX-b.minX) <= 2 && abs(a.minY-b.minY) <= 2 &&
        abs(a.width-b.width) <= 2 && abs(a.height-b.height) <= 2
    }
}

struct WindowHistory<Key: Equatable> {
    private struct Record {
        let key: Key
        let original: CGRect
        let applied: CGRect
        let maximized: Bool
        let requestedHalf: CGRect?
    }
    private var records: [Record] = []
    var count: Int { records.count }

    func original(for key: Key) -> CGRect? { records.first { $0.key == key }?.original }

    // Compare with the frame the app actually accepted, including size-constrained windows.
    func isMaximized(_ key: Key, frame: CGRect) -> Bool {
        guard let record = records.first(where: { $0.key == key }), record.maximized else { return false }
        return WindowDesktop.matches(record.applied, frame)
    }

    func requestedHalf(for key: Key, frame: CGRect) -> CGRect? {
        guard let record = records.first(where: { $0.key == key }),
              WindowDesktop.matches(record.applied, frame) else { return nil }
        return record.requestedHalf
    }

    mutating func remember(_ key: Key, before: CGRect, after: CGRect, maximized: Bool = false,
                           requestedHalf: CGRect? = nil) {
        guard !WindowDesktop.matches(before, after) else { return }
        let old = records.first { $0.key == key }
        let original = old.flatMap { WindowDesktop.matches($0.applied, before) ? $0.original : nil } ?? before
        clear(key)
        records.insert(Record(key: key, original: original, applied: after, maximized: maximized,
                              requestedHalf: requestedHalf), at: 0)
        if records.count > 32 { records.removeLast() }
    }

    mutating func clear(_ key: Key) { records.removeAll { $0.key == key } }
}
