import AppKit

enum PageLayout {
    static let spacing: CGFloat = 20
    static let insets = NSEdgeInsets(top: spacing, left: spacing, bottom: spacing, right: spacing)
    static let inspectorWidth: CGFloat = 320
    static let inspectorInset: CGFloat = 4

    /// Reflects the window's top edge across the toolbar capsule's center to match the gaps.
    static func balancedInspectorTopInset(windowTop: CGFloat, safeAreaTopInset: CGFloat, buttonCenter: CGFloat) -> CGFloat {
        let inspectorTop = 2 * buttonCenter - windowTop
        return windowTop - safeAreaTopInset - inspectorTop
    }
}
