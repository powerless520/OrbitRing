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
    var enabled = false { didSet { armed = nil; showing = nil; released = nil } }
    private var armed: Double?, showing: Double?, released: Double?
    private var samples = [[Double]](repeating: [], count: 3)
    private var now: Double { ProcessInfo.processInfo.systemUptime * 1000 }
    func arm() { if enabled { armed = now; showing = nil; released = nil } }
    func trigger(direct: Bool) {
        guard enabled, let start = armed else { return }
        let time = now
        armed = nil
        add(0, time - start)
        if direct { released = time } else { showing = time }
    }
    func updated() {
        guard enabled, let start = showing else { return }
        showing = nil
        add(1, now - start)
    }
    func release() { if enabled { released = now } }
    func dispatch() {
        guard enabled, let start = released else { return }
        released = nil
        add(2, now - start)
    }
    func clear() {
        armed = nil; showing = nil; released = nil
        samples = [[Double]](repeating: [], count: 3)
    }
    func add(_ stage: Int, _ ms: Double) {
        guard enabled, ms >= 0, ms.isFinite else { return }
        if samples[stage].count >= 256 { samples[stage].removeFirst() }
        samples[stage].append(ms)
    }
    var summary: String {
        ["按下至触发", "触发至首次窗口更新", "松键至动作回调"].enumerated().compactMap { i, label in
            let values = samples[i].sorted()
            guard !values.isEmpty else { return nil }
            func percentile(_ p: Int) -> String {
                String(format: "%.2f", values[(p * values.count + 99)/100 - 1])
            }
            return "\(label) · \(values.count) 次 · P50 \(percentile(50)) / P95 \(percentile(95)) ms"
        }.joined(separator: "\n")
    }
}
