import AppKit
import MindKit
import UniformTypeIdentifiers

@MainActor
final class MarkerLibraryPanel: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    static let shared = MarkerLibraryPanel()
    private static let minimumWidth: CGFloat = 500
    private static let rowDragType = NSPasteboard.PasteboardType("com.maplet.marker-library-row")

    private let table = MarkerLibraryTableView()
    private let search = NSSearchField()
    private let color = CircleColorWell()
    private let addButton = NSButton()
    private let svgButton = NSButton()
    private var svgPopover: NSPopover?
    private let originalButton = NSButton()
    private let removeButton = NSButton()
    private let removePackButton = NSButton()
    private let useButton = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var icons: [MarkerIconLibrary.Entry] = []
    private var filtered: [MarkerIconLibrary.Entry] = []
    private var nameEdit: (entry: MarkerIconLibrary.Entry, field: NSTextField, displayName: String)?
    private var onUse: ((ImportedMarkerIcon) -> Void)?
    private var importing = false

    private init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.minimumWidth, height: 380),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        super.init(window: panel)
        panel.contentMinSize = CGSize(width: Self.minimumWidth, height: 280)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        configure(in: panel)
        reloadLanguage()
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLanguage), name: AppLanguage.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(near canvas: NSWindow?, selecting iconID: UUID? = nil, onUse: @escaping (ImportedMarkerIcon) -> Void) {
        self.onUse = onUse
        if window?.isVisible == false {
            if let canvas, let window {
                window.setFrameOrigin(NSPoint(x: canvas.frame.midX - window.frame.width / 2,
                                              y: canvas.frame.midY - window.frame.height / 2))
            }
            search.stringValue = ""
        }
        if !importing {
            if iconID != nil { search.stringValue = "" }
            reload(select: iconID)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func configure(in panel: NSPanel) {
        configure(originalButton, #selector(resetColor))
        configure(removeButton, #selector(removeIcon))
        configure(useButton, #selector(useIcon))
        configure(removePackButton, #selector(removePack))
        useButton.keyEquivalent = "\r"

        search.delegate = self
        search.focusRingType = .none
        search.controlSize = .regular
        search.font = .systemFont(ofSize: 13)
        search.useMagnifyingGlassSymbol()
        search.heightAnchor.constraint(equalToConstant: 26).isActive = true

        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("icon")))
        table.headerView = nil
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 28
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editIconName)
        table.registerForDraggedTypes([Self.rowDragType, .fileURL])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
        table.draggingDestinationFeedbackStyle = .regular
        table.onDelete = { [weak self] in self?.removeIcon() }
        table.onPaste = { [weak self] in self?.pasteSVG() }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        color.target = self
        color.action = #selector(changeColor)

        configureToolbarButton(addButton, symbol: "plus.circle", action: #selector(importIcons))
        configureToolbarButton(svgButton, symbol: "square.and.pencil", action: #selector(showSVGPopover(_:)))
        let importControls = NSStackView(views: [addButton, svgButton])
        importControls.alignment = .centerY
        importControls.spacing = 4

        let toolbar = NSStackView(views: [search, importControls])
        toolbar.alignment = .centerY
        toolbar.spacing = 10
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        importControls.setContentHuggingPriority(.required, for: .horizontal)

        let colorControls = NSStackView(views: [color, originalButton])
        colorControls.alignment = .centerY
        colorControls.spacing = 8
        let spacer = NSView()
        let actions = NSStackView(views: [colorControls, spacer, removePackButton, removeButton, useButton])
        actions.alignment = .centerY
        actions.spacing = 10
        actions.setCustomSpacing(0, after: spacer)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor

        let content = NSStackView(views: [toolbar, scroll, status, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = PageLayout.spacing
        content.edgeInsets = PageLayout.insets
        panel.contentView = MarkerDropView(content: content) { [weak self] input in
            self?.submit(input) ?? false
        }
        for view in [toolbar, scroll, status, actions] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -2 * PageLayout.spacing).isActive = true
        }
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    @objc private func reloadLanguage() {
        window?.title = String(localized: "Custom Marker Icons")
        originalButton.title = String(localized: "Original Color")
        removeButton.title = String(localized: "Remove")
        useButton.title = String(localized: "Use Icon")
        removePackButton.title = String(localized: "Remove Pack")
        search.placeholderString = String(localized: "Search")
        let colorLabel = String(localized: "Icon Color")
        color.toolTip = colorLabel
        color.setAccessibilityLabel(colorLabel)
        addButton.toolTip = String(localized: "Add Icons")
        addButton.setAccessibilityLabel(String(localized: "Add Icons"))
        svgButton.toolTip = String(localized: "Paste SVG Code")
        svgButton.setAccessibilityLabel(String(localized: "Paste SVG Code"))

        if window?.isVisible == true, !importing { reload() }
    }

    private func configure(_ button: NSButton, _ action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func configureToolbarButton(_ button: NSButton, symbol: String, action: Selector) {
        let config = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.target = self
        button.action = action
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private var selectedEntries: [MarkerIconLibrary.Entry] {
        let indices = table.selectedRowIndexes
        return indices.compactMap { filtered.indices.contains($0) ? filtered[$0] : nil }
    }

    private var selection: MarkerIconLibrary.Entry? {
        selectedEntries.count == 1 ? selectedEntries.first : nil
    }

    private func reload(select id: UUID? = nil, message: String? = nil) {
        if nameEdit != nil { window?.makeFirstResponder(table) }
        let selected = id.map { Set([$0]) } ?? Set(selectedEntries.map(\.icon.id))
        do {
            icons = try SharedMarkerFolder.load().entries
            MarkerPaletteUsage.updateLibrary(icons)
            if let message {
                status.stringValue = message
            } else {
                status.stringValue = ""
            }
        } catch {
            icons = []
            MarkerPaletteUsage.updateLibrary([])
            status.stringValue = error.localizedDescription
        }
        status.isHidden = status.stringValue.isEmpty
        filter(select: selected)
    }

    private func filter(select ids: Set<UUID>) {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        filtered = query.isEmpty ? icons : icons.filter {
            $0.icon.name.localizedStandardContains(query) || $0.pack?.name.localizedStandardContains(query) == true
        }
        table.reloadData()
        let rows = IndexSet(filtered.enumerated().compactMap { ids.contains($0.element.icon.id) ? $0.offset : nil })
        if !rows.isEmpty {
            table.selectRowIndexes(rows, byExtendingSelection: false)
            if let first = rows.first { table.scrollRowToVisible(first) }
        } else {
            table.deselectAll(nil)
        }
        updateControls()
    }

    private func updateControls() {
        let entries = selectedEntries
        let count = entries.count
        let hasSelection = count > 0
        let singleIcon = count == 1 ? entries.first?.icon : nil

        addButton.isEnabled = !importing
        svgButton.isEnabled = !importing
        color.isEnabled = !importing && singleIcon != nil
        originalButton.isEnabled = !importing && singleIcon?.tintHex != nil
        removeButton.isEnabled = !importing && hasSelection
        removePackButton.isHidden = selection?.pack == nil || count > 1
        removePackButton.isEnabled = !importing && selection?.pack != nil && count == 1
        useButton.isEnabled = hasSelection

        if let singleIcon {
            color.color = singleIcon.tintHex.flatMap(HexColor.cgColor).flatMap(NSColor.init(cgColor:)) ?? .black
        } else {
            color.color = .black
        }

        if count > 1 {
            removeButton.title = "\(String(localized: "Remove")) (\(count))"
            useButton.title = "\(String(localized: "Use Icon")) (\(count))"
        } else {
            removeButton.title = String(localized: "Remove")
            useButton.title = String(localized: "Use Icon")
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard canImport, nameEdit == nil, filtered.indices.contains(row) else { return nil }
        let item = NSPasteboardItem()
        item.setString(filtered[row].icon.id.uuidString, forType: Self.rowDragType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard canImport else { return [] }
        if !draggedIconIDs(from: info, in: tableView).isEmpty {
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }
        guard !MarkerImportInput.fileURLs(from: info.draggingPasteboard).isEmpty else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let draggedIDs = draggedIconIDs(from: info, in: tableView)
        if !draggedIDs.isEmpty {
            return moveIcons(draggedIDs, toFilteredRow: row)
        }
        let urls = MarkerImportInput.fileURLs(from: info.draggingPasteboard)
        return !urls.isEmpty && submit(.files(urls))
    }

    private func draggedIconIDs(from info: any NSDraggingInfo, in tableView: NSTableView) -> [UUID] {
        guard info.draggingSource as? NSTableView === tableView,
              let items = info.draggingPasteboard.pasteboardItems else { return [] }
        return items.compactMap { $0.string(forType: Self.rowDragType).flatMap(UUID.init(uuidString:)) }
    }

    private func moveIcons(_ draggedIDs: [UUID], toFilteredRow row: Int) -> Bool {
        guard canImport else { return false }
        let draggedSet = Set(draggedIDs)
        let movingFiltered = filtered.filter { draggedSet.contains($0.icon.id) }
        guard !movingFiltered.isEmpty else { return false }

        let clampedRow = min(max(0, row), filtered.count)
        let beforeCount = filtered.prefix(clampedRow).filter { !draggedSet.contains($0.icon.id) }.count
        let remainingFiltered = filtered.filter { !draggedSet.contains($0.icon.id) }
        let reorderedFiltered = Array(remainingFiltered.prefix(beforeCount))
            + movingFiltered
            + Array(remainingFiltered.dropFirst(beforeCount))
        guard reorderedFiltered.map(\.icon.id) != filtered.map(\.icon.id) else { return false }

        let target: MarkerIconLibrary.MoveTarget
        if beforeCount < remainingFiltered.count {
            target = .before(remainingFiltered[beforeCount].icon.id)
        } else if let last = remainingFiltered.last {
            target = .after(last.icon.id)
        } else {
            return false
        }

        do {
            let (moved, updated) = try SharedMarkerFolder.update { library in
                let moved = library.moveIcons(draggedIDs, to: target)
                return (moved, library.entries)
            }
            guard moved else { return false }
            icons = updated
            MarkerPaletteUsage.updateLibrary(icons)
            filter(select: draggedSet)
            return true
        } catch {
            showLibraryError(error)
            return false
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("MarkerIconCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView) ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let image = NSImageView()
            image.imageScaling = .scaleProportionallyDown
            image.wantsLayer = true
            image.layer?.backgroundColor = NSColor(white: 0.68, alpha: 1).cgColor
            image.layer?.cornerRadius = 4
            let label = NSTextField(labelWithString: "")
            label.focusRingType = .none
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = true
            label.delegate = self
            let row = NSStackView(views: [image, label])
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(row)
            cell.imageView = image
            cell.textField = label
            NSLayoutConstraint.activate([
                image.widthAnchor.constraint(equalToConstant: 22),
                image.heightAnchor.constraint(equalToConstant: 22),
                row.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
                row.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -5),
                row.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }()
        let entry = filtered[row]
        let icon = entry.icon
        cell.textField?.stringValue = entry.pack.map { "\(icon.name) · \($0.name)" } ?? icon.name
        cell.imageView?.image = icon.image().map { NSImage(cgImage: $0, size: NSSize(width: 17, height: 17)) }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        color.deactivate()
        updateControls()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as? NSSearchField === search else { return }
        filter(select: Set(selectedEntries.map(\.icon.id)))
    }

    @objc private func editIconName() {
        let row = table.clickedRow
        guard canImport, nameEdit == nil, filtered.indices.contains(row),
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
              let field = cell.textField else { return }

        let entry = filtered[row]
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        nameEdit = (entry, field, field.stringValue)
        useButton.keyEquivalent = ""
        field.stringValue = entry.icon.name
        field.isEditable = true
        field.selectText(nil)
        if field.currentEditor() == nil { resetNameField() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard let edit = nameEdit, control === edit.field, let window else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            textView.string = edit.entry.icon.name
        case #selector(NSResponder.insertNewline(_:)):
            break
        default:
            return false
        }
        return window.makeFirstResponder(table)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let edit = nameEdit, notification.object as? NSTextField === edit.field else { return }
        let name = edit.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        resetNameField()
        guard !name.isEmpty, name != edit.entry.icon.name else { return }

        let id = edit.entry.icon.id
        do {
            icons = try SharedMarkerFolder.update { library in
                library.renameIcon(id: id, to: name)
                return library.entries
            }
            if let row = filtered.firstIndex(where: { $0.icon.id == id }),
               let updated = icons.first(where: { $0.icon.id == id }) {
                filtered[row] = updated
            }
            MarkerPaletteUsage.updateLibrary(icons)
            // Reload after AppKit has finished removing the field editor from the row.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.nameEdit == nil else { return }
                self.filter(select: Set(self.selectedEntries.map(\.icon.id)))
            }
        } catch {
            DispatchQueue.main.async { [weak self] in self?.showLibraryError(error) }
        }
    }

    private func resetNameField() {
        guard let edit = nameEdit else { return }
        nameEdit = nil
        edit.field.isEditable = false
        edit.field.isSelectable = false
        edit.field.stringValue = edit.displayName
        useButton.keyEquivalent = "\r"
    }

    @objc private func showSVGPopover(_ sender: NSButton) {
        guard canImport else { return }
        if let popover = svgPopover, popover.isShown {
            popover.close()
            return
        }
        let controller = MarkerSVGEntryViewController { [weak self] data in
            self?.submit(.svg(data)) ?? false
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = controller
        popover.contentViewController = controller
        svgPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func importIcons() {
        guard canImport, let window else { return }
        svgPopover?.close()
        let picker = NSOpenPanel()
        picker.title = String(localized: "Import Icons")
        picker.allowedContentTypes = [.svg, .zip, .png, .jpeg, .webP]
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            self.startImport(.files(picker.urls))
        }
    }

    @objc func pasteSVG() {
        guard case let .svg(data)? = MarkerImportInput.read(from: .general) else {
            NSSound.beep()
            return
        }
        submit(.svg(data))
    }

    @discardableResult
    func submit(_ input: MarkerImportInput) -> Bool {
        guard canImport else { return false }
        svgPopover?.close()
        startImport(input)
        return true
    }

    private var canImport: Bool { !importing && window?.attachedSheet == nil }

    private func startImport(_ input: MarkerImportInput) {
        guard !importing else { return }
        if nameEdit != nil { window?.makeFirstResponder(table) }
        importing = true
        status.stringValue = String(localized: "Importing icons…")
        status.isHidden = false
        updateControls()
        Task { await finishImport(input) }
    }

    private func finishImport(_ input: MarkerImportInput) async {
        DiagnosticLogStore.shared.record(.action, "Import Marker Icons")
        do {
            let (added, skipped, firstID) = try await Task.detached(priority: .userInitiated) {
                let batches = try MarkerIconImporter.load(input)
                let skipped = batches.reduce(0) { $0 + $1.skipped }
                guard batches.contains(where: { !$0.icons.isEmpty }) else { return (0, skipped, nil as UUID?) }
                let (added, firstID) = try SharedMarkerFolder.update { library in
                    var added = 0
                    var firstID: UUID?
                    for batch in batches.reversed() where !batch.icons.isEmpty {
                        let count = library.add(batch.icons, packName: batch.packName)
                        if count > 0 {
                            added += count
                            firstID = library.entries.first?.icon.id
                        }
                    }
                    return (added, firstID)
                }
                return (added, skipped, firstID)
            }.value
            DiagnosticLogStore.shared.record(.completed, "Import Marker Icons")
            importing = false
            if added > 0 { search.stringValue = "" }
            reload(select: firstID, message: String(localized: "Imported \(added) icons. Skipped \(skipped) unsupported files."))
        } catch {
            DiagnosticLogStore.shared.record(.failure, "Import Marker Icons", error: error)
            importing = false
            reload()
            showLibraryError(error)
        }
    }

    @objc private func changeColor() {
        guard let rgb = color.color.usingColorSpace(.sRGB) else { return }
        let hex = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                         Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        setTint(hex)
    }

    @objc private func resetColor() { setTint(nil) }

    private func setTint(_ hex: String?) {
        guard !importing, var entry = selection, hex != entry.icon.tintHex else { return }
        entry.icon.tintHex = hex
        do {
            try SharedMarkerFolder.update { $0.setTint(hex, for: entry.icon.id) }
            let row = table.selectedRow
            filtered[row] = entry
            if let index = icons.firstIndex(where: { $0.icon.id == entry.icon.id }) { icons[index] = entry }
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            originalButton.isEnabled = hex != nil
            MarkerPaletteUsage.updateLibrary(icons)
        } catch {
            showLibraryError(error)
        }
    }

    @objc private func removeIcon() {
        let entries = selectedEntries
        guard !importing, !entries.isEmpty else { return }
        let ids = Set(entries.map(\.icon.id))
        do {
            try SharedMarkerFolder.update { library in
                for id in ids {
                    library.removeIcon(id: id)
                }
            }
            reload()
        } catch {
            showLibraryError(error)
        }
    }

    @objc private func removePack() {
        guard !importing, let window, let pack = selection?.pack else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove Icon Pack")
        alert.informativeText = String(localized: "Remove all icons in “\(pack.name)” from the library? Icons already placed on maps will stay.")
        let remove = alert.addButton(withTitle: String(localized: "Remove"))
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\r"
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                try SharedMarkerFolder.update { $0.removePack(id: pack.id) }
                self.reload()
            } catch {
                self.showLibraryError(error)
            }
        }
    }

    @objc private func useIcon() {
        if nameEdit != nil { window?.makeFirstResponder(table) }
        let entries = selectedEntries
        guard !entries.isEmpty else { return }
        let iconsToUse = entries.map(\.icon)
        let apply = onUse
        onUse = nil
        close()
        for icon in iconsToUse.reversed() {
            MarkerPaletteUsage.record(.custom(icon.id), icon: icon)
        }
        for icon in iconsToUse {
            apply?(icon)
        }
    }

    private func showLibraryError(_ error: Error) {
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}

// MARK: - Helper Views & Controllers

final class CircleColorWell: NSView {
    static let diameter: CGFloat = 22

    let well = NSColorWell(style: .minimal)
    private let swatchView = CircleSwatchView()

    var color: NSColor {
        get { well.color }
        set {
            well.color = newValue
            swatchView.color = newValue
            swatchView.needsDisplay = true
        }
    }

    var isEnabled: Bool {
        get { well.isEnabled }
        set {
            well.isEnabled = newValue
            swatchView.isEnabled = newValue
            swatchView.alphaValue = newValue ? 1 : 0.4
        }
    }

    var target: AnyObject? {
        get { well.target }
        set { well.target = newValue }
    }

    var action: Selector? {
        get { well.action }
        set { well.action = newValue }
    }

    override var toolTip: String? {
        get { super.toolTip }
        set {
            super.toolTip = newValue
            well.toolTip = newValue
        }
    }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        well.translatesAutoresizingMaskIntoConstraints = false
        well.alphaValue = 0.015
        well.isContinuous = false

        swatchView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(well)
        addSubview(swatchView, positioned: .above, relativeTo: well)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.diameter),
            heightAnchor.constraint(equalToConstant: Self.diameter),
            well.leadingAnchor.constraint(equalTo: leadingAnchor),
            well.trailingAnchor.constraint(equalTo: trailingAnchor),
            well.topAnchor.constraint(equalTo: topAnchor),
            well.bottomAnchor.constraint(equalTo: bottomAnchor),
            swatchView.leadingAnchor.constraint(equalTo: leadingAnchor),
            swatchView.trailingAnchor.constraint(equalTo: trailingAnchor),
            swatchView.topAnchor.constraint(equalTo: topAnchor),
            swatchView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func deactivate() {
        if well.isActive { well.deactivate() }
    }
}

private final class CircleSwatchView: NSView {
    var color: NSColor = .black
    var isEnabled: Bool = true

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let discRect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(ovalIn: discRect)
        color.setFill()
        path.fill()

        let rim = NSColor.separatorColor
        rim.setStroke()
        path.lineWidth = 1.0
        path.stroke()
    }
}

final class MarkerLibraryTableView: NSTableView {
    var onDelete: (() -> Void)?
    var onPaste: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.charactersIgnoringModifiers == String(Character(UnicodeScalar(NSDeleteCharacter)!)) {
            onDelete?()
            return
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "v" {
            onPaste?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class MarkerSVGEntryViewController: NSViewController, NSTextViewDelegate, NSPopoverDelegate {
    private let submit: (Data) -> Bool
    private let editor = NSTextView()
    private let importButton = NSButton()
    private let message = NSTextField(labelWithString: "")

    init(submit: @escaping (Data) -> Bool) {
        self.submit = submit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let title = String(localized: "Paste SVG Code")
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 336, height: 144))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.focusRingType = .none
        editor.frame = scroll.contentView.bounds
        editor.focusRingType = .none
        editor.autoresizingMask = [.width]
        editor.isVerticallyResizable = true
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.textContainer?.widthTracksTextView = true
        editor.setAccessibilityLabel(title)
        editor.delegate = self
        scroll.documentView = editor

        importButton.title = String(localized: "Save")
        importButton.bezelStyle = .rounded
        importButton.target = self
        importButton.action = #selector(importCode)
        importButton.isEnabled = false
        importButton.keyEquivalent = "\r"
        importButton.keyEquivalentModifierMask = .command
        importButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        message.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        message.textColor = .systemRed
        message.lineBreakMode = .byTruncatingTail
        message.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let actions = NSView()
        message.translatesAutoresizingMaskIntoConstraints = false
        importButton.translatesAutoresizingMaskIntoConstraints = false
        actions.addSubview(message)
        actions.addSubview(importButton)
        let content = NSStackView(views: [label, scroll, actions])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 360),
            scroll.heightAnchor.constraint(equalToConstant: 144),
            scroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24),
            actions.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            message.leadingAnchor.constraint(equalTo: actions.leadingAnchor),
            message.centerYAnchor.constraint(equalTo: importButton.centerYAnchor),
            message.trailingAnchor.constraint(lessThanOrEqualTo: importButton.leadingAnchor, constant: -8),
            importButton.topAnchor.constraint(equalTo: actions.topAnchor),
            importButton.bottomAnchor.constraint(equalTo: actions.bottomAnchor),
            importButton.trailingAnchor.constraint(equalTo: actions.trailingAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width: 360, height: content.fittingSize.height)
        view = content
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        focusEditor()
        DispatchQueue.main.async { [weak self] in
            self?.focusEditor()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        focusEditor()
    }

    private func focusEditor() {
        guard let window = view.window else { return }
        view.layoutSubtreeIfNeeded()
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }
        if !window.isKeyWindow {
            window.makeKey()
        }
        if window.firstResponder !== editor {
            window.makeFirstResponder(editor)
        }
        editor.updateInsertionPointStateAndRestartTimer(true)
    }

    func textDidChange(_ notification: Notification) {
        message.stringValue = ""
        importButton.isEnabled = !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @objc private func importCode() {
        let code = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard importButton.isEnabled, !code.isEmpty else { return }
        guard code.utf8.count <= MarkerImportInput.svgSizeLimit,
              let data = StaticMarkerSVG.normalizedData(Data(code.utf8)) else {
            message.stringValue = String(localized: "Enter valid, supported SVG code.")
            return
        }
        if !submit(data) { NSSound.beep() }
    }
}
