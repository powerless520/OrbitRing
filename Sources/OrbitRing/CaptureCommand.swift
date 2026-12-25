import Foundation

/// Extra destinations for the Mac clipboard camera. A nil command preserves the original action.
enum CaptureCommand: String, Codable, CaseIterable {
    case pin, recognize, translate, saveAs, recent, copy, edit

    var title: String {
        switch self {
        case .pin: return "截图贴图"
        case .recognize: return "截图识字"
        case .translate: return "截图翻译"
        case .saveAs: return "另存为"
        case .recent: return "最近截图"
        case .copy: return "复制截图"
        case .edit: return "直接标注"
        }
    }

    var symbol: String {
        switch self {
        case .pin: return "pin"
        case .recognize: return "text.viewfinder"
        case .translate: return "character.bubble"
        case .saveAs: return "square.and.arrow.down"
        case .recent: return "clock.arrow.circlepath"
        case .copy: return "camera.viewfinder"
        case .edit: return "pencil.tip"
        }
    }

    var action: RingAction {
        var item = RingAction(kind: .captureClipboard, name: title, symbol: symbol)
        item.captureCommand = self
        return item
    }
}
