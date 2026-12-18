import AppKit
import MindKit

/// The document's marker palette, including its shared custom icons.
final class MarkerInspectorView: NSView {
    private static let inset: CGFloat = 16
    private static let columns = 9
    private static let buttonSide: CGFloat = 26
    private static let buttonSpacing: CGFloat = 6
    private static let customPageSize = 2 * columns
    private static let hiddenMarkersKey = "MapletHiddenPresetMarkers"
    private static var hiddenMarkers = Set(
        (try? JSONDecoder().decode([Marker].self, from: UserDefaults.standard.data(forKey: hiddenMarkersKey) ?? Data())) ?? []
    )

    static func isPresetMarkerHidden(_ marker: Marker) -> Bool {
        hiddenMarkers.contains(marker)
    }

    private weak var canvas: MindrrCanvasView?
    private var chrome: CanvasChrome?
    private let titleLabel = NSTextField(labelWithString: String(localized: "Topic Markers"))
    private let clearButton = NSButton()
    private let frequentRow = NSStackView()
    private let frequentSection = NSStackView()
    private let customGrid = NSStackView()
    private let editButton = NSButton()
    private let showMoreButton = ChromeCapsuleButton()
    private var groups: [(group: TopicMarkerGroup, section: NSStackView, grid: NSStackView)] = []
    private var sectionLabels: [NSTextField] = []
    private var displayedHiddenMarkers = Set<Marker>()
    private var displayedCustomIcons: [ImportedMarkerIcon] = []
    private var customLimit = MarkerInspectorView.customPageSize

