import AppIntents
import MindKit
import AppKit

/// Shortcuts and Siri intent to create a new mind map from an outline or title.
struct CreateMindMapIntent: AppIntent {
    static var title: LocalizedStringResource = "Create Mind Map"
    static var description = IntentDescription("Creates a new mind map from an outline or title.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Title", default: "New Mind Map")
    var title: String

    @Parameter(title: "Outline Content", default: "")
    var outlineContent: String

    @MainActor
    func perform() async throws -> some ProvidesDialog {
        let root: Topic
        if !outlineContent.isEmpty, let parsed = MarkdownFormat.importText(outlineContent) {
            root = parsed
        } else {
            root = Topic(title)
        }

        let sheet = Sheet(title: title, structure: .logicRight, theme: .light, root: root)
        let doc = MindrrDocument()
        doc.mindDocument = MindMapDocument(sheets: [sheet])

        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()

        return .result(dialog: "Created mind map '\(title)' with \(root.children.count) branches.")
    }
}

/// Shortcuts intent to append a child topic to the active mind map.
struct AppendNodeIntent: AppIntent {
    static var title: LocalizedStringResource = "Append Topic to Active Mind Map"
    static var description = IntentDescription("Appends a new child topic to the root of the currently open mind map.")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Topic Text")
    var topicText: String

    @MainActor
    func perform() async throws -> some ProvidesDialog {
        guard let currentDoc = NSDocumentController.shared.currentDocument as? MindrrDocument,
              let controller = currentDoc.windowControllers.first as? MindrrWindowController,
              let canvas = controller.canvasView else {
            return .result(dialog: "No active mind map document found.")
        }

        canvas.commitEditing()
        let newChild = Topic(topicText)
        canvas.performMutation(name: String(localized: "Append Topic")) { sheet in
            sheet.root.children.append(newChild)
        }

        return .result(dialog: "Added '\(topicText)' to '\(canvas.sheet.title)'.")
    }
}

/// Registers Mindrr's Shortcuts with macOS system shortcuts.
struct MindrrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateMindMapIntent(),
            phrases: [
                "Create a mind map in \(.applicationName)",
                "New mind map with \(.applicationName)"
            ],
            shortTitle: "Create Mind Map",
            systemImageName: "point.topleft.down.to.point.bottomright.curvepath"
        )
    }
}
