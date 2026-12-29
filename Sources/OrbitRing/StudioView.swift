import SwiftUI

struct StudioView: View {
    @ObservedObject var model: AppModel
    static let width: CGFloat = 980
    static let height: CGFloat = 650

    // Preserve the editor's fixed control and drag coordinates. On tall half-screens
    // give both columns the full height instead of letterboxing a 980 x 650 view.
    static func fit(_ size: CGSize) -> (canvas: CGSize, scale: CGFloat) {
        let scale = max(0.01, min(1, size.width / width, size.height / height))
        return (CGSize(width: max(width, size.width / scale),
                       height: max(height, size.height / scale)), scale)
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = Self.fit(proxy.size)
            workspace(scale: layout.scale)
                .frame(width: layout.canvas.width, height: layout.canvas.height)
                .scaleEffect(layout.scale, anchor: .topLeading)
        }
        .ignoresSafeArea()
    }

    private func workspace(scale: CGFloat) -> some View {
        VStack(spacing: 0) {
            header(scale: scale)
            Color.line.frame(height: 1)
            if model.page == .profiles {
                ProfilesView(model: model)
            } else if model.page == .scenes {
                SceneCenter(model: model, library: model.plugins)
            } else if model.page == .scripts {
                ScriptCenter(model: model)
            } else if model.page == .assistant {
                AssistantView(model: model)
            } else if model.page == .preferences {
                PreferencesEditor(model: model)
            } else if model.page == .tools {
                ToolboxView(store: model.tools)
            } else {
                HStack(spacing: 0) {
                    WheelCanvas(model: model)
                    Color.line.frame(width: 1)
                    Group {
                        if model.page == .wheel {
                            ActionEditor(model: model)
                        } else {
                            AppearanceEditor(model: model)
                        }
                    }
                    .padding(.horizontal, 25)
                    .padding(.vertical, 23)
                    .frame(width: 350)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .foregroundStyle(Color.ink)
        .font(.system(size: 13))
        .tint(Color.accent)
        // Keep the native window controls available while explaining permissions.
        .disabled(model.showsAccess)
        .accessibilityHidden(model.showsAccess)
        .overlay {
            if model.showsAccess {
                if model.guideStep == .practice {
                    FirstPractice(model: model)
                } else {
                    Color.ink.opacity(0.20)
                        .onTapGesture { model.showsAccess = false }
                        .accessibilityHidden(true)
                    AccessHelp(model: model)
                }
            }
        }
        .sheet(isPresented: $model.showsSounds) {
            SoundEditor(model: model)
        }
        .sheet(item: $model.sceneDraft, onDismiss: { model.pauseForLocalInput(false) }) { scene in
            SceneEditor(model: model, scene: scene)
                .onAppear { model.pauseForLocalInput(true) }
        }
        .sheet(item: $model.pendingImport, onDismiss: { model.pauseForLocalInput(false) }) { draft in
            Group {
                switch draft {
                case .wheel(let profile):
                    ImportReview(profile: profile) {
                        try model.importCopy(.wheel(profile))
                        model.pendingImport = nil
                    }
                case .scene(let scene):
                    SceneEditor(model: model, scene: scene, preview: true)
                }
            }.onAppear { model.pauseForLocalInput(true) }
        }
        .sheet(isPresented: $model.showsPlugins, onDismiss: { model.pauseForLocalInput(false) }) {
            PluginCenter(model: model, library: model.plugins)
                .onAppear { model.pauseForLocalInput(true) }
        }
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .environment(\.colorScheme, .light)
        .ignoresSafeArea()
    }

    private func header(scale: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 6) {
                if scale >= 0.9 {
                    OrbitMark()
                        .frame(width: 26, height: 26)
                    Text("Vekori · 维刻")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .lineLimit(1)
                }
                Spacer()
                AccessButton(model: model)
            }
            .padding(.leading, max(78, 74 / scale)).padding(.trailing, 24)
            HStack(spacing: 2) {
                tab(.wheel, "轮盘编辑", icon: "circle.grid.2x2")
                tab(.profiles, "轮盘方案", icon: "square.stack")
                tab(.scenes, "场景", icon: "play.rectangle")
                tab(.scripts, "脚本", icon: "terminal")
                tab(.tools, "效率工具", icon: "tray.2")
                tab(.appearance, "外观动效", icon: "paintpalette")
                tab(.preferences, "偏好设置", icon: "slider.horizontal.3")
            }
            .padding(4)
            .background(Color(hex: 0xf1f1f6), in: RoundedRectangle(cornerRadius: 11))
        }.frame(height: max(66, 38 / scale))
    }

    private func tab(_ page: Page, _ label: String, icon: String) -> some View {
        let chosen = page == model.page
        return Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            if page != .wheel && page != .scenes && page != .scripts && model.parent != nil { model.exitGroup() }
            model.page = page
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(label)
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(width: page == .scenes || page == .scripts ? 56 : 82, height: 30)
            .foregroundStyle(chosen ? Color.ink : Color.secondaryInk)
            .background {
                if chosen {
                    RoundedRectangle(cornerRadius: 8).fill(.white)
                        .shadow(color: Color.ink.opacity(0.12), radius: 2, y: 1)
                }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct OrbitMark: View {
    var body: some View {
        Image(nsImage: NSImage(named: "OrbitRingMark") ?? NSApp.applicationIconImage)
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }
}

private struct AccessButton: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let enable = model.access != .running
        Button {
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.setListening(enable)
        } label: {
            HStack(spacing: 7) {
                if model.access == .running || model.access == .paused {
                    Circle().fill(model.access == .running ? Color(hex: 0x16ad78) : Color.secondaryInk)
                        .frame(width: 7, height: 7)
                    Text(model.access == .running ? "监听中" : "已暂停")
                } else {
                    Image(systemName: model.config.trigger.button == nil ? "keyboard" : "computermouse")
                    Text(model.access == .reconnecting ? "重新连接" :
                         model.config.trigger.button == nil ? "启用全局快捷键" : "启用鼠标触发")
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(model.access == .running || model.access == .paused ? Color.secondaryInk : Color.accent)
            .padding(.horizontal, 12)
            .frame(height: 31)
            .background(model.access == .running || model.access == .paused ? Color.faint :
                            Color.accent.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .help(model.access == .running ? "暂停全局快捷键" : "启用全局快捷键")
    }
}

private struct WheelCanvas: View {
    @ObservedObject var model: AppModel
    @GestureState private var dragTarget: Int? = nil
    private var hint: Color {
        switch model.config.look.theme {
        case .glass: return Color.ink.opacity(0.82)
        case .neon, .graphite: return Color.white.opacity(0.84)
        case .classic: return Color.secondaryInk
        }
    }

    private func hit(_ point: CGPoint) -> Int? {
        let dx = point.x - 194, dy = point.y - 194
        guard hypot(dx, dy) <= 194 else { return nil }
        return RingGeometry.selection(dx: dx, dy: dy, size: 388, count: model.items.count)
    }

    private var editor: some View {
        RingView(config: model.config, items: model.items, size: 388, active: model.selected,
                 mode: .editor, dragTarget: dragTarget) { index in
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.selected = index
            model.audio.hover(index)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 6)
            .updating($dragTarget) { event, target, _ in
                if hit(event.startLocation) != nil { target = hit(event.location) }
            }
            .onEnded { event in
                if let from = hit(event.startLocation), let to = hit(event.location) { model.swap(from, to) }
            })
        .dropDestination(for: URL.self) { urls, point in
            guard urls.count == 1, let url = urls.first, let index = hit(point) else {
                model.showToast("请将一个应用或文件夹拖到分区上")
                return false
            }
            return model.proposeDrop(url, at: index)
        }
        .alert(item: $model.drop) { proposal in
            Alert(title: Text("替换「\(proposal.old.displayName)」？"),
                  message: Text("新动作将打开「\(proposal.new.displayName)」。" +
                                (proposal.old.kind == .group ? "原有二级分区会一起移除。" : "")),
                  primaryButton: .default(Text("替换")) { model.applyDrop(proposal) },
                  secondaryButton: .cancel(Text("取消")))
        }
        .help("拖动两个分区交换位置，也可以从访达拖入应用或文件夹。")
    }

    var body: some View {
        ZStack {
            WheelBackdrop(theme: model.config.look.theme)
            if model.page == .wheel {
                editor
            } else if model.page == .appearance {
                RingView(config: model.config, items: model.items, size: model.config.size,
                         active: model.selected, mode: .editor) { index in
                    model.selected = index
                    model.audio.hover(index)
                }
                .modifier(RingEntrance(look: model.config.look))
                .id(model.replayID)
            } else {
                RingView(config: model.config, items: model.items, size: model.config.size,
                         active: model.selected, mode: .editor) { index in
                    model.selected = index
                    model.page = .wheel
                }
            }
            VStack(spacing: 0) {
                HStack {
                    if model.page == .wheel {
                        Button {
                            if model.parent != nil { model.exitGroup() } else { model.page = .profiles }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: model.parent != nil ? "chevron.left" : "square.stack")
                                Text(model.parent?.displayName ?? model.editingProfile.name)
                                    .lineLimit(1).frame(maxWidth: 112)
                                    .fixedSize(horizontal: true, vertical: false)
                                if model.parent == nil { Image(systemName: "chevron.down").font(.caption) }
                            }
                        }.buttonStyle(StudioButton()).help(model.parent == nil ? "管理轮盘和应用规则" : "返回主轮盘")
                        Button { model.appendAction() } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "plus").fontWeight(.semibold)
                                Text("添加分区")
                                Text("\(model.items.count)/\(Configuration.capacity.upperBound)")
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(Color.secondaryInk)
                            }
                        }
                        .buttonStyle(StudioButton())
                        .disabled(model.items.count == Configuration.capacity.upperBound)
                        Button { model.showsPlugins = true } label: {
                            Label("插件", systemImage: "puzzlepiece.extension")
                        }.buttonStyle(StudioButton())
                    } else {
                        Text("实际大小  \(Int(model.config.size)) pt")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(hint)
                    }
                    Spacer()
                    Button { model.preview() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "cursorarrow.motionlines")
                            Text("试用轮盘")
                        }
                    }
                    .buttonStyle(StudioButton(primary: true))
                    .help("从主轮盘开始练习按键或鼠标选择，不会执行实际动作")
                }
                Spacer()
                if model.settingsSaveFailed {
                    HStack(spacing: 12) {
                        Label("设置未保存，请先导出需要的方案", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color(hex: 0xad4627))
                        Button("重试保存") { model.retrySavingSettings() }
                            .buttonStyle(StudioButton())
                    }
                } else if let toast = model.toast {
                    Text(toast)
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Color.ink, in: Capsule())
                } else if model.page == .wheel, !model.editingProfile.pending.isEmpty {
                    let total = model.editingProfile.pending.count
                    HStack(spacing: 12) {
                        Label("\(total) 个分区需要重新绑定", systemImage: "exclamationmark.circle")
                            .foregroundStyle(hint)
                        Button("定位待配置") {
                            NSApp.keyWindow?.makeFirstResponder(nil)
                            model.locatePending()
                        }.buttonStyle(StudioButton())
                    }
                } else {
                    HStack(spacing: 9) {
                        Text("按住")
                        Text(model.config.trigger.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.ink)
                            .padding(.horizontal, 10)
                            .frame(height: 27)
                            .background(.white, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.line))
                            .shadow(color: Color.ink.opacity(0.14), radius: 0, y: 1.6)
                        arrow
                        Text("移动选择")
                        arrow
                        Text("松开执行")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hint)
                    .frame(height: 34)
                }
            }
            .padding(24)
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(hint.opacity(0.7))
    }
}

struct StudioButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Self.Configuration) -> some View {
        let box = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(primary ? Color.white : Color.ink)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background {
                if primary {
                    box.fill(LinearGradient(colors: [Color(hex: 0x8466ff), .accent],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: Color.accent.opacity(0.18), radius: 5, y: 3)
                } else {
                    box.fill(Color.white).overlay(box.stroke(Color.line))
                        .shadow(color: Color.ink.opacity(0.05), radius: 2, y: 1)
                }
            }
            .contentShape(box)
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.45)
    }
}
