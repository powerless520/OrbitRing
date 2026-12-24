import SwiftUI

struct UndoImportButton: View {
    @ObservedObject var model: AppModel
    @State private var pending: AppModel.RecentImport?
    @State private var problem: String?

    var body: some View {
        Group {
            if let recent = model.recentImport {
                Button("撤销上次导入") { pending = recent }.buttonStyle(.link)
                    .help("移除「\(recent.name)」的导入副本")
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
        }
        .alert("撤销上次导入？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { item in
            Button("取消", role: .cancel) {}
            Button("撤销", role: .destructive) {
                do { try model.undoImport(item); problem = nil }
                catch { problem = error.localizedDescription }
            }
        } message: { item in
            Text("将移除刚导入的「\(item.name)」，保留导入前的配置。")
        }
    }
}
