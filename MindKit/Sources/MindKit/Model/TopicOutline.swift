import Foundation

/// Keeps outline inheritance independent of a topic's fill, typography, and content.
public struct TopicOutline: Equatable, Sendable {
    public let shape: NodeShape
    /// Reports whether the style owner explicitly sets border visibility, for the inspector's Inherit control.
    public let borderOverride: Bool?
    /// Allows the inspector to offer reset even when the selected subtopic stores no overrides.
    public let hasOverrides: Bool

    private let showsBorder: Bool?
    private let customBorderHex: String?

    fileprivate init(
        style: TopicStyle?, inheriting parent: TopicOutline? = nil,
        isSummary: Bool = false, hasDescendantOverrides: Bool = false
    ) {
        shape = style?.shape ?? parent?.shape ?? .roundedRect
        let color = style?.borderHex
        borderOverride = style?.hasBorder ?? color.map { $0 != "none" }
        showsBorder = borderOverride ?? parent?.showsBorder ?? (isSummary ? true : nil)
        customBorderHex = color == "none" ? nil : color ?? parent?.customBorderHex
        hasOverrides = style?.hasOutlineOverrides == true || hasDescendantOverrides
    }

    /// Shares the theme fallback between the inspector, canvas, and exports.
    public func borderColor(in theme: Theme) -> String? {
        guard showsBorder ?? theme.hasNodeBorder else { return nil }
        return customBorderHex ?? theme.nodeBorderHex ?? theme.textHex
    }
}

/// Describes an outline edit without replacing any local text or fill styles.
public enum TopicOutlineChange: Sendable {
    case shape(NodeShape)
    case border(Bool?)
    case borderColor(String?)
    case reset

    fileprivate func apply(to topic: inout Topic, clearingOverride: Bool) {
        var style = topic.style ?? TopicStyle()
        switch self {
        case .shape(let shape):
            style.shape = clearingOverride ? nil : shape
        case .border(let visibility):
            style.hasBorder = clearingOverride ? nil : visibility
            if clearingOverride || visibility != true { style.borderHex = nil }
        case .borderColor(let color):
            style.hasBorder = clearingOverride ? nil : color != nil
            style.borderHex = clearingOverride ? nil : color
        case .reset:
            style.shape = nil
            style.hasBorder = nil
            style.borderHex = nil
        }
        topic.style = style == TopicStyle() ? nil : style
    }
}

struct OutlinedTopic {
    let topic: Topic
    let outline: TopicOutline
}

public extension Sheet {
    /// Shows the styles of affected owners so selection and edits use the same scope.
    func topicOutlines(for selection: Set<UUID>) -> [TopicOutline] {
        var result: [TopicOutline] = []
        for centralTopic in centralTopics {
            let scope = Self.outlineScope(for: selection, in: centralTopic)
            let rootOutline = TopicOutline(style: centralTopic.style)
            if scope.wholeTree { result.append(rootOutline) }
            for index in scope.branches {
                let branch = centralTopic.children[index]
                result.append(TopicOutline(style: branch.style, inheriting: rootOutline,
                                           hasDescendantOverrides: branch.children.contains(where: \.containsOutlineOverrides)))
            }
        }
        for index in summaryOutlineScope(for: selection) {
            let topic = summaries[index].summaryTopic
            result.append(TopicOutline(style: topic.style, isSummary: true,
                                       hasDescendantOverrides: topic.children.contains(where: \.containsOutlineOverrides)))
        }
        return result
    }

    /// Applies outline changes to the branch owner or center topic and clears child outline overrides so subtopics uniformly inherit their parent's outline.
    mutating func applyTopicOutline(_ change: TopicOutlineChange, to selection: Set<UUID>) {
        updateCentralTopics { root in
            let scope = Self.outlineScope(for: selection, in: root)
            if scope.wholeTree {
                change.apply(to: &root, clearingOverride: false)
                Self.clearDescendantOutlineOverrides(in: &root, change: change)
            } else {
                for index in scope.branches {
                    change.apply(to: &root.children[index], clearingOverride: false)
                    Self.clearDescendantOutlineOverrides(in: &root.children[index], change: change)
                }
            }
        }
        for index in summaryOutlineScope(for: selection) {
            change.apply(to: &summaries[index].summaryTopic, clearingOverride: false)
            Self.clearDescendantOutlineOverrides(in: &summaries[index].summaryTopic, change: change)
        }
    }

    private static func clearDescendantOutlineOverrides(in topic: inout Topic, change: TopicOutlineChange) {
        guard !topic.children.isEmpty else { return }
        for i in topic.children.indices {
            if topic.children[i].style != nil {
                change.apply(to: &topic.children[i], clearingOverride: true)
            }
            clearDescendantOutlineOverrides(in: &topic.children[i], change: change)
        }
    }

    private static func outlineScope(for selection: Set<UUID>, in root: Topic) -> (wholeTree: Bool, branches: [Int]) {
        let wholeTree = selection.isEmpty || selection.contains(root.id)
        let branches = root.children.indices.filter { wholeTree || root.children[$0].containsTopic(in: selection) }
        return (wholeTree, branches)
    }

    private func summaryOutlineScope(for selection: Set<UUID>) -> [Int] {
        let wholeSheet = selection.isEmpty
        return summaries.indices.filter {
            wholeSheet || summaries[$0].summaryTopic.containsTopic(in: selection)
        }
    }

    internal func outlinedTopics() -> [UUID: OutlinedTopic] {
        var topics: [UUID: OutlinedTopic] = [:]
        func collect(_ topic: Topic, outline: TopicOutline) {
            topics[topic.id] = OutlinedTopic(topic: topic, outline: outline)
            if !topic.collapsed {
                for child in topic.children {
                    collect(child, outline: TopicOutline(style: child.style, inheriting: outline))
                }
            }
        }

        for root in centralTopics { collect(root, outline: TopicOutline(style: root.style)) }
        for summary in summaries {
            let topic = summary.summaryTopic
            collect(topic, outline: TopicOutline(style: topic.style, isSummary: true))
        }
        return topics
    }
}

private extension Topic {
    var containsOutlineOverrides: Bool {
        style?.hasOutlineOverrides == true || children.contains(where: \.containsOutlineOverrides)
    }

    func containsTopic(in selection: Set<UUID>) -> Bool {
        selection.contains(id) || children.contains { $0.containsTopic(in: selection) }
    }
}

private extension TopicStyle {
    var hasOutlineOverrides: Bool { shape != nil || hasBorder != nil || borderHex != nil }
}
