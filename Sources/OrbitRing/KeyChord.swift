import AppKit

/// A single physical keystroke. Only the recorder's focused window reads its key code.
struct KeyChord: Codable, Equatable, Hashable {
    let code: UInt16
    let modifiers: UInt

    static let flags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    private static let modifierLabels: [(NSEvent.ModifierFlags, String)] = [
        (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")
    ]

    // macOS virtual key codes, labelled by physical position on a US keyboard.
    private static let names: [UInt16: String] = [
        0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V",
        11:"B", 12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T", 18:"1", 19:"2",
        20:"3", 21:"4", 22:"6", 23:"5", 24:"=", 25:"9", 26:"7", 27:"-", 28:"8", 29:"0",
        30:"]", 31:"O", 32:"U", 33:"[", 34:"I", 35:"P", 36:"↩", 37:"L", 38:"J",
        39:"'", 40:"K", 41:";", 42:"\\", 43:",", 44:"/", 45:"N", 46:"M", 47:".",
        48:"⇥", 49:"空格", 50:"`", 51:"⌫", 65:"Num .", 67:"Num *", 69:"Num +",
        71:"Clear", 75:"Num /", 76:"Num ↩", 78:"Num -", 81:"Num =", 82:"Num 0",
        83:"Num 1", 84:"Num 2", 85:"Num 3", 86:"Num 4", 87:"Num 5", 88:"Num 6",
        89:"Num 7", 91:"Num 8", 92:"Num 9", 114:"Help", 115:"↖", 116:"⇞", 117:"⌦",
        119:"↘", 121:"⇟", 123:"←", 124:"→", 125:"↓", 126:"↑"
    ]
    private static let functionKeys: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]

    init(code: UInt16, flags: NSEvent.ModifierFlags) {
        self.code = code
        modifiers = flags.intersection(Self.flags).rawValue
    }

    var isValid: Bool {
        guard modifiers & ~Self.flags.rawValue == 0 else { return false }
        return Self.functionKeys.contains(code) || (Self.names[code] != nil && modifiers != 0)
    }

    var keycaps: [String] {
        guard isValid else { return [] }
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var labels = Self.modifierLabels.filter { flags.contains($0.0) }.map { $0.1 }
        if let i = Self.functionKeys.firstIndex(of: code) {
            labels.append("F\(i + 1)")
        } else if let name = Self.names[code] {
            labels.append(name)
        }
        return labels
    }
    var title: String { keycaps.joined() }

    var eventFlags: CGEventFlags {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        var result: CGEventFlags = []
        if flags.contains(.command) { result.insert(.maskCommand) }
        if flags.contains(.option) { result.insert(.maskAlternate) }
        if flags.contains(.shift) { result.insert(.maskShift) }
        if flags.contains(.control) { result.insert(.maskControl) }
        if Self.functionKeys.contains(code) || (123...126).contains(code) { result.insert(.maskSecondaryFn) }
        if (123...126).contains(code) || ((65...92).contains(code) && !Self.functionKeys.contains(code)) {
            result.insert(.maskNumericPad)
        }
        return result
    }

    static let examples: [(name: String, symbol: String, chord: KeyChord)] = [
        ("复制", "doc.on.doc", KeyChord(code: 8, flags: .command)),
        ("粘贴", "doc.on.clipboard", KeyChord(code: 9, flags: .command)),
        ("查找", "magnifyingglass", KeyChord(code: 3, flags: .command)),
        ("全选", "square.dashed", KeyChord(code: 0, flags: .command)),
        ("撤销", "arrow.uturn.backward", KeyChord(code: 6, flags: .command)),
        ("重做", "arrow.uturn.forward", KeyChord(code: 6, flags: [.command, .shift]))
    ]
    static func editorActions() -> [RingAction] {
        examples.map { RingAction(kind: .keyPress, name: $0.name, symbol: $0.symbol, chord: $0.chord) }
    }
}
