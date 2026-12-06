import Foundation

/// Bidirectional Markdown exporter and importer for mind map topic trees.
///
/// Markdown is the universal lingua franca for text notes and documentation.
/// Supporting both heading outlines (`#`, `##`) and bullet list hierarchies (`-`)
/// ensures lossless interchange with Obsidian, Notion, and GitHub.
public enum MarkdownFormat {
    public enum Style: Sendable {
        case headings
        case list
    }

    // MARK: - Export

    /// Exports a topic tree to Markdown formatted text.
    public static func export(topic: Topic, style: Style = .headings) -> String {
        switch style {
        case .headings:
            var lines: [String] = []
            exportHeadings(topic, depth: 1, into: &lines)
            return lines.joined(separator: "\n\n")

        case .list:
            var lines: [String] = []
            exportList(topic, depth: 0, into: &lines)
            return lines.joined(separator: "\n")
        }
    }

    private static func exportHeadings(_ topic: Topic, depth: Int, into lines: inout [String]) {
        let prefix = String(repeating: "#", count: min(depth, 6))
        lines.append("\(prefix) \(topic.title.plain)")

        if let note = topic.note, !note.isEmpty {
            lines.append(note)
        }

        for child in topic.children {
            exportHeadings(child, depth: depth + 1, into: &lines)
        }
    }

    private static func exportList(_ topic: Topic, depth: Int, into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        lines.append("\(indent)- \(topic.title.plain)")

        if let note = topic.note, !note.isEmpty {
            let noteIndent = String(repeating: "  ", count: depth + 1)
            let indentedNote = note
                .components(separatedBy: .newlines)
                .map { "\(noteIndent)\($0)" }
                .joined(separator: "\n")
            lines.append(indentedNote)
        }

        for child in topic.children {
            exportList(child, depth: depth + 1, into: &lines)
        }
    }

    // MARK: - Import

    /// Parses Markdown outlines (either `#` headings or `-` bullet trees) into a Topic hierarchy.
    public static func importText(_ text: String) -> Topic? {
        let rawLines = text.components(separatedBy: .newlines)
        guard !rawLines.isEmpty else { return nil }

        // Check if file uses headings or bullet lists
        let hasHeadings = rawLines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }

        if hasHeadings {
            return parseHeadings(rawLines)
        } else {
            return parseList(rawLines)
        }
    }

    private static func parseHeadings(_ lines: [String]) -> Topic? {
        struct HeadingEntry {
            let level: Int
            let title: String
            var notes: [String]
        }

        var entries: [HeadingEntry] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                entries.append(HeadingEntry(level: hashes, title: title, notes: []))
            } else if !entries.isEmpty {
                entries[entries.count - 1].notes.append(line)
            }
        }

        guard let first = entries.first else { return nil }
        var root = Topic(first.title)
        if !first.notes.isEmpty {
            root.note = first.notes.joined(separator: "\n")
        }

        var stack: [(node: Topic, level: Int)] = [(root, first.level)]

        for entry in entries.dropFirst() {
            var node = Topic(entry.title)
            if !entry.notes.isEmpty {
                node.note = entry.notes.joined(separator: "\n")
            }

            while stack.count > 1 && stack.last!.level >= entry.level {
                let popped = stack.removeLast().node
                stack[stack.count - 1].node.children.append(popped)
            }

            if entry.level > stack.last!.level {
                stack.append((node, entry.level))
            } else {
                stack[stack.count - 1].node.children.append(node)
            }
        }

        while stack.count > 1 {
            let popped = stack.removeLast().node
            stack[stack.count - 1].node.children.append(popped)
        }

        return stack.first?.node
    }

    private static func parseList(_ lines: [String]) -> Topic? {
        struct ListEntry {
            let indent: Int
            let title: String
            var notes: [String]
        }

        var entries: [ListEntry] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let isBullet = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
            if isBullet {
                var indentCount = 0
                for ch in line {
                    if ch == " " { indentCount += 1 }
                    else if ch == "\t" { indentCount += 4 }
                    else { break }
                }
                let title = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                entries.append(ListEntry(indent: indentCount, title: title, notes: []))
            } else if !entries.isEmpty {
                entries[entries.count - 1].notes.append(line.trimmingCharacters(in: .whitespaces))
            }
        }

        guard let first = entries.first else { return nil }
        var root = Topic(first.title)
        if !first.notes.isEmpty {
            root.note = first.notes.joined(separator: "\n")
        }

        var stack: [(node: Topic, indent: Int)] = [(root, first.indent)]

        for entry in entries.dropFirst() {
            var node = Topic(entry.title)
            if !entry.notes.isEmpty {
                node.note = entry.notes.joined(separator: "\n")
            }

            while stack.count > 1 && stack.last!.indent >= entry.indent {
                let popped = stack.removeLast().node
                stack[stack.count - 1].node.children.append(popped)
            }

            if entry.indent > stack.last!.indent {
                stack.append((node, entry.indent))
            } else {
                stack[stack.count - 1].node.children.append(node)
            }
        }

        while stack.count > 1 {
            let popped = stack.removeLast().node
            stack[stack.count - 1].node.children.append(popped)
        }

        return stack.first?.node
    }
}
