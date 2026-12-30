import SwiftUI

struct ChordField: View {
    @Binding var action: RingAction
    let recordingChanged: (Bool) -> Void
    @State private var showing = false
    @State private var trusted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                fieldTitle("快捷键")
                Spacer()
                if !trusted {
                    Button("开启辅助功能…") { KeySender.openPrivacySettings() }
                        .font(.system(size: 12)).foregroundStyle(Color.accent).buttonStyle(.plain)
                        .help("发送快捷键需要辅助功能权限，录制和试用无需授权")
                }
            }
            Button {
                NSApp.keyWindow?.makeFirstResponder(nil)
                recordingChanged(true)
                showing = true
            } label: {
                HStack {
                    if let chord = action.chord, chord.isValid {
                        Keycaps(labels: chord.keycaps, large: false)
                    } else {
                        Text("点击录制组合键").foregroundStyle(Color.secondaryInk)
                    }
                    Spacer()
                    Image(systemName: "keyboard").foregroundStyle(Color.accent)
                    Text(action.chord == nil ? "录制" : "更改").foregroundStyle(Color.accent)
                }.inputFrame()
            }.buttonStyle(.plain)
            Text("松开触发键后发送给原窗口。试用不会发送。")
                .font(.system(size: 11)).foregroundStyle(Color.secondaryInk)
        }
        .onAppear { trusted = KeySender.hasAccess }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = KeySender.hasAccess
        }
        .sheet(isPresented: $showing, onDismiss: { recordingChanged(false) }) {
            ChordRecorder(original: action.chord) { chord in
                guard action.kind == .keyPress else { return }
                var next = action
                if let old = action.chord, old != chord,
                   let example = KeyChord.examples.first(where: { $0.chord == old }),
                   example.name == action.name, example.symbol == action.symbol {
                    next.name = ""
                    next.symbol = ""
                }
                next.chord = chord
                if let example = KeyChord.examples.first(where: { $0.chord == chord }), next.name.isEmpty {
                    next.name = example.name
                    if next.symbol.isEmpty { next.symbol = example.symbol }
                }
                action = next
            }
        }
    }
}

private struct Keycaps: View {
    let labels: [String]
    let large: Bool

    var body: some View {
        HStack(spacing: large ? 7 : 4) {
            ForEach(labels, id: \.self) { label in
                Text(label)
                    .font(.system(size: large ? 20 : 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, large ? 9 : 4)
                    .frame(minWidth: large ? 40 : 23, minHeight: large ? 40 : 22)
                    .background(large ? .white : Color.faint, in: RoundedRectangle(cornerRadius: large ? 8 : 5))
                    .overlay(RoundedRectangle(cornerRadius: large ? 8 : 5).stroke(Color.line))
                    .shadow(color: Color.ink.opacity(0.13), radius: 0, y: large ? 2 : 1)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(labels.joined(separator: " "))
    }
}

struct ChordRecorder: View {
    let original: KeyChord?
    var global = false
    let save: (KeyChord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: KeyChord?
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("录制快捷键").font(.system(size: 20, weight: .bold))
            Text(global ? "录制全局截图快捷键，请避开常用组合键。按 Esc 取消。" : "按下组合键，或选择一个常用操作。按 Esc 取消。")
                .foregroundStyle(Color.secondaryInk)
            ZStack {
                RoundedRectangle(cornerRadius: 13)
                    .fill(Color.accent.opacity(0.055))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.accent.opacity(0.36)))
                if let draft {
                    Keycaps(labels: draft.keycaps, large: true)
                } else {
                    HStack(spacing: 9) {
                        Image(systemName: "keyboard")
                        Text(original.map { "当前 \($0.title) · 等待按键" } ?? "等待按键")
                    }.foregroundStyle(Color.accent).font(.system(size: 15, weight: .medium))
                }
                ChordInput { chord in
                    guard let chord else { dismiss(); return }
                    invalid = !chord.isValid
                    draft = chord.isValid ? chord : nil
                }
            }.frame(height: 78)
            Text(invalid ? "普通按键请搭配 ⌘、⌥、⌃ 或 ⇧，也可单独录制 F1 至 F20。" : "只记录一组按键。可再次按键替换，保存后生效。")
                .font(.system(size: 12))
                .foregroundStyle(invalid ? Color(hex: 0xb94b24) : Color.secondaryInk)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                ForEach(global ? [] : KeyChord.examples, id: \.chord) { item in
                    Button {
                        draft = item.chord
                        invalid = false
                    } label: {
                        HStack {
                            Text(item.name)
                            Spacer()
                            Text(item.chord.title).fontWeight(.medium)
                        }
                        .foregroundStyle(draft == item.chord ? Color.accent : Color.ink)
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(draft == item.chord ? Color.accent.opacity(0.1) : Color.faint,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(StudioButton())
                Button("保存快捷键") {
                    guard let draft, draft.isValid else { return }
                    save(draft)
                    dismiss()
                }.buttonStyle(StudioButton(primary: true)).disabled(draft == nil)
            }
        }
        .padding(26).frame(width: 450)
        .background(Color.white)
    }
}

/// This view exists only inside the recording sheet. No global key content is inspected.
private struct ChordInput: NSViewRepresentable {
    let capture: (KeyChord?) -> Void
    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.capture = capture
        return view
    }
    func updateNSView(_ view: CaptureView, context: Context) { view.capture = capture }
    static func dismantleNSView(_ view: CaptureView, coordinator: ()) { view.stopRecording() }

    final class CaptureView: NSView {
        var capture: ((KeyChord?) -> Void)?
        private var monitor: Any?
        func stopRecording() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopRecording()
            guard window != nil else { return }
            // Intercept menu equivalents such as Command-W before the app menu can act on them.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, window.isKeyWindow,
                      event.window === window, window.firstResponder === self else { return event }
                self.keyDown(with: event)
                return nil
            }
            DispatchQueue.main.async { [weak self] in
                if let self, let window = self.window { window.makeFirstResponder(self) }
            }
        }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.type == .keyDown, window?.isKeyWindow == true, window?.firstResponder === self else { return false }
            keyDown(with: event)
            return true
        }
        override func keyDown(with event: NSEvent) {
            guard !event.isARepeat, window?.isKeyWindow == true else { return }
            if event.keyCode == 53 { capture?(nil); return }
            capture?(KeyChord(code: event.keyCode, flags: event.modifierFlags))
        }
        override func cancelOperation(_ sender: Any?) { capture?(nil) }
    }
}
