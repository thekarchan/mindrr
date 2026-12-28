import Foundation

struct ShortcutSection {
    struct Item {
        let key: String
        let title: String
        let aliases: [String]

        init(_ key: String, _ title: String, aliases: [String] = []) {
            self.key = key
            self.title = title
            self.aliases = aliases
        }
    }

    let title: String
    let items: [Item]

    static var all: [Self] {
        [
            Self(title: String(localized: "Topic Editing"), items: [
                Item(String(localized: "Tab"), String(localized: "Add Subtopic")),
                Item(String(localized: "Enter"), String(localized: "Confirm Topic Text While Editing")),
                Item(String(localized: "Enter"), String(localized: "Add Sibling Topic")),
                Item(String(localized: "⌘ + Click"), String(localized: "Create New Topic")),
                Item("F2", String(localized: "Edit Selected Topic Text")),
                Item("⌫", String(localized: "Delete Selected Topics")),
                Item(String(localized: "⇧Enter"), String(localized: "Insert Line Break in Topic")),
                Item("⌘D", String(localized: "Duplicate Selected Topic")),
                Item("⌥⌘C", String(localized: "Copy as Markdown List")),
                Item("⌥⇧⌘C", String(localized: "Copy as Markdown Outline")),
                Item("⇧⌘C", String(localized: "Copy Selection as PNG Image")),
                Item(String(localized: "Esc"), String(localized: "Cancel Editing / Deselect")),
                Item("⌘Z", String(localized: "Undo (Back)"), aliases: ["回退", "撤销", "undo", "back"]),
                Item("⇧⌘Z", String(localized: "Redo (Forward)"), aliases: ["前进", "重做", "redo", "forward"])
            ]),
            Self(title: String(localized: "Tree Navigation & Order"), items: [
                Item("↑ / ↓ / ← / →", String(localized: "Navigate Between Topics")),
                Item("⌥⌘↑", String(localized: "Move Topic Up")),
                Item("⌥⌘↓", String(localized: "Move Topic Down")),
                Item("⌘]", String(localized: "Indent Topic (Make Subtopic)")),
                Item("⌘[", String(localized: "Outdent Topic (Promote)")),
                Item(String(localized: "Drag & Drop"), String(localized: "Drag to Reparent or Reorder")),
                Item(String(localized: "Space"), String(localized: "Toggle Subtree Collapse"))
            ]),
            Self(title: String(localized: "Canvas & View"), items: [
                Item("⇧⌘O", String(localized: "Open Recent")),
                Item("⌘W", String(localized: "Close Window"), aliases: ["Command W", "Cmd W"]),
                Item("⌘K", String(localized: "Open Command Palette")),
                Item(String(localized: "Space + Drag"), String(localized: "Pan Canvas Freehand")),
                Item("⌘+ / ⌘-", String(localized: "Zoom In / Zoom Out")),
                Item("⌘0", String(localized: "Actual Size (100%)")),
                Item("⌘⇧F", String(localized: "Fit Map to Window")),
                Item("⌘P", String(localized: "Print Mind Map"))
            ]),
            Self(title: String(localized: "Inspectors & Panels"), items: [
                Item("⌘,", String(localized: "Settings")),
                Item("⌘J", String(localized: "Toggle Canvas Options")),
                Item("⌘⌥S", String(localized: "Toggle Style Inspector")),
                Item("⌘⌥N", String(localized: "Topic Note")),
                Item("⌘/", String(localized: "Keyboard Shortcuts Guide"))
            ]),
            Self(title: String(localized: "Topic Markers"), items: [
                Item("⌘1 / ⌘2 / ⌘3", String(localized: "Priority Markers (P1, P2, P3)")),
                Item("⌘4", String(localized: "Flag Marker 🚩")),
                Item("⌘5", String(localized: "Star Marker ⭐"))
            ])
        ]
    }

    static var allItems: [Item] {
        all.flatMap(\.items)
    }
}