    init() {
        super.init(frame: .zero)
        setupViews()
        rebuildPresetGroups()
        refreshFrequentMarkers()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshFrequentMarkers),
                                               name: MarkerPaletteUsage.didChange, object: nil)
        MarkerPaletteUsage.loadLibraryIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let clearLabel = String(localized: "Clear Markers")
        clearButton.title = ""
        clearButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: clearLabel)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        clearButton.imagePosition = .imageOnly
        clearButton.isBordered = false
        clearButton.toolTip = clearLabel
        clearButton.setAccessibilityLabel(clearLabel)
        clearButton.target = self
        clearButton.action = #selector(clearMarkers(_:))
        NSLayoutConstraint.activate([
            clearButton.widthAnchor.constraint(equalToConstant: 22),
            clearButton.heightAnchor.constraint(equalToConstant: 22)
        ])
        let header = NSStackView(views: [titleLabel, clearButton])
        header.alignment = .centerY
        header.spacing = 3

        configureColumn(frequentSection)
        frequentRow.spacing = Self.buttonSpacing
        frequentSection.addArrangedSubview(sectionLabel(String(localized: "Frequently Used")))
        frequentSection.addArrangedSubview(frequentRow)

        let content = NSStackView(views: [header, frequentSection])
        configureColumn(content, spacing: 16)
        header.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor).isActive = true

        for group in TopicMarkerGroup.allCases {
            let grid = NSStackView()
            configureColumn(grid)
            let section = NSStackView(views: [sectionLabel(group.title), grid])
            configureColumn(section)
            groups.append((group, section, grid))
            content.addArrangedSubview(section)
        }

        let customSection = makeCustomSection()
        content.addArrangedSubview(customSection)
        customSection.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let dropTarget = MarkerDropView(content: content) { [weak self] input in
            guard let canvas = self?.canvas else { return false }
            canvas.openMarkerLibrary()
            return MarkerLibraryPanel.shared.submit(input)
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        let document = InspectorDocumentView()
        scroll.documentView = document
        addSubview(scroll)
        document.addSubview(dropTarget)

        for view in [scroll, document, dropTarget] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            dropTarget.topAnchor.constraint(equalTo: document.topAnchor, constant: Self.inset),
            dropTarget.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -Self.inset),
            dropTarget.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Self.inset),
            dropTarget.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Self.inset)
        ])
    }

    private func makeCustomSection() -> NSStackView {
        let title = sectionLabel(String(localized: "Custom Icons Section", defaultValue: "Custom Icons"))
        let editLabel = String(localized: "Edit Custom Icons")
        editButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: editLabel)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        editButton.imagePosition = .imageOnly
        editButton.isBordered = false
        editButton.target = self
        editButton.action = #selector(openMarkerLibrary)
        editButton.toolTip = editLabel
        editButton.setAccessibilityLabel(editLabel)
        editButton.widthAnchor.constraint(equalToConstant: Self.buttonSide).isActive = true
        editButton.heightAnchor.constraint(equalToConstant: Self.buttonSide).isActive = true
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Paste SVG Code"),
                     action: #selector(pasteMarkerSVG), keyEquivalent: "").target = self
        menu.addItem(withTitle: String(localized: "Restore Built-In Icons"),
                     action: #selector(restorePresetMarkers), keyEquivalent: "").target = self
        editButton.menu = menu

        let header = trailingActionRow(title, action: editButton)
        configureColumn(customGrid)
        showMoreButton.title = String(localized: "Show More")
        showMoreButton.target = self
        showMoreButton.action = #selector(showMoreCustomIcons)
        let section = NSStackView(views: [header, customGrid, showMoreButton])
        configureColumn(section)
        header.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func trailingActionRow(_ label: NSTextField, action: NSButton) -> NSStackView {
        let row = NSStackView(views: [label, NSView(), action])
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func configureColumn(_ stack: NSStackView, spacing: CGFloat = buttonSpacing) {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
    }

    private func sectionLabel(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        sectionLabels.append(label)
        return label
    }

    private func rebuildPresetGroups() {
        displayedHiddenMarkers = Self.hiddenMarkers
        for (group, section, grid) in groups {
            let markers = group.markers.filter { !displayedHiddenMarkers.contains($0) }
            clear(grid)
            addRows(markers.map { makeButton($0) }, to: grid)
            section.isHidden = markers.isEmpty
        }
    }

    private func clear(_ stack: NSStackView) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func addRows(_ buttons: [MarkerButton], to grid: NSStackView) {
        for start in stride(from: 0, to: buttons.count, by: Self.columns) {
            let end = min(start + Self.columns, buttons.count)
            let row = NSStackView(views: Array(buttons[start..<end]))
            row.spacing = Self.buttonSpacing
            grid.addArrangedSubview(row)
        }
    }

    private func makeButton(_ marker: Marker, icon: ImportedMarkerIcon? = nil, allowsHiding: Bool = true) -> MarkerButton {
        let button = MarkerButton(marker: marker, icon: icon, side: Self.buttonSide,
                                  target: self, action: #selector(markerClicked(_:)))
        if allowsHiding {
            let menu = NSMenu()
            let item = menu.addItem(withTitle: String(localized: "Remove from Panel"),
                                    action: #selector(hidePresetMarker(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = marker
            button.menu = menu
        }
        if let chrome { button.applyChrome(chrome) }
        return button
    }

    @objc private func refreshFrequentMarkers() {
        clear(frequentRow)
        let frequent = MarkerPaletteUsage.mostUsed(excluding: Self.hiddenMarkers, limit: Self.columns)
        frequentSection.isHidden = frequent.isEmpty
        for (marker, icon) in frequent {
            frequentRow.addArrangedSubview(makeButton(marker, icon: icon))
        }
        updateSelection()
    }

    private var markerButtons: [MarkerButton] {
        let rows = (groups.map(\.grid) + [customGrid])
            .flatMap { $0.arrangedSubviews.compactMap { $0 as? NSStackView } }
        return (rows + [frequentRow]).flatMap { $0.arrangedSubviews.compactMap { $0 as? MarkerButton } }
    }

    private var selectedMarkers: [Marker] {
        guard let canvas else { return [] }
        if let marker = canvas.selectedMarkerValue { return [marker] }
        guard let id = canvas.primarySelectedTopicID else { return [] }
        return canvas.sheet.topic(withID: id)?.markers ?? []
    }

    private struct NamedArtworkKey: Hashable {
        let name: String
        let artwork: ImportedMarkerIcon.ArtworkKey
        init(_ icon: ImportedMarkerIcon) {
            self.name = icon.name
            self.artwork = icon.artworkKey
        }
    }

    private func updateSelection() {
        let selected = selectedMarkers
        let active = selected.compactMap { marker -> ImportedMarkerIcon? in
            guard case .custom(let id) = marker else { return nil }
            return canvas?.sheet.markerIcons?[id]
        }
        let activeKeys = Set(active.map(NamedArtworkKey.init))
        let available = active + MarkerPaletteUsage.libraryIcons.filter { icon in
            !activeKeys.contains(NamedArtworkKey(icon))
        }
        let displayed = Array(available.prefix(customLimit))
        customGrid.isHidden = displayed.isEmpty
        showMoreButton.isHidden = available.count <= displayed.count
        if displayed != displayedCustomIcons {
            displayedCustomIcons = displayed
            clear(customGrid)
            addRows(displayed.map { makeButton(.custom($0.id), icon: $0, allowsHiding: false) }, to: customGrid)
        }
        for button in markerButtons {
            if let icon = button.importedIcon {
                button.setSelected(activeKeys.contains(NamedArtworkKey(icon)))
            } else {
                button.setSelected(selected.contains(button.marker))
            }
        }
    }

    func update(canvas: MindrrCanvasView?) {
        self.canvas = canvas
        if displayedHiddenMarkers != Self.hiddenMarkers {
            rebuildPresetGroups()
            refreshFrequentMarkers()
        } else {
            updateSelection()
        }
        if let canvas {
            clearButton.isEnabled = canvas.hasMarkersToClear
        } else {
            clearButton.isEnabled = false
        }
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        titleLabel.textColor = chrome.text
        for label in sectionLabels { label.textColor = chrome.secondaryText }
        editButton.contentTintColor = chrome.secondaryText
        clearButton.contentTintColor = chrome.secondaryText
        showMoreButton.applyChrome(chrome)
        for button in markerButtons { button.applyChrome(chrome) }
    }

    @objc private func markerClicked(_ sender: MarkerButton) {
        if let canvas, !canvas.selectedTopicIDs.isEmpty || canvas.selectedMarkerValue != nil {
            if let icon = sender.importedIcon {
                canvas.applyLibraryMarker(icon)
            } else {
                canvas.toggleMarker(sender.marker)
            }
        }
        update(canvas: canvas)
    }

    @objc private func clearMarkers(_ sender: NSButton) {
        canvas?.clearMarkers(sender)
        update(canvas: canvas)
    }

    @objc private func showMoreCustomIcons() {
        customLimit += Self.customPageSize
        updateSelection()
    }

    @objc private func openMarkerLibrary() {
        let libraryIDs = Set(MarkerPaletteUsage.libraryIcons.map(\.id))
        let iconID = selectedMarkers.lazy.compactMap { marker -> UUID? in
            guard case .custom(let id) = marker, libraryIDs.contains(id) else { return nil }
            return id
        }.first
        canvas?.openMarkerLibrary(selecting: iconID)
    }

    @objc private func pasteMarkerSVG() {
        guard let canvas else { return }
        canvas.openMarkerLibrary()
        MarkerLibraryPanel.shared.pasteSVG()
    }

    @objc private func hidePresetMarker(_ sender: NSMenuItem) {
        guard let marker = sender.representedObject as? Marker else { return }
        Self.hiddenMarkers.insert(marker)
        MarkerPaletteUsage.remove(marker)
        savePresetVisibility()
    }

    @objc private func restorePresetMarkers() {
        Self.hiddenMarkers.removeAll()
        savePresetVisibility()
    }

    private func savePresetVisibility() {
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(Self.hiddenMarkers)), forKey: Self.hiddenMarkersKey)
        update(canvas: canvas)
    }
}
