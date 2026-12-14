import Foundation

enum DesktopEffect: Int, CaseIterable {
    case vortex = 0
    case ball = 1

    var title: String {
        switch self {
        case .vortex: return "涡流"
        case .ball: return "圆球"
        }
    }

    var symbol: String {
        switch self {
        case .vortex: return "hurricane"
        case .ball: return "circle.fill"
        }
    }

    var previewDescription: String {
        switch self {
        case .vortex: return "壁纸与窗口一起卷入 · 经过后短暂拖尾，再恢复原状"
        case .ball: return "圆球在布面下滚动 · 经过后布面逐渐回落"
        }
    }
}
