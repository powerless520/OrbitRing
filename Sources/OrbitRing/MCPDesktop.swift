import SwiftUI

struct ApprovedImport {
    let id = UUID().uuidString
    let draft: PortableImport
    let before: Configuration
    let expires = Date().addingTimeInterval(300)

    func permits(id: String, current: Configuration, now: Date = Date()) -> Bool {
        self.id == id && now < expires && current == before
    }
}

@MainActor
final class MCPDesktop: ObservableObject {
    private static let enabledKey = "orbit.mcp.enabled"
    private static let summariesKey = "orbit.mcp.summaries"
    private weak var model: AppModel?
    private var present: (() -> Bool)?
    typealias Listen = (@escaping MCPTransport.Handler) throws -> () -> Void
    private let defaults: UserDefaults
    private let listen: Listen
    private var listener: (() -> Void)?
    private var waiting: ((MCPReply) -> Void)?
    private var review: ApprovedImport?
    @Published private(set) var approved: ApprovedImport?
    @Published private(set) var enabled = false
    @Published private(set) var sharing = false
    @Published private(set) var status = ""

    init(defaults: UserDefaults = .standard, listen: @escaping Listen = MCPTransport.listen) {
        self.defaults = defaults
        self.listen = listen
    }

    func start(model: AppModel, present: @escaping () -> Bool) {
        self.model = model
        self.present = present
        if defaults.bool(forKey: Self.enabledKey) {
            setEnabled(true)
            sharing = enabled && defaults.bool(forKey: Self.summariesKey)
        }
    }

    func setEnabled(_ on: Bool) {
        if on && listener == nil {
            do {
                listener = try listen { [weak self] request, reply in
                    guard let self, self.enabled else { reply(.error("本机 MCP 已关闭。")); return }
                    self.receive(request, reply: reply)
                }
                enabled = true
                status = "已开启，仅允许本机当前用户访问。"
            } catch { status = "无法启动本机 MCP，请检查是否已运行其他副本。" }
        } else if !on {
            setSharing(false)
            stop()
            status = "已关闭。"
        }
        defaults.set(enabled, forKey: Self.enabledKey)
    }

    func setSharing(_ on: Bool) {
        sharing = enabled && on
        defaults.set(sharing, forKey: Self.summariesKey)
    }

    func stop() {
        listener?()
        listener = nil
        enabled = false
        approved = nil
        cancelReview()
    }

    func revoke() {
        approved = nil
        status = "已撤销草稿批准。"
    }

    func configurationChanged() {
        if approved != nil || waiting != nil {
            approved = nil
            cancelReview()
            status = "设置已改变，请重新预览。"
        }
    }

