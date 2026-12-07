import Foundation

public enum DocumentNaming {
    public static let maxCentralTopicFilenameLength = 32

    /// Returns a sanitized filename stem derived from a central topic title,
    /// truncated to at most `maxLength` characters, or `nil` if the title is
    /// empty or still matches a default central topic placeholder.
    public static func defaultFilenameStem(
        fromCentralTopicTitle rawTitle: String,
        defaultTitles: Set<String> = ["Central Topic"],
        maxLength: Int = maxCentralTopicFilenameLength
    ) -> String? {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !defaultTitles.contains(trimmed) else { return nil }

        let singleLine = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let sanitized = singleLine
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let truncated = String(sanitized.prefix(maxLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !truncated.isEmpty, truncated != ".", truncated != ".." else { return nil }
        return truncated
    }

    /// Returns whether a filename stem is still an auto-generated untitled name
    /// (e.g., `"Untitled"`, `"Untitled-1"`, `"Untitled 2"`, `"Untitled -1"`).
    public static func isUntitledStem(_ stem: String, untitledBase: String = "Untitled") -> Bool {
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare(untitledBase) == .orderedSame {
            return true
        }
        guard trimmed.lowercased().hasPrefix(untitledBase.lowercased()) else { return false }
        let rest = trimmed.dropFirst(untitledBase.count).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return true }
        let digits = rest.hasPrefix("-") ? rest.dropFirst().trimmingCharacters(in: .whitespaces) : rest
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }
}
