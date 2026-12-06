import AppKit
import MindKit

/// Puts the visual marker panel beside a selected marker without adding views to every topic.
@MainActor
final class TopicMarkerPopover: NSObject {
    private let popover = NSPopover()
    private let markerGridStack = NSStackView()
    private static let columns = 11
    private let customHeader = NSTextField(labelWithString: "")
    private let customGrid = NSStackView()
    private let customScroll = NSScrollView()
    private let customSection = NSStackView()
    private var customHeight: NSLayoutConstraint?
    private var activeTopic: Topic?
    private var activeMarkerIndex: Int?
    private var embeddedIcons: [ImportedMarkerIcon] = []
    private let delete = ChromeCapsuleButton()
    private var chrome: CanvasChrome?
    private var currentMarker: Marker?
    private var onChange: ((Marker?, ImportedMarkerIcon?) -> Void)?

    override init() {
        super.init()

        markerGridStack.orientation = .vertical
        markerGridStack.alignment = .leading
        markerGridStack.spacing = 6

        customHeader.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        customGrid.orientation = .vertical
        customGrid.alignment = .leading
        customGrid.spacing = MarkerButton.spacing
        customScroll.drawsBackground = false
        customScroll.hasVerticalScroller = true
        customScroll.scrollerStyle = .overlay
        customScroll.documentView = customGrid
        customSection.orientation = .vertical
        customSection.alignment = .leading
        customSection.spacing = 5
        customSection.addArrangedSubview(customHeader)
        customSection.addArrangedSubview(customScroll)
        let gridWidth = CGFloat(Self.columns) * (MarkerButton.side + MarkerButton.spacing) - MarkerButton.spacing
        customScroll.widthAnchor.constraint(equalToConstant: gridWidth).isActive = true
        let height = customScroll.heightAnchor.constraint(equalToConstant: MarkerButton.side)
        height.priority = .defaultHigh
        height.isActive = true
        customHeight = height
        customSection.isHidden = true

        delete.target = self
        delete.action = #selector(deleteMarker(_:))
        delete.keyEquivalent = "\u{08}"
        delete.keyEquivalentModifierMask = []
        delete.refusesFirstResponder = true
        delete.focusRingType = .none

        let actions = NSStackView(views: [NSView(), delete])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = PageLayout.spacing

        let controls = NSStackView(views: [markerGridStack, customSection, actions])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = PageLayout.spacing
        controls.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.wantsLayer = true
        content.addSubview(controls)
        NSLayoutConstraint.activate([
            actions.widthAnchor.constraint(equalTo: controls.widthAnchor),
            controls.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: PageLayout.insets.left),
            controls.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -PageLayout.insets.right),
            controls.topAnchor.constraint(equalTo: content.topAnchor, constant: PageLayout.insets.top),
            controls.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -PageLayout.insets.bottom)
        ])

        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.behavior = .transient
        reloadLanguage()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshCustomIcons),
                                               name: MarkerPaletteUsage.didChange, object: nil)
    }

    func reloadLanguage() {
        customHeader.stringValue = String(localized: "Custom Icons")
        delete.title = String(localized: "Delete Marker")
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        popover.contentViewController?.view.layer?.backgroundColor = chrome.panel.cgColor
        customHeader.textColor = chrome.secondaryText
        delete.applyChrome(chrome)
        for case let row as NSStackView in markerGridStack.arrangedSubviews + customGrid.arrangedSubviews {
            for case let button as MarkerButton in row.arrangedSubviews {
                button.applyChrome(chrome)
            }
        }
    }

    func show(for topic: Topic, at index: Int, embeddedIcons: [ImportedMarkerIcon], relativeTo rect: CGRect, in view: NSView,
              onChange: @escaping (Marker?, ImportedMarkerIcon?) -> Void) {
        guard topic.markers.indices.contains(index), view.window != nil else { return }
        let current = topic.markers[index]
        currentMarker = current
        activeTopic = topic
        activeMarkerIndex = index
        self.embeddedIcons = embeddedIcons
        self.onChange = onChange

        rebuildMarkerPalette(for: topic, at: index, current: current)
        refreshCustomIcons()
        MarkerPaletteUsage.loadLibraryIfNeeded()
        popover.appearance = view.effectiveAppearance
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    func close() {
        currentMarker = nil
        activeTopic = nil
        activeMarkerIndex = nil
        embeddedIcons = []
        onChange = nil
        popover.close()
    }

    @objc private func refreshCustomIcons() {
        guard let topic = activeTopic, let index = activeMarkerIndex else { return }
        var seen: Set<IconAppearance> = []
        let icons = (embeddedIcons + MarkerPaletteUsage.libraryIcons).filter { seen.insert(IconAppearance($0)).inserted }
        for row in customGrid.arrangedSubviews {
            customGrid.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        let used = Set(topic.markers.enumerated().compactMap { entry -> IconAppearance? in
            guard entry.offset != index, case .custom(let id) = entry.element else { return nil }
            return embeddedIcons.first { $0.id == id }.map(IconAppearance.init)
        })
        let activeIcon = embeddedIcons.first { Marker.custom($0.id) == currentMarker }.map(IconAppearance.init)
        for start in stride(from: 0, to: icons.count, by: Self.columns) {
            let buttons = icons[start..<min(start + Self.columns, icons.count)].map { icon in
                let button = MarkerButton(marker: .custom(icon.id), icon: icon, target: self, action: #selector(selectMarker(_:)))
                button.refusesFirstResponder = true
                button.focusRingType = .none
                if let chrome { button.applyChrome(chrome) }
                let appearance = IconAppearance(icon)
                button.setSelected(appearance == activeIcon)
                button.isEnabled = !used.contains(appearance)
                return button
            }
            let row = NSStackView(views: buttons)
            row.spacing = MarkerButton.spacing
            customGrid.addArrangedSubview(row)
        }
        let size = customGrid.fittingSize
        customGrid.setFrameSize(size)
        customHeight?.constant = max(MarkerButton.side, min(size.height, 2 * MarkerButton.side + MarkerButton.spacing))
        customSection.isHidden = icons.isEmpty
        let clip = customScroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: customGrid.isFlipped ? 0 : max(0, size.height - (customHeight?.constant ?? 0))))
        customScroll.reflectScrolledClipView(clip)
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
        popover.contentSize = popover.contentViewController?.view.fittingSize ?? .zero
    }

    private struct IconAppearance: Hashable {
        let name: String
        let tint: String?
        let png: Data

        init(_ icon: ImportedMarkerIcon) {
            name = icon.name
            tint = icon.tintHex
            png = icon.pngData
        }
    }

    private func rebuildMarkerPalette(for topic: Topic, at index: Int, current: Marker) {
        for view in markerGridStack.arrangedSubviews {
            markerGridStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let columns = Self.columns
        for group in TopicMarkerGroup.allCases {
            let markers = group.markers.filter { $0 == current || !MarkerInspectorView.isPresetMarkerHidden($0) }
            guard !markers.isEmpty else { continue }
            for start in stride(from: 0, to: markers.count, by: columns) {
                let buttons = markers[start..<min(start + columns, markers.count)].map { marker in
                    let button = MarkerButton(marker: marker, target: self, action: #selector(selectMarker(_:)))
                    button.refusesFirstResponder = true
                    button.focusRingType = .none
                    if let chrome { button.applyChrome(chrome) }
                    let isCurrent = (marker == current)
                    button.setSelected(isCurrent)
                    button.isEnabled = isCurrent || topic.canReplaceMarker(at: index, with: marker)
                    return button
                }
                let row = NSStackView(views: buttons)
                row.spacing = MarkerButton.spacing
                markerGridStack.addArrangedSubview(row)
            }
        }
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
    }

    @objc private func selectMarker(_ sender: MarkerButton) {
        if sender.state == .off, sender.marker == currentMarker {
            onChange?(nil, nil)
        } else if let icon = sender.importedIcon {
            onChange?(nil, icon)
        } else {
            onChange?(sender.marker, nil)
        }
    }

    @objc private func deleteMarker(_ sender: Any?) {
        onChange?(nil, nil)
    }
}
