import AppKit
import MindKit

/// Destructive footer action button with hover/press feedback that adapts cleanly across light and dark themes.
private final class MarkerDeleteButton: NSButton {
    private var isHovered = false {
        didSet {
            if oldValue != isHovered { needsDisplay = true }
        }
    }
    private var trackingArea: NSTrackingArea?

    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .regularSquare
        controlSize = .small
        font = .systemFont(ofSize: 12, weight: .medium)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let titleFont = font ?? .systemFont(ofSize: 12, weight: .medium)
        let titleWidth = (title as NSString).size(withAttributes: [.font: titleFont]).width
        return NSSize(width: ceil(titleWidth) + 40, height: 28)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isHovered = false
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let tint = NSColor.systemRed

            let fillAlpha: CGFloat
            let borderAlpha: CGFloat
            if isHighlighted && isEnabled {
                fillAlpha = isDark ? 0.30 : 0.20
                borderAlpha = isDark ? 0.44 : 0.34
            } else if isHovered && isEnabled {
                fillAlpha = isDark ? 0.22 : 0.14
                borderAlpha = isDark ? 0.38 : 0.28
            } else {
                fillAlpha = isDark ? 0.14 : 0.08
                borderAlpha = isDark ? 0.28 : 0.20
            }

            let radius: CGFloat = 7
            let trackPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
            tint.withAlphaComponent(fillAlpha).setFill()
            trackPath.fill()

            let borderRect = bounds.insetBy(dx: 0.25, dy: 0.25)
            let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: radius - 0.25, yRadius: radius - 0.25)
            borderPath.lineWidth = 0.5
            tint.withAlphaComponent(borderAlpha).setStroke()
            borderPath.stroke()

            let titleFont = font ?? .systemFont(ofSize: 12, weight: .medium)
            let attributed = NSAttributedString(string: title, attributes: [
                .font: titleFont,
                .foregroundColor: tint
            ])
            let textSize = attributed.size()

            let iconConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
                .applying(.init(paletteColors: [tint]))
            let icon = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?
                .withSymbolConfiguration(iconConfig)
            let iconSize = icon?.size ?? .zero
            let iconGap: CGFloat = icon != nil ? 5 : 0
            let totalWidth = iconSize.width + iconGap + textSize.width
            let startX = round(bounds.midX - totalWidth / 2)

            if let icon {
                let iconRect = NSRect(
                    x: startX,
                    y: round(bounds.midY - iconSize.height / 2),
                    width: iconSize.width,
                    height: iconSize.height
                )
                icon.draw(in: iconRect)
            }

            let textRect = NSRect(
                x: startX + iconSize.width + iconGap,
                y: round(bounds.midY - textSize.height / 2),
                width: ceil(textSize.width),
                height: ceil(textSize.height)
            )
            attributed.draw(in: textRect)
        }
    }
}

/// Puts the visual marker panel beside a selected marker without adding views to every topic.
@MainActor
final class TopicMarkerPopover: NSObject {
    private static let horizontalInset: CGFloat = 14
    private static let verticalInset: CGFloat = 14
    private static let sectionSpacing: CGFloat = 12
    private static let columns = 11

    private let popover = NSPopover()
    private let content = NSView()
    private let controls = NSStackView()
    private let markerGridStack = NSStackView()
    private let customHeader = NSTextField(labelWithString: "")
    private let customGrid = NSStackView()
    private let customScroll = NSScrollView()
    private let customSection = NSStackView()
    private let footerDivider = NSView()
    private var customHeight: NSLayoutConstraint?
    private var activeTopic: Topic?
    private var activeMarkerIndex: Int?
    private var embeddedIcons: [ImportedMarkerIcon] = []
    private let delete = MarkerDeleteButton()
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
        customSection.spacing = 6
        customSection.addArrangedSubview(customHeader)
        customSection.addArrangedSubview(customScroll)
        let gridWidth = CGFloat(Self.columns) * (MarkerButton.side + MarkerButton.spacing) - MarkerButton.spacing
        customScroll.widthAnchor.constraint(equalToConstant: gridWidth).isActive = true
        let height = customScroll.heightAnchor.constraint(equalToConstant: MarkerButton.side)
        height.priority = .defaultHigh
        height.isActive = true
        customHeight = height
        customSection.isHidden = true

        footerDivider.wantsLayer = true
        footerDivider.translatesAutoresizingMaskIntoConstraints = false

        delete.target = self
        delete.action = #selector(deleteMarker(_:))
        delete.keyEquivalent = "\u{08}"
        delete.keyEquivalentModifierMask = []
        delete.refusesFirstResponder = true
        delete.focusRingType = .none
        delete.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView(views: [footerDivider, delete])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 10

        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = Self.sectionSpacing
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.addArrangedSubview(markerGridStack)
        controls.addArrangedSubview(customSection)
        controls.addArrangedSubview(footer)

        content.wantsLayer = true
        content.addSubview(controls)
        let safeArea = content.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            footer.widthAnchor.constraint(equalTo: controls.widthAnchor),
            footerDivider.widthAnchor.constraint(equalTo: footer.widthAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),
            delete.widthAnchor.constraint(equalTo: footer.widthAnchor),
            delete.heightAnchor.constraint(equalToConstant: 28),
            controls.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor, constant: Self.horizontalInset),
            controls.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor, constant: -Self.horizontalInset),
            controls.topAnchor.constraint(equalTo: safeArea.topAnchor, constant: Self.verticalInset),
            controls.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -Self.verticalInset)
        ])

        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.hasFullSizeContent = true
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
        content.layer?.backgroundColor = chrome.panel.cgColor
        customHeader.textColor = chrome.secondaryText
        footerDivider.layer?.backgroundColor = chrome.separator.withAlphaComponent(0.75).cgColor
        delete.needsDisplay = true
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
        if let chrome {
            content.layer?.backgroundColor = chrome.panel.cgColor
        }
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
        updatePopoverContentSize()
    }

    private func updatePopoverContentSize() {
        content.layoutSubtreeIfNeeded()
        let controlsSize = controls.fittingSize
        popover.contentSize = NSSize(
            width: controlsSize.width + Self.horizontalInset * 2,
            height: controlsSize.height + Self.verticalInset * 2
        )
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
