import Foundation

/// Keeps the Settings history and exported copies readable in the same format.
enum DiagnosticLogText {
    static func render(_ entries: [DiagnosticLogStore.Entry], includesDate: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = includesDate ? "yyyy-MM-dd HH:mm:ss.SSS 'UTC'" : "HH:mm:ss.SSS"
        return entries.map { entry in
            let time = formatter.string(from: entry.time)
            let detail = [entry.action, entry.error].compactMap { $0 }.joined(separator: " · ")
            let line = "\(time)  [\(entry.session.uuidString.prefix(8))]  \(label(for: entry.kind))"
            return detail.isEmpty ? line : "\(line)  \(detail)"
        }.joined(separator: "\n")
    }

    private static func label(for kind: DiagnosticLogStore.Kind) -> String {
        switch kind {
        case .launch: String(localized: "App Launched")
        case .quit: String(localized: "App Quit Normally")
        case .interrupted: String(localized: "Previous Session Ended Unexpectedly")
        case .action: String(localized: "Operation")
        case .completed: String(localized: "Completed")
        case .failure: String(localized: "Error")
        }
    }
}
