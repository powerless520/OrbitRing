import SwiftUI

/// Only shown automatically on a fresh install. Practice uses the normal, non-executing preview.
struct FirstPractice: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                OrbitMark().frame(width: 26, height: 26)
                Text("OrbitRing").font(.system(size: 19, weight: .bold, design: .rounded))
                Spacer()
                Button("跳过，进入编辑器") { model.showsAccess = false }
                    .buttonStyle(.plain).foregroundStyle(Color.secondaryInk)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.leading, 91).padding(.trailing, 32).frame(height: 66)
            Color.line.frame(height: 1)
            HStack(spacing: 0) {
                ZStack {
                    WheelBackdrop(theme: .classic)
                    RingView(config: model.config, items: model.items, size: 374,
                             active: model.items.firstIndex { $0.primaryAction?.target == "~" }, mode: .editor)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white).shadow(color: Color.ink.opacity(0.45), radius: 2, y: 1)
                        .offset(x: -70, y: 92).accessibilityHidden(true)
                    VStack {
                        Spacer()
                        Label("左下方的紫色区域就是「文件」", systemImage: "arrow.down.left")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.secondaryInk)
                            .padding(.bottom, 42)
                    }
                }
                Color.line.frame(width: 1)
                VStack(alignment: .leading, spacing: 0) {
                    Label("新手练习", systemImage: "cursorarrow.motionlines")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accent)
                    Text("试着选中「文件」").font(.system(size: 29, weight: .bold)).padding(.top, 14)
                    Text("不用授权，也不会真的打开文件夹。")
                        .font(.system(size: 14)).foregroundStyle(Color.secondaryInk).padding(.top, 9)
                    VStack(alignment: .leading, spacing: 18) {
                        step(1, "按住 ⌥ Option 键，等轮盘出现")
                        step(2, "往左下方移动鼠标，指向「文件」")
                        step(3, "松开按键，完成练习")
                    }
                    .padding(.vertical, 34)
                    Button { model.preview() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "cursorarrow.click")
                            Text("用鼠标点击练习")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudioButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    Button("跳过练习，直接设置快捷键") { model.guideStep = .enable }
                        .buttonStyle(.plain).foregroundStyle(Color.secondaryInk)
                        .frame(maxWidth: .infinity).padding(.top, 18)
                }
                .frame(width: 309).padding(.horizontal, 57)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white)
    }

    private func step(_ number: Int, _ title: String) -> some View {
        HStack(spacing: 12) {
            Text(String(number)).font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.accent).frame(width: 25, height: 25)
                .background(Color.accent.opacity(0.09), in: Circle())
            Text(title).font(.system(size: 14, weight: .medium))
        }
    }
}

struct AccessHelp: View {
    @ObservedObject var model: AppModel
    @State private var expanded = false
    @State private var checked = false

    private var reconnecting: Bool { model.access == .reconnecting }
    private var accessibility: Bool { model.access == .needsAccessibility }
    private var mouse: Bool { model.config.trigger.button != nil }
    private var title: String {
        if reconnecting { return "重新连接轮盘" }
        if accessibility { return "再开启「辅助功能」" }
        return mouse ? "用鼠标唤出轮盘" : "在其他应用里使用轮盘"
    }
    private var explanation: String {
        if reconnecting { return "权限已开启，但轮盘还没连上。请先试试重新连接。" }
        if accessibility { return "输入监控已开启。再允许 OrbitRing 使用辅助功能，就能避免同时触发鼠标原来的点击操作。" }
        if mouse { return "先开启输入监控，让 OrbitRing 识别\(model.config.trigger.title)。之后可能还需要开启辅助功能。" }
        return "开启输入监控后，按住 \(model.config.trigger.title) 就能唤出轮盘。OrbitRing 不会记录或上传你输入的文字。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                OrbitMark().frame(width: 26, height: 26)
                Text(title).font(.system(size: 19, weight: .bold))
                Spacer()
                Button { model.showsAccess = false } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.secondaryInk)
                        .frame(width: 26, height: 26).background(Color.faint, in: Circle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                .accessibilityLabel("关闭提示").help("关闭提示（Esc）")
            }
            if case .selected(let name) = model.guideStep {
                Label("已选中「\(name)」 · 练习中未执行动作", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color(hex: 0x127657)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
            Text(explanation).font(.system(size: 14)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            if !reconnecting {
                HStack(spacing: 11) {
                    Image(systemName: "switch.2").font(.system(size: 21, weight: .medium))
                        .foregroundStyle(Color.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("在系统设置中打开 OrbitRing 旁的开关").fontWeight(.semibold)
                        Text("回来后会自动检测。若系统提示重新打开，请确认。")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryInk).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.faint, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Button {
                    model.preview()
                } label: {
                    Text(model.guideStep == .enable ? "先试用轮盘" : "再练一次")
                }.buttonStyle(.plain).foregroundStyle(Color.accent)
                Spacer()
                Button(model.access.helpButton) {
                    if reconnecting { expanded = true }
                    model.requestAccess()
                }.buttonStyle(StudioButton(primary: true))
            }
            Color.line.frame(height: 1)
            if expanded { troubleshooting }
            HStack {
                Button { expanded.toggle(); checked = false } label: {
                    HStack(spacing: 6) {
                        Text(reconnecting ? "还是连不上？" : "开关已打开，仍然没反应？")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                    }
                }
                Spacer()
                Button("退出 OrbitRing") { NSApp.terminate(nil) }.help("退出应用并停止监听（⌘Q）")
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.secondaryInk)
        }
        .padding(25).frame(width: 456).foregroundStyle(Color.ink)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.white)
                .shadow(color: .black.opacity(0.17), radius: 24, y: 10)
        }
        .contentShape(Rectangle())
        .onChange(of: model.access) { _, _ in expanded = false; checked = false }
    }

    private var troubleshooting: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !reconnecting {
                HStack {
                    Text(checked ? "还没检测到权限" : "已授权？先重新检测一次。")
                    Spacer()
                    Button("重新检测") {
                        checked = true
                        model.checkAccessOnReturn()
                    }.buttonStyle(.link)
                }
            }
            Text(reconnecting ? "退出后重新打开下方应用。若仍未恢复，请确认系统权限。" :
                 "先退出再重新打开。若仍未生效，请在权限列表里移除旧条目，用「+」添加下面这份应用并开启权限。")
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Button {
                model.showsAccess = false
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            } label: {
                Label(Bundle.main.bundleURL.path, systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.accent)
            }.buttonStyle(.plain).help("在访达中显示当前运行的 OrbitRing.app")
        }.foregroundStyle(Color.secondaryInk)
    }
}
