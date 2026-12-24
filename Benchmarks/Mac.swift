// Build the same driver against the baseline and the candidate, without a global event tap.
import AppKit
import SwiftUI

private func memoryMiB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(status == KERN_SUCCESS)
    return Double(info.phys_footprint) / 1048576
}

private struct Sample {
    let time: Double
    let point: CGPoint
}

@inline(never)
private func replay(_ trace: [Sample], _ wheel: inout WheelGesture, passes: Int) -> UInt32 {
    var sum: UInt32 = 0
    for _ in 0..<passes {
        for sample in trace {
            wheel.track(sample.point, time: sample.time)
            let a = wheel.aim
            let state = ((a.root ?? -1) + 1) * 100 + ((a.branch ?? -1) + 1) * 10 + ((a.leaf ?? -1) + 1)
            sum = sum &* 31 &+ UInt32(state)
        }
    }
    return sum
}

@main @MainActor
private final class Bench: NSObject, NSApplicationDelegate {
    let model = AppModel(config: Configuration(), persists: false)

    static func main() {
        let app = NSApplication.shared, delegate = Bench()
        app.delegate = delegate
        app.setActivationPolicy(.prohibited)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await run() }
    }

    func run() async {
        let lines = try! String(contentsOfFile: "Benchmarks/trace.csv", encoding: .utf8).split(separator: "\n")
        let trace = lines.dropFirst().map { row -> Sample in
            let v = row.split(separator: ",").map { Double($0)! }
            return Sample(time: v[0]/1000, point: CGPoint(x: 700+v[1], y: 500-v[2]))
        }
        var items = RingAction.defaults
        items[0] = RingAction(kind: .group)
        var wheel = WheelGesture(items: items, size: 320, origin: CGPoint(x: 700,y: 500),
                                 frame: CGRect(x: 0,y: 0,width: 1400,height: 1000), preview: false)
        let rect = NSRect(x: -12000, y: 0, width: StudioView.width, height: StudioView.height)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: StudioView(model: model))
        window.orderBack(nil)
        try? await Task.sleep(nanoseconds: 800_000_000)
        let shown = memoryMiB()
        window.close()
        window.contentView = nil
        let digest = replay(trace, &wheel, passes: 1)
        _ = replay(trace, &wheel, passes: 200)
        try? await Task.sleep(nanoseconds: 700_000_000)
        let start = ProcessInfo.processInfo.systemUptime, cpu = clock()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let idle = Double(clock() - cpu) * 1000 / Double(CLOCKS_PER_SEC) / (ProcessInfo.processInfo.systemUptime - start)
        let memory = memoryMiB()
        let active = clock()
        var times = [Double](), checksum: UInt32 = 0
        for _ in 0..<31 {
            let begin = DispatchTime.now().uptimeNanoseconds
            checksum &+= replay(trace, &wheel, passes: 2000)
            let ns = DispatchTime.now().uptimeNanoseconds - begin
            times.append(Double(ns) / Double(trace.count * 2000))
        }
        let work = Double(clock()-active)*1000 / Double(CLOCKS_PER_SEC) * 1e6 / Double(trace.count*2000*31)
        times.sort()
        print("trace=\(trace.count) digest=\(digest) checksum=\(checksum) p50_ns=\(times[15]) p95_ns=\(times[29]) cpu_ms_per_M=\(work) open_MiB=\(shown) idle_MiB=\(memory) idle_cpu_ms_s=\(idle)")
        exit(0)
    }
}
