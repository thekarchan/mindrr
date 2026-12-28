import AppKit
import MindKit

/// Action item displayed within the Command Palette (`⌘K`).
struct PaletteCommand {
    let id: String
    let title: String
    let category: String
    let shortcut: String?
    let action: (MindrrWindowController) -> Void
}

/// Floating modal search panel allowing rapid, keyboard-centric execution of any app feature.
final class CommandPaletteWindowController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private weak var targetWindowController: MindrrWindowController?

    private var allCommands: [PaletteCommand] = []
    private var filteredCommands: [PaletteCommand] = []

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = true

        super.init(window: panel)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        guard let window else { return }

        let visualEffect = NSVisualEffectView(frame: window.contentView!.bounds)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.material = .hudWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        window.contentView = visualEffect

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = String(localized: "Type a command or search…")
        searchField.font = .systemFont(ofSize: 15, weight: .medium)
        searchField.useMagnifyingGlassSymbol()
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldAction(_:))
        visualEffect.addSubview(searchField)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.headerView = nil
        tableView.rowHeight = 36
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(tableViewDoubleClicked(_:))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CommandColumn"))
        tableView.addTableColumn(column)
        scrollView.documentView = tableView
        visualEffect.addSubview(scrollView)

        let inset = PageLayout.spacing
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: visualEffect.topAnchor, constant: inset),
            searchField.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor, constant: inset),
            searchField.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor, constant: -inset),
            searchField.heightAnchor.constraint(equalToConstant: 32),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: inset),
            scrollView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor, constant: inset),
            scrollView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor, constant: -inset),
            scrollView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor, constant: -inset),
        ])
    }

    func show(for windowController: MindrrWindowController) {
        searchField.placeholderString = String(localized: "Type a command or search…")
        self.targetWindowController = windowController
        buildCommands(for: windowController)
        self.filteredCommands = self.allCommands
        self.searchField.stringValue = ""
        self.tableView.reloadData()

        if !filteredCommands.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }

        if let parentWindow = windowController.window {
            let parentFrame = parentWindow.frame
            let x = parentFrame.midX - 260
            let y = parentFrame.maxY - 400
            window?.setFrameOrigin(NSPoint(x: max(0, x), y: max(0, y)))
        }

        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func reloadLanguage() {
        searchField.placeholderString = String(localized: "Type a command or search…")
        guard window?.isVisible == true, let targetWindowController else { return }
        buildCommands(for: targetWindowController)
        filterCommands()
    }

    private func buildCommands(for controller: MindrrWindowController) {
        allCommands = [
            // App & Settings
            PaletteCommand(id: "app.settings", title: String(localized: "Settings"), category: "APP", shortcut: "⌘,", action: { _ in SettingsWindowController.shared.show() }),

            // View
            PaletteCommand(id: "zoom.in", title: String(localized: "Zoom In"), category: "VIEW", shortcut: "⌘+", action: { $0.zoomIn(nil) }),
            PaletteCommand(id: "zoom.out", title: String(localized: "Zoom Out"), category: "VIEW", shortcut: "⌘-", action: { $0.zoomOut(nil) }),
            PaletteCommand(id: "zoom.actual", title: String(localized: "Actual Size (100%)"), category: "VIEW", shortcut: "⌘0", action: { $0.actualSize(nil) }),
            PaletteCommand(id: "zoom.fit", title: String(localized: "Fit to Window"), category: "VIEW", shortcut: "⌘⇧F", action: { $0.fitToWindow(nil) }),

            // Topic Actions
            PaletteCommand(id: "notes.edit", title: String(localized: "Topic Note"), category: "EDIT", shortcut: "⌘⌥N", action: { $0.editSelectedTopicNote(nil) }),
            PaletteCommand(id: "tree.subtopic", title: String(localized: "Add Subtopic"), category: "EDIT", shortcut: "Tab", action: { $0.toolbarAddSubtopic(nil) }),
            PaletteCommand(id: "tree.topic", title: String(localized: "Add Sibling Topic"), category: "EDIT", shortcut: "Enter", action: { $0.toolbarAddTopic(nil) }),
            PaletteCommand(id: "tree.edit", title: String(localized: "Edit Topic"), category: "EDIT", shortcut: "F2", action: { $0.canvasView?.editSelectedTopic() }),
            PaletteCommand(id: "tree.delete", title: String(localized: "Delete Topic"), category: "EDIT", shortcut: "⌫", action: { $0.toolbarDeleteTopic(nil) }),
            PaletteCommand(id: "tree.move_up", title: String(localized: "Move Topic Up"), category: "EDIT", shortcut: "⌥⌘↑", action: { $0.canvasView?.moveTopicUp(nil) }),
            PaletteCommand(id: "tree.move_down", title: String(localized: "Move Topic Down"), category: "EDIT", shortcut: "⌥⌘↓", action: { $0.canvasView?.moveTopicDown(nil) }),
            PaletteCommand(id: "tree.indent", title: String(localized: "Indent Topic (Make Subtopic)"), category: "EDIT", shortcut: "⌘]", action: { $0.canvasView?.indentTopic(nil) }),
            PaletteCommand(id: "tree.outdent", title: String(localized: "Outdent Topic (Promote)"), category: "EDIT", shortcut: "⌘[", action: { $0.canvasView?.outdentTopic(nil) }),

            // Structure Navigation
            PaletteCommand(id: "tree.expandAll", title: String(localized: "Expand All Nodes"), category: "TREE", shortcut: nil, action: { ctrl in
                ctrl.canvasView?.performMutation(name: "Expand All") { sheet in
                    func expand(_ topic: inout Topic) {
                        topic.collapsed = false
                        for i in topic.children.indices {
                            expand(&topic.children[i])
                        }
                    }
                    sheet.updateCentralTopics(expand)
                }
            }),
            PaletteCommand(id: "tree.collapseAll", title: String(localized: "Collapse All Subtrees"), category: "TREE", shortcut: nil, action: { ctrl in
                ctrl.canvasView?.performMutation(name: "Collapse All") { sheet in
                    func collapseChildren(_ topic: inout Topic) {
                        for i in topic.children.indices {
                            topic.children[i].collapsed = true
                            collapseChildren(&topic.children[i])
                        }
                    }
                    sheet.updateCentralTopics(collapseChildren)
                }
            }),

            // Export
            PaletteCommand(id: "export.png", title: String(localized: "Export as PNG Image"), category: "EXPORT", shortcut: nil, action: { $0.exportPNG(nil) }),
            PaletteCommand(id: "export.pdf", title: String(localized: "Export as PDF Document"), category: "EXPORT", shortcut: nil, action: { $0.exportPDF(nil) }),
            PaletteCommand(id: "export.svg", title: String(localized: "Export as SVG Vector"), category: "EXPORT", shortcut: nil, action: { $0.exportSVG(nil) }),
            PaletteCommand(id: "export.xmind", title: String(localized: "Export as XMind (.xmind)"), category: "EXPORT", shortcut: nil, action: { $0.exportXMind(nil) }),
            PaletteCommand(id: "export.md", title: String(localized: "Export as Markdown Outline (Headings)"), category: "EXPORT", shortcut: nil, action: { $0.exportMarkdown(nil) }),
            PaletteCommand(id: "export.md.list", title: String(localized: "Export as Markdown List (Bullets)"), category: "EXPORT", shortcut: nil, action: { $0.exportMarkdownList(nil) }),
            PaletteCommand(id: "export.opml", title: String(localized: "Export as OPML Outline"), category: "EXPORT", shortcut: nil, action: { $0.exportOPML(nil) }),

            // Copy
            PaletteCommand(id: "copy.md.list", title: String(localized: "Copy as Markdown List"), category: "EDIT", shortcut: "⌥⌘C", action: { $0.copyAsMarkdownList(nil) }),
            PaletteCommand(id: "copy.md.outline", title: String(localized: "Copy as Markdown Outline"), category: "EDIT", shortcut: "⌥⇧⌘C", action: { $0.copyAsMarkdownOutline(nil) }),
            PaletteCommand(id: "copy.selection.png", title: String(localized: "Copy Selection as PNG Image"), category: "EDIT", shortcut: "⇧⌘C", action: { $0.copySelectionAsPNG(nil) }),

            // Import
            PaletteCommand(id: "import.xmind", title: String(localized: "Import from XMind"), category: "IMPORT", shortcut: nil, action: { $0.importXMind(nil) }),
            PaletteCommand(id: "import.mind-map", title: String(localized: "FreeMind, Freeplane, MindManager, or MindNode"), category: "IMPORT", shortcut: nil, action: { $0.importForeignMindMap(nil) }),
            PaletteCommand(id: "import.md", title: String(localized: "Import from Markdown Outline"), category: "IMPORT", shortcut: nil, action: { $0.importMarkdown(nil) }),
            PaletteCommand(id: "import.opml", title: String(localized: "Import from OPML Outline"), category: "IMPORT", shortcut: nil, action: { $0.importOPML(nil) }),
        ]

        // Add built-in themes
        for theme in Theme.builtInThemes {
            allCommands.append(
                PaletteCommand(
                    id: "theme.\(theme.name)",
                    title: "\(String(localized: "Theme")): \(theme.name)",
                    category: "THEME",
                    shortcut: nil,
                    action: { ctrl in
                        ctrl.canvasView?.performMutation(name: "Change Theme") { sheet in
                            sheet.applyTheme(theme)
                        }
                    }
                )
            )
        }

        // Add branch styles
        for style in BranchStyle.allCases {
            allCommands.append(
                PaletteCommand(
                    id: "branch.\(style.rawValue)",
                    title: "\(String(localized: "Branch Style")): \(style.rawValue.capitalized)",
                    category: "STYLE",
                    shortcut: nil,
                    action: { ctrl in
                        ctrl.applyBranchStyle(style)
                    }
                )
            )
        }

        allCommands.append(
            PaletteCommand(
                id: "branch.multicolor",
                title: String(localized: "Branch: Multicolor Lines"),
                category: "STYLE",
                shortcut: nil,
                action: { ctrl in
                    ctrl.applyBranchColorMode(multiColor: true)
                }
            )
        )
        allCommands.append(
            PaletteCommand(
                id: "branch.solid",
                title: String(localized: "Branch: Solid Color Lines"),
                category: "STYLE",
                shortcut: nil,
                action: { ctrl in
                    ctrl.applyBranchColorMode(multiColor: false)
                }
            )
        )

        // Add Canvas Options command
        allCommands.append(
            PaletteCommand(
                id: "view.canvas_options",
                title: String(localized: "Toggle Canvas Options"),
                category: "VIEW",
                shortcut: "⌘J",
                action: { $0.toggleCanvasOptions(nil) }
            )
        )

        // Add Style Inspector command
        allCommands.append(
            PaletteCommand(
                id: "view.style_inspector",
                title: String(localized: "Toggle Style Inspector"),
                category: "VIEW",
                shortcut: "⌥⌘S",
                action: { $0.toggleStyleInspector(nil) }
            )
        )

        // Add Theme Border command
        allCommands.append(
            PaletteCommand(
                id: "theme.toggle_border",
                title: String(localized: "Toggle Theme Border"),
                category: "THEME",
                shortcut: nil,
                action: { $0.toggleThemeBorderFromMenu(NSMenuItem()) }
            )
        )

        // Add Topic Border commands
        allCommands.append(
            PaletteCommand(
                id: "topic.border_on",
                title: "\(String(localized: "Branch Border")): \(String(localized: "With Border"))",
                category: "STYLE",
                shortcut: nil,
                action: { ctrl in
                    let item = NSMenuItem()
                    item.representedObject = true
                    ctrl.selectTopicBorderFromMenu(item)
                }
            )
        )
        allCommands.append(
            PaletteCommand(
                id: "topic.border_off",
                title: "\(String(localized: "Branch Border")): \(String(localized: "No Border"))",
                category: "STYLE",
                shortcut: nil,
                action: { ctrl in
                    let item = NSMenuItem()
                    item.representedObject = false
                    ctrl.selectTopicBorderFromMenu(item)
                }
            )
        )

        // Add node shapes
        for shape in NodeShape.allCases {
            allCommands.append(
                PaletteCommand(
                    id: "shape.\(shape.rawValue)",
                    title: "\(String(localized: "Branch Shape")): \(shape.rawValue.capitalized)",
                    category: "SHAPE",
                    shortcut: nil,
                    action: { ctrl in
                        ctrl.canvasView?.applyTopicOutline(.shape(shape), name: String(localized: "Change Node Shape"))
                    }
                )
            )
        }

        // Add structures
        for s in Structure.allCases {
            allCommands.append(
                PaletteCommand(
                    id: "structure.\(s.rawValue)",
                    title: "\(String(localized: "Structure")): \(s.rawValue)",
                    category: "LAYOUT",
                    shortcut: nil,
                    action: { ctrl in
                        ctrl.canvasView?.performMutation(name: "Change Structure") { sheet in
                            sheet.structure = s
                        }
                    }
                )
            )
        }

        for marker in TopicMarkerGroup.allCases.flatMap(\.markers) {
            allCommands.append(PaletteCommand(
                id: "marker.\(marker)",
                title: TopicMarkerGroup.title(for: marker),
                category: String(localized: "MARKER"),
                shortcut: nil,
                action: { $0.canvasView?.toggleMarker(marker) }
            ))
        }

        // Topic duplicate
        allCommands.append(
            PaletteCommand(
                id: "topic.duplicate",
                title: String(localized: "Duplicate Selected Topic"),
                category: "EDIT",
                shortcut: "⌘D",
                action: { $0.canvasView?.duplicateSelected(nil) }
            )
        )

        // Appearance commands
        allCommands.append(
            PaletteCommand(
                id: "appearance.system",
                title: "\(String(localized: "Appearance")): \(AppAppearance.system.localizedTitle)",
                category: "VIEW",
                shortcut: nil,
                action: { _ in AppAppearance.system.apply() }
            )
        )
        allCommands.append(
            PaletteCommand(
                id: "appearance.light",
                title: "\(String(localized: "Appearance")): \(AppAppearance.light.localizedTitle)",
                category: "VIEW",
                shortcut: nil,
                action: { _ in AppAppearance.light.apply() }
            )
        )
        allCommands.append(
            PaletteCommand(
                id: "appearance.dark",
                title: "\(String(localized: "Appearance")): \(AppAppearance.dark.localizedTitle)",
                category: "VIEW",
                shortcut: nil,
                action: { _ in AppAppearance.dark.apply() }
            )
        )

        // Help & About
        allCommands.append(
            PaletteCommand(
                id: "help.shortcuts",
                title: String(localized: "Keyboard Shortcuts Guide"),
                category: "HELP",
                shortcut: "⌘/",
                action: { _ in ShortcutsWindowController.shared.show() }
            )
        )
        allCommands.append(
            PaletteCommand(
                id: "app.about",
                title: String(localized: "About Mindrr"),
                category: "HELP",
                shortcut: nil,
                action: { _ in AboutWindowController.shared.show() }
            )
        )
    }

    // MARK: - Filter & Execution

    func controlTextDidChange(_ obj: Notification) {
        filterCommands()
    }

    private func filterCommands() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            filteredCommands = allCommands
        } else {
            filteredCommands = allCommands.filter { cmd in
                cmd.title.lowercased().contains(query) || cmd.category.lowercased().contains(query)
            }
        }
        tableView.reloadData()
        if !filteredCommands.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let row = max(0, tableView.selectedRow - 1)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        } else if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let row = min(filteredCommands.count - 1, tableView.selectedRow + 1)
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            window?.orderOut(nil)
            return true
        }
        return false
    }

    @objc private func searchFieldAction(_ sender: Any?) {
        executeSelectedCommand()
    }

    @objc private func tableViewDoubleClicked(_ sender: Any?) {
        executeSelectedCommand()
    }

    private func executeSelectedCommand() {
        let selectedRow = tableView.selectedRow
        guard selectedRow >= 0, selectedRow < filteredCommands.count,
              let ctrl = targetWindowController else { return }

        let cmd = filteredCommands[selectedRow]
        window?.orderOut(nil)
        cmd.action(ctrl)
    }

    // MARK: - Table View

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredCommands.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cmd = filteredCommands[row]
        let cellId = NSUserInterfaceItemIdentifier("CommandCell")
        var cellView = tableView.makeView(withIdentifier: cellId, owner: nil) as? CommandCellView
        if cellView == nil {
            cellView = CommandCellView()
            cellView?.identifier = cellId
        }
        cellView?.configure(with: cmd)
        return cellView
    }
}

// MARK: - Command Cell View

private final class CommandCellView: NSTableCellView {
    private let categoryLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let shortcutBadge = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        categoryLabel.font = .systemFont(ofSize: 11)
        categoryLabel.textColor = .secondaryLabelColor
        categoryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        shortcutBadge.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        shortcutBadge.textColor = .tertiaryLabelColor
        shortcutBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let details = NSStackView(views: [categoryLabel, shortcutBadge])
        details.alignment = .centerY
        details.spacing = PageLayout.spacing
        details.translatesAutoresizingMaskIntoConstraints = false
        addSubview(details)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: details.leadingAnchor, constant: -PageLayout.spacing),

            details.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            details.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(with cmd: PaletteCommand) {
        categoryLabel.stringValue = cmd.category
        titleLabel.stringValue = cmd.title
        shortcutBadge.stringValue = cmd.shortcut ?? ""
        shortcutBadge.isHidden = cmd.shortcut == nil
    }
}
