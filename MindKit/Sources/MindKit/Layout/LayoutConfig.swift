import CoreGraphics
import Foundation

/// Spacing rules for the layout engine. Values are in layout points (1 pt == 1 px at
/// 100% zoom); the viewport applies zoom on top of this.
public struct LayoutConfig: Sendable, Hashable {
    /// Horizontal gap between a parent's right edge and its children's left edge.
    public var horizontalGap: CGFloat
    /// Vertical gap between sibling subtrees.
    public var verticalGap: CGFloat
    public var nodePaddingX: CGFloat
    public var nodePaddingY: CGFloat
    public var minNodeWidth: CGFloat
    /// Preferred width limit for nodes sized by their note text. Titles and images can make the node wider.
    public var maxNodeWidth: CGFloat
    /// Default maximum width for topics based on reading ergonomics (~25-35 CJK chars or ~50-65 Latin chars).
    /// If unwrapped title width exceeds this, the node wraps onto multiple lines.
    public var defaultMaxTopicWidth: CGFloat
    public var minNodeHeight: CGFloat
    /// Extra room kept around the whole map when computing bounds.
    public var canvasPadding: CGFloat

    public init(
        horizontalGap: CGFloat = 56,
        verticalGap: CGFloat = 16,
        nodePaddingX: CGFloat = 14,
        nodePaddingY: CGFloat = 8,
        minNodeWidth: CGFloat = 36,
        maxNodeWidth: CGFloat = 320,
        defaultMaxTopicWidth: CGFloat = 380,
        minNodeHeight: CGFloat = 28,
        canvasPadding: CGFloat = 48
    ) {
        self.horizontalGap = horizontalGap
        self.verticalGap = verticalGap
        self.nodePaddingX = nodePaddingX
        self.nodePaddingY = nodePaddingY
        self.minNodeWidth = minNodeWidth
        self.maxNodeWidth = maxNodeWidth
        self.defaultMaxTopicWidth = defaultMaxTopicWidth
        self.minNodeHeight = minNodeHeight
        self.canvasPadding = canvasPadding
    }

    public var maxTextWidth: CGFloat {
        max(16, maxNodeWidth - 2 * nodePaddingX)
    }
}
