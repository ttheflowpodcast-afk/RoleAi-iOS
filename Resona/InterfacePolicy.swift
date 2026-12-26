import Foundation

enum StudioAppearance: String {
    case system, light, dark

    // The launch screen and introduction always use the device's current traits.
    static func window(completed: Bool, preference: String) -> Self {
        guard completed else { return .system }
        return Self(rawValue: preference) ?? .system
    }
}

struct DockPosition {
    static let stride: CGFloat = 78
    static let width = 3 * stride

    static func slot(page: Int, shortcut: Int) -> Int {
        page == 3 ? 0 : page == shortcut ? 1 : 2
    }

    static func center(slot: Int, rtl: Bool) -> CGFloat {
        let x = (CGFloat(slot) + 0.5) * stride
        return rtl ? width - x : x
    }

    static func clamp(_ x: CGFloat) -> CGFloat {
        min(width - stride/2, max(stride/2, x))
    }

    static func nearest(_ x: CGFloat, rtl: Bool) -> Int {
        let index = Int(clamp(x) / stride)
        return rtl ? 2 - index : index
    }
}
