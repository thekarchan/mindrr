import Foundation

/// Direction to move a node among its siblings.
public enum SiblingMoveDirection: Sendable {
    case up
    case down
}

/// Errors returned when an invalid tree mutation is attempted.
public enum TreeEditingError: Swift.Error, LocalizedError, CustomStringConvertible, Sendable {
    case cannotReparentIntoDescendant(node: UUID, target: UUID)
    case nodeNotFound(UUID)
    case cannotDeleteRoot
    case cannotMoveRoot
    case cannotOutdentRootOrDirectChild

    public var description: String {
        switch self {
        case .cannotReparentIntoDescendant(let node, let target):
            return "Cannot move topic '\(node)' into its own descendant '\(target)' (would create a cycle)."
        case .nodeNotFound(let id):
            return "Topic with ID '\(id)' not found."
        case .cannotDeleteRoot:
            return "The root topic cannot be deleted."
        case .cannotMoveRoot:
            return "The root topic cannot be moved or reordered."
        case .cannotOutdentRootOrDirectChild:
            return "Cannot outdent root or direct children of root."
        }
    }

    public var errorDescription: String? { description }
}

public extension Topic {
    /// Checks whether `candidateID` is contained within this subtree.
    ///
    /// Guarding against reparenting into descendants prevents cyclic trees that would
    /// hang the layout engine or crash serialization.
    func containsSubtree(topicID candidateID: UUID) -> Bool {
        if self.id == candidateID { return true }
        for child in children {
            if child.containsSubtree(topicID: candidateID) { return true }
        }
        return false
    }

    /// Finds the immediate parent and child index of a node in this subtree.
    func findParentAndIndex(of targetID: UUID) -> (parent: Topic, index: Int)? {
        for (index, child) in children.enumerated() {
            if child.id == targetID {
                return (self, index)
            }
            if let found = child.findParentAndIndex(of: targetID) {
                return found
            }
        }
        return nil
    }

    /// Adds a child topic under `parentID` at the requested index (or appends if nil).
    func insertingChild(_ child: Topic, under parentID: UUID, at index: Int? = nil) throws -> Topic {
        guard self.topic(withID: parentID) != nil else {
            throw TreeEditingError.nodeNotFound(parentID)
        }
        return updatingTopic(withID: parentID) { parent in
            let targetIndex = index.map { min(max(0, $0), parent.children.count) } ?? parent.children.count
            parent.children.insert(child, at: targetIndex)
        }
    }

    /// Inserts a sibling topic before or after `siblingID`.
    func insertingSibling(_ newTopic: Topic, adjacentTo siblingID: UUID, after: Bool = true) throws -> Topic {
        guard siblingID != self.id else {
            throw TreeEditingError.cannotMoveRoot
        }
        guard let (parent, index) = findParentAndIndex(of: siblingID) else {
            throw TreeEditingError.nodeNotFound(siblingID)
        }
        let insertIndex = after ? index + 1 : index
        return try insertingChild(newTopic, under: parent.id, at: insertIndex)
    }

    /// Deletes the topic matching `targetID` from this subtree.
    func deleting(topicID targetID: UUID) throws -> Topic {
        guard targetID != self.id else {
            throw TreeEditingError.cannotDeleteRoot
        }
        guard let (parent, index) = findParentAndIndex(of: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }
        return updatingTopic(withID: parent.id) { p in
            p.children.remove(at: index)
        }
    }

    /// Toggles the collapsed state of the topic matching `targetID`.
    func togglingCollapse(for topicID: UUID) -> Topic {
        updatingTopic(withID: topicID) { topic in
            topic.collapsed.toggle()
        }
    }

    /// Reorders a topic up or down relative to its siblings.
    func movingSibling(topicID targetID: UUID, direction: SiblingMoveDirection) throws -> Topic {
        guard targetID != self.id else {
            throw TreeEditingError.cannotMoveRoot
        }
        guard let (parent, index) = findParentAndIndex(of: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }

        let newIndex: Int
        switch direction {
        case .up:
            guard index > 0 else { return self }
            newIndex = index - 1
        case .down:
            guard index < parent.children.count - 1 else { return self }
            newIndex = index + 1
        }

        return updatingTopic(withID: parent.id) { p in
            p.children.swapAt(index, newIndex)
        }
    }

