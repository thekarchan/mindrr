import AppKit

extension NSMenu {
    /// Reconciles document actions AppKit supplies after Mindrr installs its File menu.
    func updateDocumentActions(saveAsTitle: String) {
        for item in items {
            if item.keyEquivalentModifierMask.contains(.option),
               (item.action == #selector(NSDocument.saveAs(_:))
                || item.title == saveAsTitle || item.title.hasPrefix("Save As")) {
                removeItem(item)
                continue
            }

            switch item.action {
            case #selector(NSDocument.save(_:)), #selector(NSDocument.saveAs(_:)),
                 #selector(NSDocument.rename(_:)), #selector(NSDocument.move(_:)):
                if item.title.hasSuffix("…") || item.title.hasSuffix("...") {
                    let title = item.title.reversed().drop(while: { $0 == "…" || $0 == "." }).reversed()
                    item.title = String(title).trimmingCharacters(in: .whitespaces)
                }
            default:
                break
            }
        }
    }
}
