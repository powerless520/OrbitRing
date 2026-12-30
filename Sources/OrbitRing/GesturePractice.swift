import Foundation

/// Stores only aggregate hit and cancellation counts. Never stores a point, angle or action.
struct GesturePractice: Equatable {
    static let directions = ["上", "右上", "右", "右下", "下", "左下", "左", "左上"]
    static let thresholds = [0, 2, 4, 6]
    static func margin(dx: Double, dy: Double, count: Int) -> Double {
        guard count >= 3, dx.isFinite, dy.isFinite, dx != 0 || dy != 0 else { return 0 }
        let width = 360 / Double(count)
        let angle = atan2(dx, -dy) * 180 / .pi
        return max(0, width / 2 - abs(angle.remainder(dividingBy: width)))
    }
    static func blocks(_ threshold: Int, margin: Double) -> Bool {
        thresholds.contains(threshold) && threshold > 0 && margin < Double(threshold)
    }

    private(set) var total = 0, errors = 0
    private(set) var saved = [0, 0, 0, 0], lost = [0, 0, 0, 0]
    mutating func record(hit: Bool, margin: Double) {
        total += 1
        if !hit { errors += 1 }
        for (i, threshold) in Self.thresholds.enumerated() where Self.blocks(threshold, margin: margin) {
            if hit { lost[i] += 1 } else { saved[i] += 1 }
        }
    }
    var summary: String {
        var rows = ["练习 \(total) 次 · 原始错选 \(errors) 次"]
        for i in 1...3 {
            rows.append("\(Self.thresholds[i])° · 阻止错选 \(saved[i]) 次，取消正确选择 \(lost[i]) 次")
        }
        return rows.joined(separator: "\n")
    }
}

/// Optional session-only timing. Points and event contents never enter the sample buffers.
final class GestureTiming {
    private final class Presentation {
        let press: Double
        let trigger: Double
        var creation: Double?
        var orderStart: Double?
        var orderEnd: Double?

        init(press: Double, trigger: Double) {
            self.press = press
            self.trigger = trigger
        }
    }

    private struct Breakdown {
        let total: Double
        let hold: Double
        let creation: Double?
        let order: Double
    }

    private static let limit = 256
    var enabled = false { didSet { armed = nil; showing = nil; released = nil } }
    private var armed: Double?, released: Double?
    private var showing: Presentation?
    private var samples = [[Double]](repeating: [], count: 4)
    private var draws = [Breakdown]()
    private let clock: () -> Double
    init(clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime * 1000 }) {
        self.clock = clock
    }
    private var now: Double { clock() }
    func arm() { if enabled { armed = now; showing = nil; released = nil } }
    func trigger(direct: Bool) {
        guard enabled, let start = armed else { return }
        let time = now
        armed = nil
        add(0, time - start)
        if direct { released = time } else { showing = Presentation(press: start, trigger: time) }
    }
    func creatingPanel<T>(_ create: () -> T) -> T {
        guard let attempt = showing else { return create() }
        let start = now
        let result = create()
        attempt.creation = now - start
        return result
    }
    func orderingPanel(_ order: () -> Void) {
        guard let attempt = showing else { order(); return }
        attempt.orderStart = now
        order()
        attempt.orderEnd = now
    }
    func firstDraw() {
        guard enabled, let start = showing else { return }
        showing = nil
        let end = now
        add(1, end - start.trigger)
        // A direct flick has no window. Pair the endpoints of each visible
        // gesture before calculating percentiles, even when samples roll over.
        add(3, end - start.press)
        // Drawing may start synchronously inside orderFrontRegardless().
        // Keep only durations from the same frame, never a window or timestamp.
        if let orderStart = start.orderStart {
            if draws.count == Self.limit { draws.removeFirst() }
            draws.append(Breakdown(total: end - start.press, hold: start.trigger - start.press,
                                   creation: start.creation, order: (start.orderEnd ?? end) - orderStart))
        }
    }
    func release() { if enabled { released = now } }
    func dispatch() {
        guard enabled, let start = released else { return }
        released = nil
        add(2, now - start)
    }
    func clear() {
        armed = nil; showing = nil; released = nil
        for i in samples.indices { samples[i].removeAll() }
        draws.removeAll()
    }
    func add(_ stage: Int, _ ms: Double) {
        guard enabled, ms >= 0, ms.isFinite else { return }
        if samples[stage].count >= Self.limit { samples[stage].removeFirst() }
        samples[stage].append(ms)
    }
    var summary: String {
        var lines = ["按下至触发", "触发至开始绘制", "松键至动作回调", "唤起总耗时（含长按）"].enumerated().compactMap { i, label -> String? in
            let values = samples[i].sorted()
            guard !values.isEmpty else { return nil }
            func percentile(_ p: Int) -> String {
                String(format: "%.2f", values[(p * values.count + 99)/100 - 1])
            }
            return "\(label) · \(values.count) 次 · P50 \(percentile(50)) / P95 \(percentile(95)) ms"
        }
        if let slowest = draws.max(by: { $0.total < $1.total }) {
            func ms(_ duration: Double) -> String { String(format: "%.2f ms", duration) }
            let panel = slowest.creation.map { "建窗 " + ms($0) } ?? "复用空面板"
            lines.append("最慢唤起 \(ms(slowest.total)) · 触发前 \(ms(slowest.hold)) · \(panel) · 显示调用 \(ms(slowest.order))")
        }
        return lines.joined(separator: "\n")
    }
}