    /// Indents (降级) a topic to become the last child of its preceding sibling.
    func indenting(topicID targetID: UUID) throws -> Topic {
        guard targetID != self.id else { throw TreeEditingError.cannotMoveRoot }
        guard let (parent, index) = findParentAndIndex(of: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }
        guard index > 0 else { return self } // No preceding sibling to indent under

        let precedingSibling = parent.children[index - 1]
        guard let targetNode = parent.children[index] as Topic? else { return self }

        let withoutNode = try deleting(topicID: targetID)
        return try withoutNode.insertingChild(targetNode, under: precedingSibling.id)
    }

    /// Outdents (升级) a topic to become a sibling of its parent.
    func outdenting(topicID targetID: UUID) throws -> Topic {
        guard targetID != self.id else { throw TreeEditingError.cannotMoveRoot }
        guard let (parent, _) = findParentAndIndex(of: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }
        guard parent.id != self.id else {
            // Cannot outdent first-level children (they are already under root)
            throw TreeEditingError.cannotOutdentRootOrDirectChild
        }
        guard let (grandparent, parentIndex) = findParentAndIndex(of: parent.id) else {
            throw TreeEditingError.nodeNotFound(parent.id)
        }
        guard let targetNode = topic(withID: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }

        let withoutNode = try deleting(topicID: targetID)
        return try withoutNode.insertingChild(targetNode, under: grandparent.id, at: parentIndex + 1)
    }

    /// Moves a topic and its entire subtree to become a child under `newParentID`.
    ///
    /// Throws `cannotReparentIntoDescendant` if the target is within the moving node's subtree.
    func moving(topicID targetID: UUID, toNewParent newParentID: UUID, at index: Int? = nil) throws -> Topic {
        guard targetID != self.id else { throw TreeEditingError.cannotMoveRoot }
        guard let movingNode = topic(withID: targetID) else {
            throw TreeEditingError.nodeNotFound(targetID)
        }
        guard movingNode.id != newParentID else {
            throw TreeEditingError.cannotReparentIntoDescendant(node: targetID, target: newParentID)
        }
        guard !movingNode.containsSubtree(topicID: newParentID) else {
            throw TreeEditingError.cannotReparentIntoDescendant(node: targetID, target: newParentID)
        }

        let currentParentInfo = findParentAndIndex(of: targetID)
        var adjustedIndex = index
        if let currentParent = currentParentInfo, currentParent.parent.id == newParentID, let idx = index {
            if currentParent.index < idx {
                adjustedIndex = max(0, idx - 1)
            }
        }

        let withoutNode = try deleting(topicID: targetID)
        return try withoutNode.insertingChild(movingNode, under: newParentID, at: adjustedIndex)
    }

    /// Returns the top-level topics from `selectedIDs` in document preorder traversal,
    /// excluding the root topic and any descendants of already-included topics.
    func normalizedTopicIDs(from selectedIDs: Set<UUID>) -> [UUID] {
        selectedTopicSubtrees(from: selectedIDs, includingRoot: false).map(\.id)
    }

    fileprivate func selectedTopicSubtrees(from selectedIDs: Set<UUID>, includingRoot: Bool) -> [Topic] {
        guard !selectedIDs.isEmpty else { return [] }
        var result: [Topic] = []
        func traverse(_ node: Topic) {
            if (includingRoot || node.id != self.id) && selectedIDs.contains(node.id) {
                result.append(node)
                return
            }
            for child in node.children {
                traverse(child)
            }
        }
        traverse(self)
        return result
    }

    /// Moves multiple topics and their subtrees to become children under `newParentID`.
    ///
    /// Topics are appended in the provided order.
    func moving(topicIDs: [UUID], toNewParent newParentID: UUID) throws -> Topic {
        guard !topicIDs.isEmpty else { return self }
        guard !topicIDs.contains(self.id) else { throw TreeEditingError.cannotMoveRoot }

        var currentTree = self
        for id in topicIDs {
            currentTree = try currentTree.moving(topicID: id, toNewParent: newParentID, at: nil)
        }
        return currentTree
    }

