import SwiftUI

extension PluginManifest.Step {
    mutating func configure(_ change: (inout LocalStep) -> Void) {
        var next = rule ?? LocalStep()
        change(&next)
        rule = next
    }

    func duplicateStep() -> Self {
        var copy = self
        copy.rule?.id = UUID()
        return copy
    }
}

struct AutomationGraph: View {
    typealias Step = PluginManifest.Step
    @State var steps: [Step]
    let apply: ([Step]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var issue = ""

    private func field<T>(_ i: Int, _ key: WritableKeyPath<LocalStep, T>) -> Binding<T> {
        Binding(get: { (steps[i].rule ?? LocalStep())[keyPath: key] },
                set: { value in steps[i].configure { $0[keyPath: key] = value } })
    }

    private func source(_ i: Int) -> Int {
        guard let id = steps[i].rule?.parent else { return -1 }
        return steps.indices.first(where: { $0 < i && steps[$0].rule?.id == id }) ?? -2
    }

    private func connect(_ i: Int, to parent: Int) {
        if parent >= 0 { steps[parent].configure { _ in } }
        let id = parent >= 0 ? steps[parent].rule?.id : nil
        steps[i].configure { rule in
            rule.parent = id
            rule.condition = id == nil ? 0 : 1
            rule.pass = false
            rule.match = ""
        }
    }

    private func row(_ i: Int) -> some View {
        let parent = source(i)
        let step = steps[i]
        let condition = step.rule?.condition ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(i+1)   \(step.title)").fontWeight(.semibold)
                Spacer()
                if step.kind != .wait {
                    Picker("失败处理", selection: field(i, \.failure)) {
                        ForEach(LocalStep.policies.indices, id: \.self) { n in Text(LocalStep.policies[n]).tag(n) }
                    }.labelsHidden().frame(width: 140)
                    if step.rule?.failure == 3 {
                        Stepper("\(step.rule?.retries ?? 1) 次", value: field(i, \.retries), in: 1...5)
                    }
                }
                Toggle("停用", isOn: field(i, \.disabled))
            }
            if i > 0 && step.kind != .wait {
                HStack {
                    Picker("上游", selection: Binding(get: { source(i) }, set: { connect(i, to: $0) })) {
                        Text("无条件").tag(-1)
                        if parent == -2 { Text("需要重新连接").tag(-2) }
                        ForEach(0..<i, id: \.self) { n in
                            if steps[n].kind != .wait { Text("第 \(n+1) 步 → \(i+1)").tag(n) }
                        }
                    }.frame(width: 193)
                    if parent >= 0 {
                        Picker("条件", selection: field(i, \.condition)) {
                            ForEach(0..<(steps[parent].isScript ? 6 : 3), id: \.self) { n in
                                Text(LocalStep.conditions[n]).tag(n)
                            }
                        }.labelsHidden().frame(width: 108)
                        if condition == 3 || condition == 4 { TextField("匹配内容", text: field(i, \.match)) }
                        if step.isScript && steps[parent].isScript { Toggle("传递输出", isOn: field(i, \.pass)) }
                    }
                }
            }
        }.padding(12).background(parent >= 0 ? Color.accent.opacity(0.1) : Color.faint, in: RoundedRectangle(cornerRadius: 9))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("流程图与失败处理").font(.title2.bold())
            Text("选择更早的步骤作为上游。失败分支需要上游允许继续。下游脚本用 ORBIT_INPUT 读取输出。重试可能重复产生修改。")
            ScrollView { VStack { ForEach(steps.indices, id: \.self) { i in row(i) } } }
            HStack {
                Text(issue).foregroundStyle(.red)
                Spacer()
                Button("取消") { dismiss() }
                Button("应用流程") {
                    let parents = Set(steps.compactMap { $0.rule?.parent })
                    for i in steps.indices {
                        guard let rule = steps[i].rule else { continue }
                        if !parents.contains(rule.id), rule.parent == nil, !rule.disabled, rule.failure == 0,
                           rule.setup == nil { steps[i].rule = nil }
                    }
                    do { try LocalStep.validate(steps); apply(steps); dismiss() }
                    catch { issue = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: true))
            }
        }.padding(20).frame(width: 730, height: 530)
    }
}
