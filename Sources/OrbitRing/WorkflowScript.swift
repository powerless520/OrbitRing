import AppKit
import Darwin

struct WorkflowFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Freeze the exact bytes reviewed by the user. A changed file is never reopened for execution.
struct WorkflowScript {
    let source: String
    let directory: URL
    let origin: String

    init(_ step: PluginManifest.Step, directory: URL) throws {
        guard FileManager.default.isExecutableFile(atPath: "/bin/zsh") else { throw WorkflowFailure("找不到 /bin/zsh。") }
        self.directory = directory
        if step.kind == .scriptFile {
            origin = step.value
            let url = URL(fileURLWithPath: origin)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, (info.fileSize ?? 0) <= 16384 else { throw PluginManifest.Issue.script }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: 16385), let text = String(data: data, encoding: .utf8)
            else { throw PluginManifest.Issue.script }
            source = text
        } else {
            origin = "内联脚本"
            source = step.value
        }
        _ = try PluginManifest.Step(kind: .script, value: source).validate(local: true)
    }

    @MainActor static func confirm(_ scripts: [Int: WorkflowScript]) throws {
        guard !scripts.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "确认本次脚本执行"
        alert.informativeText = "脚本拥有当前用户的文件与网络权限。请核对全部内容。取消不会运行任何步骤。"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 510, height: 286))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.string = scripts.keys.sorted().compactMap { index -> String? in
            guard let script = scripts[index] else { return nil }
            return "第 \(index + 1) 步 · /bin/zsh -f · 30 秒\n\(script.origin)\n工作目录 \(script.directory.path)\n\n\(script.source)"
        }.joined(separator: "\n\n──────────────────────────\n\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "确认本次运行")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { throw CancellationError() }
    }

    func run() async throws -> String {
        try Task.checkCancellation()
        // Unlink a private file immediately and feed its descriptor to zsh. No script text in argv.
        var name = Array((NSTemporaryDirectory() + "orbitring.XXXXXX").utf8CString)
        let descriptor = mkstemp(&name)
        guard descriptor >= 0 else { throw WorkflowFailure("无法准备脚本。") }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        guard unlink(name) == 0 else { throw WorkflowFailure("无法准备脚本。") }
        try input.write(contentsOf: Data(source.utf8))
        try input.seek(toOffset: 0)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-s"]
        process.currentDirectoryURL = directory
        process.standardInput = input
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let reader = pipe.fileHandleForReading
        defer { try? reader.close() }
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw WorkflowFailure("无法读取脚本输出。") }
        var output = Data()
        var clipped = false
        var buffer = [UInt8](repeating: 0, count: 4096)
        func drain() {
            for _ in 0..<64 {
                let count = Darwin.read(fd, &buffer, 4096)
                if count <= 0 { break }
                let take = min(8192 - output.count, count)
                output.append(contentsOf: buffer.prefix(take))
                if take < count { clipped = true }
            }
        }
        let started = ProcessInfo.processInfo.systemUptime
        try process.run()
        let pid = process.processIdentifier
        while process.isRunning {
            drain()
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime - started >= 30 {
                if process.isRunning {
                    let target = getpgid(pid) == pid ? -pid : pid
                    if kill(target, SIGKILL) != 0 && errno != ESRCH {
                        throw WorkflowFailure("无法确认脚本已停止，请检查活动监视器。")
                    }
                }
                try Task.checkCancellation()
                throw WorkflowFailure("脚本超过 30 秒，已请求停止。")
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        drain()
        try Task.checkCancellation()
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        let report = "退出码 \(process.terminationStatus) · \(elapsed) 毫秒\n" +
            String(decoding: output, as: UTF8.self) + (clipped ? "\n…输出已截断" : "")
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw WorkflowFailure(report) }
        return report
    }
}