    /// Moves multiple topics and their subtrees adjacent to `siblingID` (before or after).
    ///
    /// Topics maintain their relative order when inserted adjacent to the target sibling.
    func moving(topicIDs: [UUID], adjacentTo siblingID: UUID, after: Bool) throws -> Topic {
        guard !topicIDs.isEmpty else { return self }
        guard !topicIDs.contains(self.id) else { throw TreeEditingError.cannotMoveRoot }
        guard !topicIDs.contains(siblingID) else { return self }

        var currentTree = self
        if after {
            var anchorID = siblingID
            for id in topicIDs {
                guard let (parent, index) = currentTree.findParentAndIndex(of: anchorID) else {
                    throw TreeEditingError.nodeNotFound(anchorID)
                }
                currentTree = try currentTree.moving(topicID: id, toNewParent: parent.id, at: index + 1)
                anchorID = id
            }
        } else {
            for id in topicIDs {
                guard let (parent, index) = currentTree.findParentAndIndex(of: siblingID) else {
                    throw TreeEditingError.nodeNotFound(siblingID)
                }
                currentTree = try currentTree.moving(topicID: id, toNewParent: parent.id, at: index)
            }
        }
        return currentTree
    }

    /// Returns true if the topic can be shifted up or down among its sibling nodes.
    ///
    /// The root topic has no siblings and can never be reordered.
    func canMoveSibling(topicID: UUID, direction: SiblingMoveDirection) -> Bool {
        guard topicID != self.id, let (parent, index) = findParentAndIndex(of: topicID) else { return false }
        switch direction {
        case .up: return index > 0
        case .down: return index < parent.children.count - 1
        }
    }

    /// Returns true if the topic can be indented to become the child of its previous sibling.
    ///
    /// Requires an existing preceding sibling to act as the new parent.
    func canIndent(topicID: UUID) -> Bool {
        guard topicID != self.id, let (_, index) = findParentAndIndex(of: topicID) else { return false }
        return index > 0
    }

    /// Returns true if the topic can be outdented to become a sibling of its parent.
    ///
    /// Direct children of the root cannot be outdented as the root has no parent.
    func canOutdent(topicID: UUID) -> Bool {
        guard topicID != self.id, let (parent, _) = findParentAndIndex(of: topicID) else { return false }
        return parent.id != self.id
    }

    // MARK: - Plain Text Outline Import/Export

    /// Serializes this subtree as a standard tab-indented outline.
    func plainTextOutline(depth: Int = 0, indent: String = "\t") -> String {
        let prefix = String(repeating: indent, count: depth)
        var lines = ["\(prefix)\(title.plain)"]
        for child in children {
            lines.append(child.plainTextOutline(depth: depth + 1, indent: indent))
        }
        return lines.joined(separator: "\n")
    }

