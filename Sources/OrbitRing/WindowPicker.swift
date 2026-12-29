import SwiftUI
import ApplicationServices

struct WindowPicker: View {
    @Binding var action: RingAction
    @State private var trusted = false

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                fieldTitle("窗口布局")
                Spacer()
                if trusted {
                    Text("辅助功能已授权").font(.caption).foregroundStyle(Color.secondaryInk)
                } else {
                    Button("开启辅助功能…") { SelectionReader.requestPermission() }
                        .buttonStyle(.link).font(.system(size: 12))
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                ForEach(WindowPlacement.allCases.filter { !$0.isThird }) { placement in
                    button(placement)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4)) {
                ForEach(WindowPlacement.allCases.filter(\.isThird)) { placement in button(placement) }
            }
            if action.placement == .maximize {
                Toggle("再次划选还原", isOn: Binding(get: { action.togglesMaximize == true }, set: {
                    action.togglesMaximize = $0 ? true : nil
                })).controlSize(.small)
            } else if action.placement == .toggleTopmost {
                Text("支持主窗口和菜单中提供置顶命令的应用。").font(.caption).foregroundStyle(Color.secondaryInk)
            }
        }
        .onAppear { trusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    private func button(_ placement: WindowPlacement) -> some View {
        let chosen = action.placement == placement
        return Button { action.placement = placement } label: {
            HStack(spacing: placement.isThird ? 3 : 6) {
                if placement.changesDisplay || placement.changesState || placement == .restore {
                    Image(systemName: placement.symbol).frame(width: 20)
                } else {
                    WindowDiagram(placement: placement, selected: chosen)
                        .frame(width: placement.isThird ? 16 : 22, height: 16)
                }
                Text(placement.title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(chosen ? Color.accent : Color.ink)
            .frame(maxWidth: .infinity).frame(height: 28)
            .background(chosen ? Color.accent.opacity(0.10) : Color.faint, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if chosen { RoundedRectangle(cornerRadius: 8).stroke(Color.accent, lineWidth: 1.3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(placement.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(placement == .restore ? "还原该窗口第一次调整前的位置和大小" : placement.title)
    }
}

private struct WindowDiagram: View {
    let placement: WindowPlacement
    let selected: Bool

    var body: some View {
        GeometryReader { bounds in
            let area = CGRect(origin: .zero, size: bounds.size)
            let sample = area.insetBy(dx: 4, dy: 3)
            let target = WindowDesktop.tile(placement, window: sample, in: area).insetBy(dx: 1.5, dy: 1.5)
            let color = selected ? Color.accent : Color.secondaryInk
            RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.72), lineWidth: 1)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color.opacity(selected ? 0.95 : 0.74))
                .frame(width: target.width, height: target.height)
                .position(x: target.midX, y: target.midY)
        }
    }
}
