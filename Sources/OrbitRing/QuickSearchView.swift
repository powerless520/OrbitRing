import SwiftUI
import Combine

struct QuickSearchView: View {
    @State var index: SearchIndex
    @ObservedObject var history: ClipboardHistory
    let arrows: AnyPublisher<Int, Never>
    let choose: (SearchItem) -> Void
    let dismiss: () -> Void
    @StateObject private var files = SearchFiles()
    @State private var indexing = true
    @State private var query = ""
    @State var scope: SearchScope = .all
    @State private var selected: String?
    @FocusState private var focused: Bool

    private var results: [SearchItem] {
        let source: [SearchItem]
        switch scope {
        case .clips: source = history.enabled ? history.buffer.items.map(SearchItem.clip) : []
        case .files: source = files.input == query ? files.matches : []
        default: return index.results(query: query, scope: scope)
        }
        return SearchItem.results(source, query: query, scope: scope)
    }

    private var emptyMessage: String {
        if scope == .clips {
            if !history.enabled { return "剪贴板历史未开启，可在「效率工具」中开启。" }
            if let reason = history.restriction { return reason }
            if history.buffer.items.isEmpty { return "还没有剪贴板记录" }
        }
        if scope == .files {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return scope.hint }
            if !files.status.isEmpty { return files.status }
        }
        if (scope == .apps || scope == .all) && indexing { return "正在加载应用…" }
        return "没有匹配结果，试试其他关键词"
    }

    private func refresh() {
        selected = nil
        files.update(scope == .files ? query : "")
    }

    private func changeScope(_ next: SearchScope) {
        if next == .clips || scope == .clips { query = "" }
        scope = next
        focused = true
    }

    var body: some View {
        let rows = results
        let current = rows.first(where: { $0.id == selected }) ?? rows.first
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "magnifyingglass").font(.system(size: 21, weight: .medium)).foregroundStyle(Color.accent)
                TextField(scope.hint, text: $query)
                    .font(.system(size: 19)).textFieldStyle(.plain).focused($focused)
                    .onSubmit {
                        // AppKit may retain the submit closure while only the highlighted row changes.
                        // Resolve the live selection again, including changes to clipboard entries.
                        let available = results
                        if let selected {
                            if let row = available.first(where: { $0.id == selected }) { choose(row) }
                        } else if let first = available.first {
                            choose(first)
                        }
                    }
                if !query.isEmpty {
                    Button { query = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
                Button("Esc", action: dismiss).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryInk)
                    .padding(.horizontal, 7).padding(.vertical, 4).background(Color.line, in: RoundedRectangle(cornerRadius: 5))
            }.padding(.horizontal, 22).frame(height: 66)
            HStack(spacing: 5) {
                ForEach(Array(SearchScope.allCases.enumerated()), id: \.element) { index, tab in
                    Button { changeScope(tab) } label: {
                        Text(tab.title).fontWeight(.medium).padding(.horizontal, 12).frame(height: 28)
                            .foregroundStyle(tab == scope ? Color.accent : Color.secondaryInk)
                            .background(tab == scope ? Color.accent.opacity(0.10) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(tab == scope ? .isSelected : [])
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                        .help("\(tab.title) · ⌘\(index + 1)")
                }
                Spacer()
            }.padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            if rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: scope == .clips ? "list.clipboard" : "magnifyingglass").font(.title)
                    Text(emptyMessage)
                }.foregroundStyle(Color.secondaryInk).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(rows) { row in
                                resultRow(row, highlighted: row.id == current?.id).id(row.id)
                            }
                        }.padding(10)
                    }
                    .onChange(of: current?.id) { _, id in if let id { reader.scrollTo(id) } }
                }
            }
            Divider()
            HStack {
                Text(scope == .clips ? "仅本次会话" : "OrbitRing  ·  超级搜索")
                Spacer()
                Text("⌘1–6  分类      ↑ ↓  选择      ↩  " + (scope == .clips ? "复制" : "执行"))
            }.font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                .padding(.horizontal, 20).frame(height: 38).background(Color(hex: 0xf8f8fc))
        }
        .background(.white).clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
        .foregroundStyle(Color.ink).font(.system(size: 13)).tint(Color.accent)
        .environment(\.colorScheme, .light)
        .onAppear { focused = true }
        .task {
            guard indexing else { return }
            let work = Task.detached(priority: .userInitiated) { SearchItem.applications() }
            let apps = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard !Task.isCancelled else { return }
            index = SearchIndex(index.items + apps)
            indexing = false
        }
        .onChange(of: query) { _, _ in refresh() }
        .onChange(of: scope) { _, _ in refresh() }
        .onChange(of: rows.map(\.id)) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
        }
        .onReceive(arrows) { delta in
            guard !rows.isEmpty else { return }
            let index = rows.firstIndex(where: { $0.id == current?.id }) ?? 0
            selected = rows[(index + delta + rows.count) % rows.count].id
        }
        .onDisappear { files.stop() }
    }

    private func resultRow(_ row: SearchItem, highlighted: Bool) -> some View {
        Button { choose(row) } label: {
            HStack(spacing: 12) {
                Image(systemName: row.icon).font(.system(size: 16, weight: .medium))
                    .frame(width: 32, height: 32).foregroundStyle(Color.accent)
                    .background(Color.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(row.detail).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if highlighted { Image(systemName: "return").foregroundStyle(Color.accent) }
            }.padding(.horizontal, 12).frame(height: 51)
                .background(highlighted ? Color.accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}