    func copyConfig() {
        guard let path = Bundle.main.executableURL?.path else { return }
        let server: [String: Any] = ["command": path, "args": ["--mcp"]]
        guard let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["orbitring": server]],
                                                      options: [.prettyPrinted, .withoutEscapingSlashes]) else { return }
        NSPasteboard.general.clearContents()
        status = NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
            ? "已复制 MCP 配置，请保持 OrbitRing 运行。" : "无法写入剪贴板。"
    }

    private static func capabilities() throws -> MCPReply {
        let example = SceneRecipe(name: "学习", steps: [.init(kind: .folder, value: "~/Documents")], text: "")
        let scene: [String: Any] = [
            "format": "OrbitRingScene", "version": 1, "maxBytes": PluginManifest.limit,
            "maxName": 32, "maxText": 4000, "steps": "1-8", "waitMs": "1-3000, total <= 5000, never last",
            "actions": PluginManifest.Step.Kind.portable.map(\.rawValue), "website": "HTTPS",
            "application": "local slot [a-z][a-z0-9_-]{0,31}",
            "example": String(decoding: try example.encoded(), as: UTF8.self)
        ]
        let wheel: [String: Any] = [
            "format": "OrbitRing", "version": 7, "portable": true, "maxName": 24, "sectors": "3-8", "layers": 2,
            "actions": ["browser", "website", "folder", "terminal", "captureClipboard", "screenshot", "trash",
                        "group", "window", "unassigned"],
            "example": String(decoding: try ProfileArchive.encode(.original(), crossPlatform: true), as: UTF8.self)
        ]
        return try .json(["platform": "macOS", "version": MCPServer.version, "maxBytes": ProfileArchive.limit,
                          "maxLinkLength": PortableImport.linkLimit,
                          "scene": scene, "wheel": wheel, "folders": ["~", "~/Desktop", "~/Documents", "~/Downloads"],
                          "policy": "Copy only. No execution or imported permissions."] as [String: Any])
    }

    private func receive(_ request: MCPRequest, reply: @escaping (MCPReply) -> Void) {
        guard enabled, let model, request.valid else { reply(.error("本机 MCP 未开启或参数无效。")); return }
        do {
            switch request.tool {
            case .capabilities: reply(try Self.capabilities())
            case .scenes:
                guard sharing else { reply(.error("尚未授权读取场景摘要。")); return }
                reply(try .json(model.config.scenes.map { scene -> [String: Any] in
                    ["name": scene.recipe.name, "steps": scene.recipe.steps.count,
                     "unbound": scene.recipe.slots.filter { scene.bindings[$0] == nil }.count]
                }))
            case .preview:
                let draft = try PortableImport.preview(request.value, config: model.config)
                guard waiting == nil, model.canReceiveAgent, present?() == true else {
                    reply(.error("请先完成当前操作，再重新预览。"))
                    return
                }
                approved = nil
                let proposal = ApprovedImport(draft: draft, before: model.config)
                review = proposal
                waiting = reply
                model.agentReview = draft
                DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, id = proposal.id] in
                    guard self?.review?.id == id else { return }
                    self?.cancelReview()
                }
            case .apply:
                guard let approved, approved.permits(id: request.value, current: model.config) else {
                    reply(.error("草稿未批准、已失效或设置已改变，请重新预览。"))
                    return
                }
                guard model.canReceiveAgent else { reply(.error("请先完成当前操作。")); return }
                self.approved = nil
                try model.importCopy(approved.draft)
                status = "已保存副本，未执行任何动作。"
                reply(.success(status))
            }
        } catch { reply(.error(error.localizedDescription)) }
    }

    func approve() {
        guard enabled, let model, let review, review.before == model.config, review.expires > Date() else {
            cancelReview()
            return
        }
        let ticket = ApprovedImport(draft: review.draft, before: review.before)
        approved = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self, id = ticket.id] in
            guard let self, self.approved?.id == id else { return }
            self.approved = nil
            self.status = "批准已过期，请重新预览。"
        }
        model.agentReview = nil
    }

    func reviewDismissed() {
        guard let reply = waiting else { return }
        waiting = nil
        review = nil
        guard let approved else { reply(.error("用户取消了预览，未保存。")); return }
        let summary: String
        switch approved.draft {
        case .scene(let scene): summary = "新增场景 · \(scene.recipe.steps.count) 步 · 待绑定 \(scene.recipe.slots.count) 项"
        case .wheel(let wheel): summary = "新增轮盘 · \(wheel.actions.count) 个主分区 · 待配置 \(wheel.pending.count) 项"
        }
        status = "已批准，等待 Agent 在 5 分钟内保存。"
        let result: [String: Any] = ["draft_id": approved.id, "expires_in": 300, "summary": summary]
        reply((try? MCPReply.json(result)) ?? .error("无法返回草稿。"))
    }

    func cancelReview() {
        guard waiting != nil else { return }
        approved = nil
        model?.agentReview = nil
        reviewDismissed()
    }

}

struct MCPPreferences: View {
    @ObservedObject var agent: MCPDesktop

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle("本机 MCP", isOn: Binding(get: { agent.enabled }, set: agent.setEnabled))
            Text("开启后，本机同一用户的客户端可申请导入。仅在桌面批准后才能保存副本。")
                .font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            if agent.enabled {
                Toggle("允许读取场景名称、步数及待绑定数", isOn: Binding(get: { agent.sharing }, set: agent.setSharing))
                HStack {
                    Button("复制 MCP 配置", action: agent.copyConfig)
                    if agent.approved != nil { Button("撤销批准", action: agent.revoke) }
                }.buttonStyle(.link)
            }
            if !agent.status.isEmpty {
                Text(agent.status).font(.caption).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
            }
        }.toggleStyle(.switch).controlSize(.small)
    }
}
