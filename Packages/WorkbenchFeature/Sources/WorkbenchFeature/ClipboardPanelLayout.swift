import Foundation

/// 使用AppKit全局坐标；只计算自有面板，不读取屏幕、焦点或剪贴板。
public enum ClipboardPanelLayout {
    public static let preferredSize = CGSize(width: 860, height: 540)
    public static let screenInset: CGFloat = 24

    public static func frame(in visibleFrame: CGRect, preserving current: CGRect? = nil) -> CGRect? {
        guard [visibleFrame.origin.x, visibleFrame.origin.y, visibleFrame.width, visibleFrame.height].allSatisfy(\.isFinite),
              visibleFrame.width > screenInset * 2, visibleFrame.height > screenInset * 2 else { return nil }
        let area = visibleFrame.insetBy(dx: screenInset, dy: screenInset)
        let size = CGSize(width: min(preferredSize.width, area.width), height: min(preferredSize.height, area.height))
        let origin: CGPoint
        if let current, [current.origin.x, current.origin.y, current.width, current.height].allSatisfy(\.isFinite),
           current.width > 0, current.height > 0 {
            // 只夹紧当前位置；屏幕变化不重新捕获目标，也不把拖动后的面板重新居中。
            origin = CGPoint(x: min(max(current.minX, area.minX), area.maxX - size.width),
                             y: min(max(current.maxY - size.height, area.minY), area.maxY - size.height))
        } else {
            origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        }
        return CGRect(origin: origin, size: size)
    }

    public static func historyWidth(for width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        return min(334, width * 0.39)
    }
}