    private static let dotRegex = try? NSRegularExpression(pattern: #"^(\d{1,3}(?:\.\d{1,3})+)\.?\s*(.*)$"#)
    private static let numRegex = try? NSRegularExpression(pattern: #"^(\d{1,3})[\.\、\)\:\-\s]\s*(.*)$"#)
    private static let cn1Regex = try? NSRegularExpression(pattern: #"^[一二三四五六七八九十百]+[、\.\s]\s*(.*)$"#)
    private static let cn2Regex = try? NSRegularExpression(pattern: #"^[（\(][一二三四五六七八九十]+[）\)]\s*(.*)$"#)
    private static let cn3Regex = try? NSRegularExpression(pattern: #"^[（\(](\d+)[）\)]\s*(.*)$"#)

    private static let circledNumbers: [Character: Int] = [
        "①": 1, "②": 2, "③": 3, "④": 4, "⑤": 5, "⑥": 6, "⑦": 7, "⑧": 8, "⑨": 9, "⑩": 10,
        "⑪": 11, "⑫": 12, "⑬": 13, "⑭": 14, "⑮": 15, "⑯": 16, "⑰": 17, "⑱": 18, "⑲": 19, "⑳": 20
    ]

    private static let bulletPrefixes = ["- ", "* ", "+ ", "• ", "◦ ", "▪ ", "▫ ", "– ", "— ", "‣ ", "⁃ "]

    private final class NodeBuilder {
        let title: String
        let marker: Marker?
        var children: [NodeBuilder] = []

        init(title: String, marker: Marker?) {
            self.title = title
            self.marker = marker
        }

        func build() -> Topic {
            let markers = marker.map { [$0] } ?? []
            return Topic(
                title: RichText(title),
                children: children.map { $0.build() },
                markers: markers
            )
        }
    }

    /// Parses plain text outlines or copied lists into a forest of topics with parent-child hierarchy.
    ///
    /// Recognizing diverse list representations (Markdown headings, bullet styles, checklists,
    /// hierarchical dotted numbering, and Chinese outlines) ensures seamless drag-and-drop
    /// or copy-paste interchange with Notes, Word, Notion, and browsers without manual retyping.
    static func parseListHierarchy(_ text: String) -> [Topic] {
        let rawLines = text.components(separatedBy: .newlines)
        guard !rawLines.isEmpty else { return [] }

        struct ParsedLine {
            let rawIndent: Int
            let headingLevel: Int?
            let levelOffset: Int
            let title: String
            let marker: Marker?
        }

        var parsedLines: [ParsedLine] = []

        for line in rawLines {
            var indent = 0
            var idx = line.startIndex
            while idx < line.endIndex {
                let ch = line[idx]
                if ch == "\t" { indent += 4 }
                else if ch == " " { indent += 1 }
                else { break }
                idx = line.index(after: idx)
            }

            var trimmed = String(line[idx...]).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            var headingLevel: Int? = nil
            var levelOffset = 0
            var marker: Marker? = nil

            // 1. Checklist
            if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("+ [x] ") ||
               trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [X] ") || trimmed.hasPrefix("+ [X] ") ||
               trimmed.hasPrefix("[x] ") || trimmed.hasPrefix("[X] ") || trimmed.hasPrefix("☑ ") || trimmed.hasPrefix("✓ ") {
                let prefixLen = (trimmed.hasPrefix("☑ ") || trimmed.hasPrefix("✓ ")) ? 2 : (trimmed.hasPrefix("[") ? 4 : 6)
                trimmed = String(trimmed.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
                marker = .symbol(.check)
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") || trimmed.hasPrefix("+ [ ] ") ||
                      trimmed.hasPrefix("[ ] ") || trimmed.hasPrefix("☐ ") {
                let prefixLen = trimmed.hasPrefix("☐ ") ? 2 : (trimmed.hasPrefix("[") ? 4 : 6)
                trimmed = String(trimmed.dropFirst(prefixLen)).trimmingCharacters(in: .whitespaces)
                marker = .symbol(.waiting)
            } else if trimmed.hasPrefix("#") {
                // 2. Markdown Headings
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if rest.hasPrefix(" ") || rest.isEmpty {
                    headingLevel = max(0, hashes - 1)
                    trimmed = rest.trimmingCharacters(in: .whitespaces)
                }
            } else {
                // 3. Bullets
                var matchedBullet = false
                for b in bulletPrefixes {
                    if trimmed.hasPrefix(b) {
                        trimmed = String(trimmed.dropFirst(b.count)).trimmingCharacters(in: .whitespaces)
                        matchedBullet = true
                        break
                    }
                }

                if !matchedBullet {
                    // 4. Circled numbers (①, ②...)
                    if let firstChar = trimmed.first, let num = circledNumbers[firstChar] {
                        marker = .number(num)
                        trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                        if trimmed.hasPrefix(".") || trimmed.hasPrefix("、") || trimmed.hasPrefix(" ") {
                            trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                        }
                    } else if let dotRegex, let m = dotRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
                        // 5. Hierarchical numbers like 1.1, 1.2.3
                        if let numRange = Range(m.range(at: 1), in: trimmed),
                           let textRange = Range(m.range(at: 2), in: trimmed) {
                            let numStr = String(trimmed[numRange])
                            levelOffset = numStr.filter { $0 == "." }.count
                            trimmed = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                        }
                    } else if let numRegex, let m = numRegex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
                        // 6. Arabic numbers: 1. or 1) or 1、or 1:
                        if let numRange = Range(m.range(at: 1), in: trimmed),
                           let textRange = Range(m.range(at: 2), in: trimmed) {
                            if let n = Int(trimmed[numRange]), n >= 0, n <= 20 {
                                marker = .number(n)
                            }
                            trimmed = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                        }
                    } else if let cn1Regex, let m = cn1Regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                              let textRange = Range(m.range(at: 1), in: trimmed) {
                        // 7. Chinese section numerals: 一、
                        levelOffset = 0
                        trimmed = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                    } else if let cn2Regex, let m = cn2Regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                              let textRange = Range(m.range(at: 1), in: trimmed) {
                        // 8. Chinese section numerals: （一）
                        levelOffset = 1
                        trimmed = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                    } else if let cn3Regex, let m = cn3Regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                              let numRange = Range(m.range(at: 1), in: trimmed),
                              let textRange = Range(m.range(at: 2), in: trimmed) {
                        // 9. Chinese section numerals: （1）
                        levelOffset = 2
                        if let n = Int(trimmed[numRange]), n >= 0, n <= 20 {
                            marker = .number(n)
                        }
                        trimmed = String(trimmed[textRange]).trimmingCharacters(in: .whitespaces)
                    }
                }
            }

            parsedLines.append(ParsedLine(
                rawIndent: indent,
                headingLevel: headingLevel,
                levelOffset: levelOffset,
                title: trimmed.isEmpty ? "Topic" : trimmed,
                marker: marker
            ))
        }

        guard !parsedLines.isEmpty else { return [] }

        // Compute effective hierarchy depth for each line
        let hasHeadings = parsedLines.contains { $0.headingLevel != nil }
        let uniqueIndents = Array(Set(parsedLines.map { $0.rawIndent })).sorted()

        var levels: [Int] = []
        var lastHeadingLevel = -1

        for item in parsedLines {
            let baseIndentLevel = uniqueIndents.firstIndex(of: item.rawIndent) ?? 0
            if hasHeadings {
                if let hl = item.headingLevel {
                    lastHeadingLevel = hl
                    levels.append(hl)
                } else if lastHeadingLevel >= 0 {
                    levels.append((lastHeadingLevel + 1) + baseIndentLevel + item.levelOffset)
                } else {
                    levels.append(baseIndentLevel + item.levelOffset)
                }
            } else {
                levels.append(baseIndentLevel + item.levelOffset)
            }
        }

        // Build forest via reference nodes to ensure value-type subtrees are fully assembled
        var roots: [NodeBuilder] = []
        var stack: [(level: Int, builder: NodeBuilder)] = []

        for (idx, item) in parsedLines.enumerated() {
            let level = levels[idx]
            let builder = NodeBuilder(title: item.title, marker: item.marker)

            while !stack.isEmpty && stack.last!.level >= level {
                stack.removeLast()
            }

            if let parent = stack.last?.builder {
                parent.children.append(builder)
            } else {
                roots.append(builder)
            }
            stack.append((level, builder))
        }

        return roots.map { $0.build() }
    }

    /// Parses tab- or space-indented outline text into a topic tree.
    static func fromPlainTextOutline(_ text: String) -> Topic? {
        let topics = parseListHierarchy(text)
        guard !topics.isEmpty else { return nil }
        if topics.count == 1 {
            return topics[0]
        }
        return Topic(topics[0].title.plain, children: Array(topics.dropFirst()))
    }
}

public extension Topic {
    /// Returns the path of topics from `self` down to `targetID`, or `nil` if not found in this subtree.
    func path(to targetID: UUID) -> [Topic]? {
        var stack: [Topic] = []
        func dfs(_ node: Topic) -> Bool {
            stack.append(node)
            if node.id == targetID { return true }
            for child in node.children {
                if dfs(child) { return true }
            }
            stack.removeLast()
            return false
        }
        return dfs(self) ? stack : nil
    }

    /// Returns all topics in this subtree at a relative depth from `self` (self is depth 0).
    func topics(atRelativeDepth targetDepth: Int) -> [Topic] {
        guard targetDepth >= 0 else { return [] }
        if targetDepth == 0 { return [self] }
        var result: [Topic] = []
        for child in children {
            result.append(contentsOf: child.topics(atRelativeDepth: targetDepth - 1))
        }
        return result
    }

    /// Finds the next topic to select when deleting `targetIDs`, with `primaryTarget` being the primary node.
    ///
    /// Following native mind-mapping UX:
    /// - Stays within the current branch.
    /// - Finds surviving candidates at the same depth level ("当前等级").
    /// - Picks the most recently created candidate topic ("最近时间创建的").
    /// - If no topic remains at the same level in the branch, falls back to the nearest surviving ancestor.
    func nextTopicToSelect(afterDeleting targetIDs: Set<UUID>, primaryTarget: UUID) -> UUID? {
        guard let fullPath = path(to: primaryTarget) else {
            return nil
        }
        let depth = fullPath.count - 1
        guard depth > 0 else {
            // Cannot delete root node
            return self.id
        }

        func mostRecentCandidate(_ candidates: [Topic]) -> Topic? {
            guard !candidates.isEmpty else { return nil }
            return candidates.max { a, b in
                let timeA = a.createdAt?.timeIntervalSinceReferenceDate ?? -Double.greatestFiniteMagnitude
                let timeB = b.createdAt?.timeIntervalSinceReferenceDate ?? -Double.greatestFiniteMagnitude
                if timeA != timeB {
                    return timeA < timeB
                }
                return false
            }
        }

        // Level 1: direct children of self (root)
        if depth == 1 {
            let siblings = self.children.filter { !targetIDs.contains($0.id) }
            if let best = mostRecentCandidate(siblings) {
                return best.id
            }
            return self.id
        }

        // Level >= 2: branchRoot is fullPath[1], immediate parent is fullPath[depth - 1]
        let branchRoot = fullPath[1]
        let parent = fullPath[depth - 1]

        // 1. Sibling scope under the immediate parent
        let survivingSiblings = parent.children.filter { !targetIDs.contains($0.id) }
        if let bestSibling = mostRecentCandidate(survivingSiblings) {
            return bestSibling.id
        }

        // 2. Branch scope at the same depth in branchRoot (single-pass O(B) traversal, pruning deleted subtrees)
        let relativeDepth = depth - 1
        var branchLevelTopics: [Topic] = []
        func collectSurviving(_ node: Topic, remainingDepth: Int) {
            guard !targetIDs.contains(node.id) else { return }
            if remainingDepth == 0 {
                branchLevelTopics.append(node)
                return
            }
            for child in node.children {
                collectSurviving(child, remainingDepth: remainingDepth - 1)
            }
        }
        collectSurviving(branchRoot, remainingDepth: relativeDepth)
        if let bestBranchTopic = mostRecentCandidate(branchLevelTopics) {
            return bestBranchTopic.id
        }

        // 3. Fallback: nearest surviving ancestor in the path
        for ancestor in fullPath.dropLast().reversed() {
            if !targetIDs.contains(ancestor.id) {
                return ancestor.id
            }
        }

        return self.id
    }
}

public extension Sheet {
    /// Keeps document order and includes each selected descendant only through its selected ancestor.
    func selectedTopicSubtrees(from selectedIDs: Set<UUID>) -> [Topic] {
        let roots = centralTopics + summaries.map(\.summaryTopic)
        return roots.flatMap { $0.selectedTopicSubtrees(from: selectedIDs, includingRoot: true) }
    }

    /// Determines the next topic to select after deleting `targetIDs` from the sheet.
    func nextTopicToSelect(afterDeleting targetIDs: Set<UUID>, primaryTarget: UUID) -> UUID {
        if root.topic(withID: primaryTarget) != nil {
            return root.nextTopicToSelect(afterDeleting: targetIDs, primaryTarget: primaryTarget) ?? root.id
        }
        for map in additionalRoots where map.topic.containsSubtree(topicID: primaryTarget) {
            if targetIDs.contains(map.topic.id) { return root.id }
            return map.topic.nextTopicToSelect(afterDeleting: targetIDs, primaryTarget: primaryTarget) ?? map.topic.id
        }

        for summary in summaries {
            if summary.summaryTopic.id == primaryTarget {
                if let first = summary.topicIDs.first(where: { !targetIDs.contains($0) }) {
                    return first
                }
                return root.id
            }
            if summary.summaryTopic.topic(withID: primaryTarget) != nil {
                return summary.summaryTopic.nextTopicToSelect(afterDeleting: targetIDs, primaryTarget: primaryTarget) ?? summary.summaryTopic.id
            }
        }

        return root.id
    }
}
