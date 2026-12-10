import Foundation

/// Captures the state of the active document window needed to decide whether
/// opening a file should reuse that window or open a new standalone window.
public struct ActiveDocumentWindowState: Equatable, Sendable {
    public let isFreshUntitledCanvas: Bool
    public let hasFileURL: Bool
    public let isDraft: Bool
    public let isDocumentEdited: Bool
    public let hasUnautosavedChanges: Bool
    public let hasUserModifications: Bool
    public let isReservedForOpening: Bool

    public init(
        isFreshUntitledCanvas: Bool,
        hasFileURL: Bool,
        isDraft: Bool,
        isDocumentEdited: Bool,
        hasUnautosavedChanges: Bool,
        hasUserModifications: Bool,
        isReservedForOpening: Bool = false
    ) {
        self.isFreshUntitledCanvas = isFreshUntitledCanvas
        self.hasFileURL = hasFileURL
        self.isDraft = isDraft
        self.isDocumentEdited = isDocumentEdited
        self.hasUnautosavedChanges = hasUnautosavedChanges
        self.hasUserModifications = hasUserModifications
        self.isReservedForOpening = isReservedForOpening
    }

    /// True only when the window holds a newly created blank canvas that has
    /// neither been opened from a file nor modified by the user.
    public var canBeReplacedInPlace: Bool {
        isFreshUntitledCanvas
            && !hasFileURL
            && !isDraft
            && !isDocumentEdited
            && !hasUnautosavedChanges
            && !hasUserModifications
            && !isReservedForOpening
    }
}

/// Where a newly opened document should be presented.
public enum DocumentOpenTarget: Equatable, Sendable {
    /// Replace the untouched blank untitled document in its existing window.
    case replaceCurrentWindow
    /// Present the opened document in a new standalone window (not tabbed).
    case newStandaloneWindow
}

public enum DocumentOpenPolicy {
    public static func target(for activeWindow: ActiveDocumentWindowState?) -> DocumentOpenTarget {
        guard let activeWindow, activeWindow.canBeReplacedInPlace else {
            return .newStandaloneWindow
        }
        return .replaceCurrentWindow
    }

    /// Computes a cascaded standalone window frame relative to `anchorFrame`,
    /// clamped inside `visibleFrame` so the new window remains on-screen without
    /// completely covering the existing window.
    public static func standaloneWindowFrame(
        windowSize: CGSize,
        cascadingFrom anchorFrame: CGRect,
        in visibleFrame: CGRect,
        step: CGFloat = 28
    ) -> CGRect {
        let width = min(windowSize.width, visibleFrame.width)
        let height = min(windowSize.height, visibleFrame.height)
        let maxX = visibleFrame.maxX - width
        let maxY = visibleFrame.maxY - height

        var x = anchorFrame.minX + step
        if x > maxX {
            let shiftedLeft = anchorFrame.minX - step
            x = shiftedLeft >= visibleFrame.minX ? shiftedLeft : visibleFrame.minX
        }
        x = min(max(x, visibleFrame.minX), maxX)

        var y = anchorFrame.maxY - step - height
        if y < visibleFrame.minY {
            let shiftedUp = anchorFrame.minY + step
            y = shiftedUp <= maxY ? shiftedUp : visibleFrame.minY
        }
        y = min(max(y, visibleFrame.minY), maxY)

        return CGRect(x: round(x), y: round(y), width: width, height: height)
    }
}
