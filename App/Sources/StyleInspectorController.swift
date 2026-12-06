import AppKit
import MindKit

/// Circular color swatch with an adaptive contrast rim and concentric selection ring.
final class InspectorColorSwatch: NSButton {
    static let diameter: CGFloat = 18
    static let spacing: CGFloat = 4

    let hex: String?
    private var chrome: CanvasChrome?
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    init(name: String, hex: String?) {
        self.hex = hex
        super.init(frame: .zero)
        title = ""
        toolTip = name
        setAccessibilityLabel(name)
        setButtonType(.pushOnPushOff)
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.diameter),
            heightAnchor.constraint(equalToConstant: Self.diameter)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        let isSelected = (state == .on)
        let alpha: CGFloat = isEnabled ? 1.0 : 0.45
        let diameter = min(Self.diameter, bounds.width, bounds.height)
        let circleBounds = NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )

        if isSelected {
            let ringRect = circleBounds.insetBy(dx: 0.75, dy: 0.75)
            let ringPath = NSBezierPath(ovalIn: ringRect)
            ringPath.lineWidth = 1.5
            let ringColor = (chrome?.accent ?? .controlAccentColor).withAlphaComponent(alpha)
            ringColor.setStroke()
            ringPath.stroke()
        }

        let discInset: CGFloat = isSelected ? 3.25 : 1
        let discRect = circleBounds.insetBy(dx: discInset, dy: discInset)
        let discPath = NSBezierPath(ovalIn: discRect)

        if let hex, let cgColor = HexColor.cgColor(hex), let swatchColor = NSColor(cgColor: cgColor) {
            swatchColor.withAlphaComponent(alpha).setFill()
            discPath.fill()
        } else {
            let fill = (chrome?.control ?? .controlBackgroundColor).withAlphaComponent(alpha)
            fill.setFill()
            discPath.fill()

            let rim = (chrome?.separator ?? .separatorColor).withAlphaComponent(alpha)
            rim.setStroke()
            discPath.lineWidth = 1.0
            discPath.stroke()

            let slash = NSBezierPath()
            let r = discRect.width * 0.25
            slash.move(to: NSPoint(x: discRect.midX - r, y: discRect.midY + r))
            slash.line(to: NSPoint(x: discRect.midX + r, y: discRect.midY - r))
            slash.lineWidth = 1.5
            slash.lineCapStyle = .round
            NSColor.systemRed.withAlphaComponent(alpha).setStroke()
            slash.stroke()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        needsDisplay = true
    }

    func selectColor(_ selectedHex: String?, hasSelection: Bool = true) {
        state = hasSelection && hex?.lowercased() == selectedHex?.lowercased() ? .on : .off
        needsDisplay = true
    }
}

/// Capsule action button that adapts its surface, border, and title to the active theme chrome.
final class ChromeCapsuleButton: NSButton {
    private var chrome: CanvasChrome?
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .regularSquare
        controlSize = .small
        font = .systemFont(ofSize: 11, weight: .medium)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let titleFont = font ?? .systemFont(ofSize: 11, weight: .medium)
        let contentWidth = image?.size.width ?? (title as NSString).size(withAttributes: [.font: titleFont]).width
        return NSSize(width: ceil(contentWidth) + 24, height: CanvasSegmentedControl.minimumHeight)
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill = (isHighlighted && isEnabled)
            ? (chrome?.separator ?? .separatorColor)
            : (chrome?.control ?? .controlBackgroundColor)
        let border = chrome?.separator ?? .separatorColor
        let textColor = isEnabled
            ? (chrome?.text ?? .labelColor)
            : (chrome?.secondaryText ?? .secondaryLabelColor)

        let radius = bounds.height / 2
        let trackPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        fill.setFill()
        trackPath.fill()

        let borderRect = bounds.insetBy(dx: 0.25, dy: 0.25)
        let borderPath = NSBezierPath(roundedRect: borderRect, xRadius: borderRect.height / 2, yRadius: borderRect.height / 2)
        borderPath.lineWidth = 0.5
        border.setStroke()
        borderPath.stroke()

        if let image {
            let symbol = image.withSymbolConfiguration(.init(paletteColors: [textColor])) ?? image
            symbol.draw(in: NSRect(
                x: bounds.midX - symbol.size.width / 2,
                y: bounds.midY - symbol.size.height / 2,
                width: symbol.size.width,
                height: symbol.size.height
            ))
            return
        }

        let titleFont = font ?? .systemFont(ofSize: 11, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributed = NSAttributedString(string: title, attributes: [
            .font: titleFont,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ])
        let size = attributed.size()
        let rect = NSRect(
            x: bounds.minX + 6,
            y: round(bounds.midY - size.height / 2),
            width: max(0, bounds.width - 12),
            height: size.height
        )
        attributed.draw(in: rect)
    }
}

private final class TraitButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

/// Edits canvas appearance and topic styles alongside the map.
final class StyleInspectorView: NSView {
    private static let horizontalInset: CGFloat = 16
    private static let verticalInset: CGFloat = 20
    private static let rowSpacing: CGFloat = 12
    private static let sectionTopPadding: CGFloat = 16
    private static let columnSpacing: CGFloat = 10
    private static let labelColumnWidth: CGFloat = 84
    private var chrome: CanvasChrome?
    private var primaryHeaders: [NSTextField] = []
    private var secondaryLabels: [NSTextField] = []

    private weak var currentCanvas: MindrrCanvasView?
    private let scrollView = NSScrollView()

    // Canvas Section Controls
    private let appearanceSectionTitle = NSTextField(labelWithString: String(localized: "Appearance"))
    private let themePopup = CanvasThemePopup(drawsTrack: true)
    private let structurePopup = CanvasThemePopup(drawsTrack: true)
    private let branchSegmented = CanvasSegmentedControl()
    private let branchColorSegmented = CanvasSegmentedControl()
    private let branchSolidColorsStack = NSStackView()
    private let branchColorPicker = SpectrumColorPicker()
    private var branchColorWell: NSColorWell { branchColorPicker.well }
    private var solidColorRow: NSGridRow?

    private let themeBorderSegmented = CanvasSegmentedControl()
    private var themeBorderRow: NSGridRow?
    private let themeBorderColorsStack = NSStackView()
    private var themeBorderColorRow: NSGridRow?

    private let macaronBorderColors: [(name: String, hex: String)] = [
        ("Pink", "#F48B96"),
        ("Peach", "#F4A261"),
        ("Lemon", "#E9C46A"),
        ("Mint", "#52B788"),
        ("Blue", "#5390D9"),
        ("Purple", "#9D71E8"),
        ("Dark", "#475569"),
        ("Slate", "#1E293B")
    ]

    private let macaronBranchColors: [(name: String, hex: String)] = [
        ("Pink", "#FF8FA3"),
        ("Peach", "#FFB5A7"),
        ("Lemon", "#FCD34D"),
        ("Mint", "#6EE7B7"),
        ("Blue", "#60A5FA"),
        ("Purple", "#C084FC"),
        ("Dark", "#475569"),
        ("Slate", "#1E293B")
    ]

    // Topic Section Controls
    private let topicSectionTitle = NSTextField(labelWithString: String(localized: "Topic Style"))
    private let shapeSegmented = CanvasSegmentedControl()
    private let topicBorderSegmented = CanvasSegmentedControl()
    private let fontSizeSegmented = CanvasSegmentedControl()
    private let alignmentSegmented = CanvasSegmentedControl()
    private let boldButton = TraitButton()
    private let italicButton = TraitButton()
    private let fillColorsStack = NSStackView()
    private let borderColorsStack = NSStackView()
    private let fillColorPicker = SpectrumColorPicker()
    private var fillColorWell: NSColorWell { fillColorPicker.well }
    private let borderColorPicker = SpectrumColorPicker()
    private var borderColorWell: NSColorWell { borderColorPicker.well }

    // Topic Image Controls
    private var imageSectionRow: NSGridRow?
    private let previewImageButton = ChromeCapsuleButton()
    private let removeImageButton = ChromeCapsuleButton()
    private let imageSizeSegmented = CanvasSegmentedControl()

    private let resetStyleButton = NSButton()

    private let presetFillColors: [(name: String, hex: String?)] = [
        ("None", nil),
        ("Pink", "#FFD8DE"),
        ("Peach", "#FFE5D9"),
        ("Lemon", "#FFF3B0"),
        ("Mint", "#D8F3DC"),
        ("Blue", "#D7EDFF"),
        ("Purple", "#EBDDF9"),
        ("Cocoa", "#EFEBE9")
    ]

    private let presetBorderColors: [(name: String, hex: String?)] = [
        ("None", nil),
        ("Pink", "#F48B96"),
        ("Peach", "#F4A261"),
        ("Lemon", "#E9C46A"),
        ("Mint", "#52B788"),
        ("Blue", "#5390D9"),
        ("Purple", "#9D71E8"),
        ("Cocoa", "#6D5959")
    ]

    init() {
        super.init(frame: .zero)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        if #available(macOS 26.0, *) {
            prefersCompactControlSizeMetrics = true
        }
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        addSubview(scrollView)

        let documentView = InspectorDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        let grid = NSGridView(numberOfColumns: 1, rows: 0)
        grid.xPlacement = .fill
        grid.yPlacement = .top
        grid.rowSpacing = Self.rowSpacing
        grid.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(grid)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            grid.topAnchor.constraint(equalTo: documentView.topAnchor, constant: Self.verticalInset),
            grid.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: Self.horizontalInset),
            grid.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -Self.horizontalInset),
            grid.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -Self.verticalInset),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])

        grid.addRow(with: [appearanceSectionTitle])
        setupCanvasAppearance(in: grid)
        let topicRow = grid.addRow(with: [makeTopicHeader()])
        topicRow.topPadding = Self.sectionTopPadding
        setupTopicAppearance(in: grid)
        setupTypography(in: grid)
    }

    private func makeTopicHeader() -> NSView {
        let weight = NSFont.Weight.semibold
        topicSectionTitle.font = .systemFont(ofSize: 13, weight: weight)
        primaryHeaders.append(topicSectionTitle)

        return actionHeader(
            topicSectionTitle, button: resetStyleButton, weight: weight,
            toolTip: String(localized: "Reset Topic Style"), action: #selector(resetTopicStyle(_:))
        )
    }

    private func actionHeader(_ label: NSTextField, button: NSButton, weight: NSFont.Weight,
                              toolTip: String, action: Selector) -> NSView {
        let iconHeight: CGFloat = 11
        if let image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: iconHeight, weight: weight)), image.size.height > 0 {
            image.size = NSSize(width: image.size.width * iconHeight / image.size.height, height: iconHeight)
            button.image = image
        }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
        button.target = self
        button.action = action
        button.isEnabled = false

        let header = NSView()
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(label)
        header.addSubview(button)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            label.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),
            button.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            button.topAnchor.constraint(equalTo: header.topAnchor),
            button.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            button.widthAnchor.constraint(equalToConstant: 20),
            button.heightAnchor.constraint(equalToConstant: 20)
        ])
        return header
    }

    private func actionTargets(in canvas: MindrrCanvasView) -> [Topic] {
        let selection = canvas.selectedTopicIDs
        let sheet = canvas.sheet
        if selection.isEmpty {
            return sheet.centralTopics.flatMap(\.flattened)
                + sheet.summaries.flatMap(\.summaryTopic.flattened)
        }
        if selection.count == 1, let id = selection.first {
            return sheet.topic(withID: id).map { [$0] } ?? []
        }

        let selectedTopics = sheet.centralTopics.flatMap(\.flattened).filter { selection.contains($0.id) }
        let selectedSummaryTopics = sheet.summaries.flatMap {
            $0.summaryTopic.flattened.filter { selection.contains($0.id) }
        }
        return selectedTopics + selectedSummaryTopics
    }

    private func setupTopicAppearance(in grid: NSGridView) {
        let shapeLabel = String(localized: "Shape")
        configure(shapeSegmented, label: shapeLabel, options: [
            String(localized: "Round"), String(localized: "Rect"),
            String(localized: "Capsule"), String(localized: "Line")
        ], action: #selector(shapeChanged(_:)))
        grid.addRow(with: [labeledField(shapeLabel, control: shapeSegmented)])

        configureTopicColorWell(fillColorWell, label: String(localized: "Custom Fill Color"))
        setupColorPalette(
            stackView: fillColorsStack, colors: presetFillColors, action: #selector(fillColorSelected(_:)), picker: fillColorPicker
        )
        grid.addRow(with: [labeledField(String(localized: "Fill Color"), control: fillColorsStack)])

        let borderLabel = String(localized: "Border")
        configure(topicBorderSegmented, label: borderLabel, options: [
            String(localized: "Inherit"), String(localized: "Border"), String(localized: "None")
        ], action: #selector(topicBorderChanged(_:)))
        grid.addRow(with: [labeledField(borderLabel, control: topicBorderSegmented)])

        configureTopicColorWell(borderColorWell, label: String(localized: "Custom Border Color"))
        setupColorPalette(
            stackView: borderColorsStack, colors: presetBorderColors, action: #selector(borderColorSelected(_:)), picker: borderColorPicker
        )
        grid.addRow(with: [labeledField(String(localized: "Border Color"), control: borderColorsStack)])

        setupImageSection(in: grid)
    }

    private func setupTypography(in grid: NSGridView) {
        let typoRow = grid.addRow(with: [sectionHeader(title: String(localized: "Typography"))])
        typoRow.topPadding = Self.sectionTopPadding

        let fontSizeLabel = String(localized: "Font Size")
        configure(
            fontSizeSegmented,
            label: fontSizeLabel,
            options: ["L", "M", "S", "XS"],
            toolTips: [
                String(localized: "Large"), String(localized: "Medium"),
                String(localized: "Small"), String(localized: "X-Small")
            ],
            distribution: .fillEqually,
            action: #selector(fontSizeChanged(_:))
        )
        fontSizeSegmented.selectedSegment = 1

        configureTraitButton(boldButton, icon: "bold", title: String(localized: "Bold"))
        configureTraitButton(italicButton, icon: "italic", title: String(localized: "Italic"))
        let traits = NSStackView(views: [boldButton, italicButton])
        traits.spacing = 4
        traits.alignment = .centerY

        let fontRowStack = NSStackView(views: [fontSizeSegmented, traits])
        fontRowStack.spacing = 8
        fontRowStack.alignment = .centerY
        fontRowStack.distribution = .fill
        fontSizeSegmented.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight).isActive = true
        fontSizeSegmented.setContentHuggingPriority(.defaultLow, for: .horizontal)
        traits.setContentHuggingPriority(.required, for: .horizontal)

        grid.addRow(with: [labeledField(fontSizeLabel, control: fontRowStack, fill: true)])

        let alignmentLabel = String(localized: "Alignment")
        configureIcons(
            alignmentSegmented,
            label: alignmentLabel,
            symbols: [
                ("text.alignleft", String(localized: "Align Left")),
                ("text.aligncenter", String(localized: "Align Center")),
                ("text.alignright", String(localized: "Align Right")),
                ("text.justify", String(localized: "Justify"))
            ],
            action: #selector(alignmentChanged(_:))
        )
        alignmentSegmented.selectedSegment = 0
        grid.addRow(with: [labeledField(alignmentLabel, control: alignmentSegmented)])
    }

    private func configureTraitButton(_ button: NSButton, icon: String, title: String) {
        let height = CanvasSegmentedControl.minimumHeight
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setButtonType(.pushOnPushOff)
        button.allowsMixedState = true
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = height / 2
        button.layer?.cornerCurve = .continuous
        button.layer?.borderWidth = 0.5
        button.heightAnchor.constraint(equalToConstant: height).isActive = true
        button.controlSize = .small
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        button.imagePosition = .imageOnly
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.target = self
        button.action = #selector(textTraitChanged(_:))
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
    }

    private func setupCanvasAppearance(in grid: NSGridView) {
        appearanceSectionTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        appearanceSectionTitle.textColor = .labelColor
        primaryHeaders.append(appearanceSectionTitle)

        let themeLabel = String(localized: "Theme")
        for theme in Theme.builtInThemes {
            themePopup.addItem(withTitle: theme.name)
        }
        themePopup.controlSize = .small
        themePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        themePopup.setAccessibilityLabel(themeLabel)
        grid.addRow(with: [labeledField(themeLabel, control: themePopup)])

        let structureLabel = String(localized: "Structure")
        for structure in Structure.allCases {
            structurePopup.addItem(withTitle: structureDisplayName(structure))
        }
        structurePopup.controlSize = .small
        structurePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        structurePopup.target = self
        structurePopup.action = #selector(structureChanged(_:))
        structurePopup.setAccessibilityLabel(structureLabel)
        grid.addRow(with: [labeledField(structureLabel, control: structurePopup)])

        let branchLabel = String(localized: "Branch")
        configure(branchSegmented, label: branchLabel, options: [
            String(localized: "Curve"), String(localized: "Straight"), String(localized: "Right")
        ], action: #selector(branchStyleChanged(_:)))
        grid.addRow(with: [labeledField(branchLabel, control: branchSegmented)])

        let branchColorsLabel = String(localized: "Branch Colors")
        configure(branchColorSegmented, label: branchColorsLabel, options: [
            String(localized: "Multicolor"), String(localized: "Solid Color")
        ], action: #selector(branchColorModeChanged(_:)))
        grid.addRow(with: [labeledField(branchColorsLabel, control: branchColorSegmented)])

        configureTopicColorWell(branchColorWell, label: String(localized: "Custom Branch Color"))
        setupColorPalette(
            stackView: branchSolidColorsStack,
            colors: macaronBranchColors.map { ($0.name, Optional($0.hex)) },
            action: #selector(branchSolidColorSelected(_:)),
            picker: branchColorPicker
        )
        solidColorRow = grid.addRow(with: [labeledField(String(localized: "Solid Color"), control: branchSolidColorsStack)])

        let borderLabel = String(localized: "Default Border")
        configure(themeBorderSegmented, label: borderLabel, options: [
            String(localized: "Border"), String(localized: "None")
        ], action: #selector(themeBorderChanged(_:)))
        themeBorderRow = grid.addRow(with: [labeledField(borderLabel, control: themeBorderSegmented)])
        themeBorderRow?.isHidden = true

        setupColorPalette(
            stackView: themeBorderColorsStack,
            colors: macaronBorderColors.map { ($0.name, Optional($0.hex)) },
            action: #selector(themeBorderColorSelected(_:))
        )
        themeBorderColorRow = grid.addRow(with: [labeledField(String(localized: "Default Color"), control: themeBorderColorsStack)])
        themeBorderColorRow?.isHidden = true
    }

    func scrollToCanvasSettings() {
        layoutSubtreeIfNeeded()
        guard let documentView = scrollView.documentView,
              let parent = appearanceSectionTitle.superview else { return }
        let header = documentView.convert(appearanceSectionTitle.frame, from: parent)
        let clipView = scrollView.contentView
        var destination = clipView.bounds
        destination.origin.y = header.minY - Self.verticalInset
        clipView.scroll(to: clipView.constrainBoundsRect(destination).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func configureTopicColorWell(_ well: NSColorWell, label: String) {
        well.controlSize = .small
        well.isContinuous = false
        well.supportsAlpha = false
        well.toolTip = label
        well.setAccessibilityLabel(label)
        well.target = self
        well.action = #selector(customTopicColorSelected(_:))
        well.pulldownTarget = self
        well.pulldownAction = #selector(showTopicColorPanel(_:))
    }

    override func viewDidHide() {
        super.viewDidHide()
        if fillColorWell.isActive { fillColorWell.deactivate() }
        if borderColorWell.isActive { borderColorWell.deactivate() }
        if branchColorWell.isActive { branchColorWell.deactivate() }
    }

    private func setupColorPalette(
        stackView: NSStackView, colors: [(name: String, hex: String?)], action: Selector, picker: NSView? = nil
    ) {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = InspectorColorSwatch.spacing

        for (index, color) in colors.enumerated() {
            let name = String(localized: String.LocalizationValue(color.name))
            let button = InspectorColorSwatch(name: name, hex: color.hex)
            button.tag = index
            button.target = self
            button.action = action
            stackView.addArrangedSubview(button)
        }
        if let picker { stackView.addArrangedSubview(picker) }
    }

    private func setupImageSection(in grid: NSGridView) {
        let imageHeader = sectionHeader(title: String(localized: "Topic Image"))

        let imageButtons = NSStackView()
        imageButtons.distribution = .fillEqually
        imageButtons.spacing = Self.columnSpacing

        previewImageButton.title = String(localized: "Preview")
        previewImageButton.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight).isActive = true
        previewImageButton.target = self
        previewImageButton.action = #selector(previewImageClicked(_:))
        imageButtons.addArrangedSubview(previewImageButton)

        removeImageButton.title = String(localized: "Remove")
        removeImageButton.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight).isActive = true
        removeImageButton.target = self
        removeImageButton.action = #selector(removeImageClicked(_:))
        imageButtons.addArrangedSubview(removeImageButton)

        let sizeLabel = String(localized: "Size")
        configure(
            imageSizeSegmented,
            label: sizeLabel,
            options: [
                String(localized: "Small"), String(localized: "Medium"),
                String(localized: "Large"), String(localized: "Full")
            ],
            distribution: .fillEqually,
            action: #selector(imageSizeChanged(_:))
        )

        let imageSection = NSGridView(views: [
            [imageHeader], [imageButtons], [labeledField(sizeLabel, control: imageSizeSegmented)]
        ])
        imageSection.xPlacement = .fill
        imageSection.rowSpacing = Self.rowSpacing
        imageSectionRow = grid.addRow(with: [imageSection])
        imageSectionRow?.topPadding = Self.sectionTopPadding
        imageSectionRow?.isHidden = true
    }

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        for header in primaryHeaders { header.textColor = chrome.text }
        for label in secondaryLabels { label.textColor = chrome.secondaryText }
        resetStyleButton.contentTintColor = chrome.secondaryText
        for popup in [themePopup, structurePopup] {
            popup.applyChrome(chrome)
        }
        for button in [previewImageButton, removeImageButton] {
            button.applyChrome(chrome)
        }
        for picker in [branchColorPicker, fillColorPicker, borderColorPicker] {
            picker.applyChrome(chrome)
        }
        for control in [shapeSegmented, topicBorderSegmented, fontSizeSegmented, alignmentSegmented, branchSegmented,
                        branchColorSegmented, themeBorderSegmented, imageSizeSegmented] {
            control.applyChrome(chrome)
        }
        for stack in [branchSolidColorsStack, themeBorderColorsStack, fillColorsStack, borderColorsStack] {
            for case let button as InspectorColorSwatch in stack.arrangedSubviews {
                button.applyChrome(chrome)
            }
        }
        updateTraitColors()
    }

    // MARK: - Update from Canvas

    func update(canvas: MindrrCanvasView?) {
        self.currentCanvas = canvas
        let targets = canvas.map(actionTargets(in:)) ?? []
        let outlines = canvas.map { $0.sheet.topicOutlines(for: $0.selectedTopicIDs) } ?? []
        resetStyleButton.isEnabled = targets.contains { $0.style != nil } || outlines.contains(where: \.hasOverrides)
        guard let canvas else { return }

        let sheet = canvas.sheet
        updateTypography(canvas: canvas, targets: targets)
        let allOutlines = canvas.selectedTopicIDs.isEmpty || canvas.selectedTopicIDs.contains(where: sheet.isCentralTopic(_:))
        updateOutlineControls(outlines, allTopics: allOutlines, theme: sheet.theme)

        // --- Canvas Controls Sync ---
        if let idx = Theme.builtInThemes.firstIndex(where: { $0.name == sheet.theme.name }) {
            themePopup.selectItem(at: idx)
        }

        if let sIdx = Structure.allCases.firstIndex(of: sheet.structure) {
            structurePopup.selectItem(at: sIdx)
        }

        switch sheet.theme.branchStyle {
        case .curve: branchSegmented.selectedSegment = 0
        case .straight: branchSegmented.selectedSegment = 1
        case .rightAngle: branchSegmented.selectedSegment = 2
        }

        branchColorSegmented.selectedSegment = sheet.theme.multiColorBranches ? 0 : 1
        solidColorRow?.isHidden = sheet.theme.multiColorBranches
        let activeBranchHex = sheet.theme.singleBranchHex ?? sheet.theme.branchHex(at: 0)
        updateColorStackSelection(
            stack: branchSolidColorsStack,
            selectedHex: activeBranchHex,
            picker: branchColorPicker
        )
        syncColorWell(branchColorWell, hex: activeBranchHex, fallback: sheet.theme.textHex)

        themeBorderSegmented.selectedSegment = sheet.theme.hasNodeBorder ? 0 : 1
        themeBorderRow?.isHidden = true
        themeBorderColorRow?.isHidden = true
        updateColorStackSelection(stack: themeBorderColorsStack, selectedHex: sheet.theme.nodeBorderHex)

        // --- Topic Controls Sync ---
        let selectedCount = canvas.selectedTopicIDs.count

        if selectedCount == 0 {
            // No topic selected: default to BATCH SETTINGS for all topics
            topicSectionTitle.stringValue = String(localized: "All Topics")
            enableTopicControls(true, isBatch: true)

            updateFillColor(sheet.theme.nodeFillHex, theme: sheet.theme)
            imageSectionRow?.isHidden = true
        } else if selectedCount > 1 {
            // Multiple topics selected: BATCH SETTINGS for selected topics
            topicSectionTitle.stringValue = String(localized: "\(selectedCount) Topics Selected")
            enableTopicControls(true, isBatch: true)
            if let firstID = canvas.primarySelectedTopicID, let firstTopic = sheet.topic(withID: firstID) {
                applyTopicStateToControls(topic: firstTopic, sheet: sheet)
            }
            imageSectionRow?.isHidden = true
        } else if let topicID = canvas.primarySelectedTopicID,
                  let topic = sheet.topic(withID: topicID) {
            // Single topic selected
            topicSectionTitle.stringValue = topic.title.plain.isEmpty ? String(localized: "Untitled Topic") : topic.title.plain
            enableTopicControls(true, isBatch: false)

            applyTopicStateToControls(topic: topic, sheet: sheet)
        }
    }

    private func applyTopicStateToControls(topic: Topic, sheet: Sheet) {
        updateFillColor(topic.style?.fillHex, theme: sheet.theme)

        // Topic Image
        if let img = topic.image {
            imageSectionRow?.isHidden = false
            let currentW = img.width
            if currentW <= 120 {
                imageSizeSegmented.selectedSegment = 0
            } else if currentW <= 220 {
                imageSizeSegmented.selectedSegment = 1
            } else if currentW <= 340 {
                imageSizeSegmented.selectedSegment = 2
            } else {
                imageSizeSegmented.selectedSegment = 3
            }
        } else {
            imageSectionRow?.isHidden = true
        }

    }

    private func enableTopicControls(_ enabled: Bool, isBatch: Bool) {
        previewImageButton.isEnabled = enabled && !isBatch
        removeImageButton.isEnabled = enabled && !isBatch
        imageSizeSegmented.isEnabled = enabled && !isBatch

        shapeSegmented.isEnabled = enabled
        topicBorderSegmented.isEnabled = enabled
        fontSizeSegmented.isEnabled = enabled
        fillColorPicker.isEnabled = enabled
        borderColorPicker.isEnabled = enabled
        fillColorsStack.arrangedSubviews.forEach { ($0 as? NSControl)?.isEnabled = enabled }
        borderColorsStack.arrangedSubviews.forEach { ($0 as? NSControl)?.isEnabled = enabled }
    }

    private func updateTypography(canvas: MindrrCanvasView, targets: [Topic]) {
        defer { updateTraitColors() }
        let editingDefaults = canvas.selectedTopicIDs.isEmpty
        let theme = canvas.sheet.theme
        if editingDefaults {
            let base = theme.topicFontSizes?.topic ?? theme.fontSize
            fontSizeSegmented.selectedSegment = Self.fontSizeSegment(forBaseSize: base)
        } else {
            let segments = Set(targets.map { topic -> Int in
                let depth = canvas.layoutResult.depths[topic.id] ?? 0
                let defaultSize = theme.defaultFontSize(at: depth)
                return Self.fontSizeSegment(forTopicSize: topic.style?.fontSize, defaultSize: defaultSize)
            })
            if segments.count == 1, let segment = segments.first {
                fontSizeSegmented.selectedSegment = segment
            } else {
                fontSizeSegmented.selectedSegment = 1
            }
        }
        alignmentSegmented.isEnabled = !targets.isEmpty
        if targets.isEmpty {
            alignmentSegmented.selectedSegment = 0
        } else {
            let alignments = Set(targets.map(\.textAlignment))
            if alignments.count == 1, let alignment = alignments.first {
                alignmentSegmented.selectedSegment = Self.alignmentSegment(for: alignment)
            } else {
                alignmentSegmented.selectedSegment = -1
            }
        }
        boldButton.isEnabled = !targets.isEmpty
        italicButton.isEnabled = !targets.isEmpty
        boldButton.state = traitState(targets, style: \.bold, run: \.bold)
        italicButton.state = traitState(targets, style: \.italic, run: \.italic)
    }

    private static func fontSizeSegment(forBaseSize base: Double) -> Int {
        if base >= 18 { return 0 }
        if base >= 15 { return 1 }
        if base >= 13 { return 2 }
        return 3
    }

    private static func fontSizeSegment(forTopicSize customSize: Double?, defaultSize: Double) -> Int {
        guard let customSize else { return 1 }
        let delta = customSize - defaultSize
        if delta >= 2 { return 0 }
        if delta > -1 { return 1 }
        if delta > -3 { return 2 }
        return 3
    }

    private static func targetFontSize(forSegment segment: Int, defaultSize: Double) -> Double? {
        switch segment {
        case 0: return defaultSize + 4
        case 1: return nil
        case 2: return max(9, defaultSize - 2)
        default: return max(8, defaultSize - 4)
        }
    }

    private static func alignmentSegment(for alignment: TopicTextAlignment) -> Int {
        switch alignment {
        case .left: return 0
        case .center: return 1
        case .right: return 2
        case .justified: return 3
        }
    }

    private static func targetAlignment(forSegment segment: Int) -> TopicTextAlignment {
        switch segment {
        case 1: return .center
        case 2: return .right
        case 3: return .justified
        default: return .left
        }
    }

    @objc private func alignmentChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let segment = sender.selectedSegment
        guard segment >= 0 else { return }
        let target = Self.targetAlignment(forSegment: segment)
        canvas.setTextAlignment(target)
        update(canvas: canvas)
    }

    private func updateTraitColors() {
        guard let chrome else { return }
        for button in [boldButton, italicButton] {
            let selected = button.state != .off
            let enabled = button.isEnabled
            button.layer?.backgroundColor = (selected && enabled ? chrome.selectedControl : chrome.control).cgColor
            button.layer?.borderColor = (selected && enabled ? chrome.selectedControl : chrome.separator).cgColor
            button.contentTintColor = enabled ? (selected ? .white : chrome.text) : chrome.secondaryText
        }
    }

    private func traitState(
        _ topics: [Topic], style: KeyPath<TopicStyle, Bool?>, run: KeyPath<TextRun, Bool>
    ) -> NSControl.StateValue {
        let values = topics.flatMap { topic -> [Bool] in
            if let value = topic.style?[keyPath: style] { return [value] }
            let runs = topic.title.runs.filter { !$0.text.isEmpty }
            return runs.isEmpty ? [false] : runs.map { $0[keyPath: run] }
        }
        guard values.contains(true) else { return .off }
        return values.contains(false) ? .mixed : .on
    }

    private func updateFillColor(_ fill: String?, theme: Theme) {
        updateColorStackSelection(stack: fillColorsStack, selectedHex: fill, picker: fillColorPicker)
        syncColorWell(fillColorWell, hex: fill ?? theme.nodeFillHex, fallback: theme.backgroundHex)
    }

    private func updateOutlineControls(_ outlines: [TopicOutline], allTopics: Bool, theme: Theme) {
        let scope = allTopics ? String(localized: "All Topic Outlines") : String(localized: "Branch Outline")
        shapeSegmented.toolTip = scope
        topicBorderSegmented.toolTip = scope
        borderColorsStack.toolTip = scope

        let shapes = Set(outlines.map(\.shape))
        let shape = shapes.count == 1 ? shapes.first : nil
        shapeSegmented.selectedSegment = shape.flatMap { NodeShape.allCases.firstIndex(of: $0) } ?? -1

        let segments = Set(outlines.map { outline in
            if allTopics { return outline.borderColor(in: theme) != nil ? 1 : 2 }
            return outline.borderOverride.map { $0 ? 1 : 2 } ?? 0
        })
        topicBorderSegmented.selectedSegment = segments.count == 1 ? (segments.first ?? -1) : -1

        let colors = Set(outlines.map { $0.borderColor(in: theme) })
        let border = colors.count == 1 ? (colors.first ?? nil) : nil
        updateColorStackSelection(
            stack: borderColorsStack,
            selectedHex: border,
            hasSelection: colors.count == 1,
            picker: borderColorPicker
        )
        syncColorWell(borderColorWell, hex: border ?? theme.nodeBorderHex, fallback: theme.textHex)
    }

    private func syncColorWell(_ well: NSColorWell, hex: String?, fallback: String) {
        if let cgColor = hex.flatMap(HexColor.cgColor) ?? HexColor.cgColor(fallback),
           let color = NSColor(cgColor: cgColor),
           well.color.usingColorSpace(.sRGB) != color.usingColorSpace(.sRGB) {
            well.color = color
        }
    }

    private func updateColorStackSelection(
        stack: NSStackView,
        selectedHex: String?,
        hasSelection: Bool = true,
        picker: SpectrumColorPicker? = nil
    ) {
        var matchedPreset = false
        for case let swatch as InspectorColorSwatch in stack.arrangedSubviews {
            swatch.selectColor(selectedHex, hasSelection: hasSelection)
            if swatch.state == .on { matchedPreset = true }
        }
        picker?.setSelected(hasSelection && selectedHex != nil && !matchedPreset)
    }

    // MARK: - Actions

    @objc private func previewImageClicked(_ sender: Any?) {
        guard let canvas = currentCanvas,
              let topicID = canvas.primarySelectedTopicID,
              let topic = canvas.sheet.topic(withID: topicID) else { return }
        canvas.previewImage(for: topic)
    }

    @objc private func removeImageClicked(_ sender: Any?) {
        guard let canvas = currentCanvas,
              let topicID = canvas.primarySelectedTopicID else { return }
        canvas.removeImage(for: topicID)
        update(canvas: canvas)
    }

    @objc private func imageSizeChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas,
              let topicID = canvas.primarySelectedTopicID,
              let topic = canvas.sheet.topic(withID: topicID),
              let img = topic.image else { return }
        let targetWidth: Double
        switch sender.selectedSegment {
        case 0: targetWidth = 100
        case 1: targetWidth = 180
        case 2: targetWidth = 280
        case 3: targetWidth = 400
        default: return
        }
        let ratio = img.height > 0 ? (img.width / img.height) : 1.0
        let targetHeight = max(30, round(targetWidth / ratio))
        canvas.setImageSize(width: targetWidth, height: targetHeight, for: topicID)
        update(canvas: canvas)
    }

    @objc private func topicBorderChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let hasBorder: Bool?
        switch sender.selectedSegment {
        case 1: hasBorder = true
        case 2: hasBorder = false
        default: hasBorder = nil
        }

        canvas.applyTopicOutline(.border(hasBorder), name: String(localized: "Change Topic Border"))
        update(canvas: canvas)
    }

    @objc private func shapeChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let shapes = NodeShape.allCases
        guard shapes.indices.contains(sender.selectedSegment) else { return }
        canvas.applyTopicOutline(.shape(shapes[sender.selectedSegment]), name: String(localized: "Change Node Shape"))
        update(canvas: canvas)
    }

    @objc private func fontSizeChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let segment = sender.selectedSegment
        if canvas.selectedTopicIDs.isEmpty {
            let baseSize: Double
            switch segment {
            case 0: baseSize = 20
            case 1: baseSize = 16
            case 2: baseSize = 14
            default: baseSize = 12
            }
            guard canvas.sheet.theme.fontSize != baseSize || canvas.sheet.theme.topicFontSizes != nil else { return }
            canvas.performMutation(name: String(localized: "Change Default Font Size")) { sheet in
                sheet.theme.fontSize = baseSize
                sheet.theme.topicFontSizes = nil
            }
        } else {
            let theme = canvas.sheet.theme
            let depths = canvas.layoutResult.depths
            let targets = actionTargets(in: canvas).filter { topic in
                let defaultSize = theme.defaultFontSize(at: depths[topic.id] ?? 0)
                return topic.style?.fontSize != Self.targetFontSize(forSegment: segment, defaultSize: defaultSize)
            }
            guard !targets.isEmpty else { return }
            canvas.performMutation(name: String(localized: "Change Font Size")) { sheet in
                for target in targets {
                    let defaultSize = sheet.theme.defaultFontSize(at: depths[target.id] ?? 0)
                    let newSize = Self.targetFontSize(forSegment: segment, defaultSize: defaultSize)
                    sheet.updateTopic(withID: target.id) { topic in
                        var style = topic.style ?? TopicStyle()
                        style.fontSize = newSize
                        topic.style = style
                    }
                }
            }
        }
        update(canvas: canvas)
    }

    @objc private func textTraitChanged(_ sender: NSButton) {
        guard let canvas = currentCanvas else { return }
        let targets = actionTargets(in: canvas)
        guard !targets.isEmpty else { return }
        let style: WritableKeyPath<TopicStyle, Bool?> = sender === boldButton ? \.bold : \.italic
        let run: KeyPath<TextRun, Bool> = sender === boldButton ? \.bold : \.italic
        let enabled = traitState(targets, style: style, run: run) != .on
        let name = String(localized: "Change Text Style")
        canvas.performMutation(name: name) { sheet in
            for target in targets {
                sheet.updateTopic(withID: target.id) { topic in
                    var overrides = topic.style ?? TopicStyle()
                    overrides[keyPath: style] = enabled
                    topic.style = overrides
                }
            }
        }
        update(canvas: canvas)
    }

    @objc private func showTopicColorPanel(_ well: NSColorWell) {
        well.activate(true)
        NSColorPanel.shared.isContinuous = false
    }

    @objc private func customTopicColorSelected(_ well: NSColorWell) {
        guard !isHiddenOrHasHiddenAncestor, window?.isMainWindow == true,
              let color = well.color.usingColorSpace(.sRGB) else { return }
        func byte(_ component: CGFloat) -> Int {
            Int((min(1, max(0, component)) * 255).rounded())
        }
        let hex = String(format: "#%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent))
        if well === fillColorWell {
            applyFillColor(hex)
        } else if well === borderColorWell {
            applyBorderColor(hex)
        } else if well === branchColorWell {
            applyBranchSolidColor(hex)
        }
    }

    @objc private func fillColorSelected(_ sender: NSButton) {
        guard presetFillColors.indices.contains(sender.tag) else { return }
        applyFillColor(presetFillColors[sender.tag].hex)
    }

    private func applyFillColor(_ hex: String?) {
        guard let canvas = currentCanvas else { return }
        defer { update(canvas: canvas) }
        let isBatchAll = canvas.selectedTopicIDs.isEmpty
        if isBatchAll {
            let styledTargets = actionTargets(in: canvas).filter { $0.style?.fillHex != nil }
            guard canvas.sheet.theme.nodeFillHex != hex || !styledTargets.isEmpty else { return }
            canvas.performMutation(name: String(localized: "Change Fill Color")) { sheet in
                sheet.theme.nodeFillHex = hex
                for target in styledTargets {
                    sheet.updateTopic(withID: target.id) { topic in
                        guard var style = topic.style else { return }
                        style.fillHex = nil
                        topic.style = style == TopicStyle() ? nil : style
                    }
                }
            }
            return
        }

        let targets = actionTargets(in: canvas).filter { $0.style?.fillHex != hex }
        guard !targets.isEmpty else { return }

        canvas.performMutation(name: String(localized: "Change Fill Color")) { sheet in
            for target in targets {
                sheet.updateTopic(withID: target.id) { topic in
                    var style = topic.style ?? TopicStyle()
                    style.fillHex = hex
                    topic.style = style == TopicStyle() ? nil : style
                }
            }
        }
    }

    @objc private func borderColorSelected(_ sender: NSButton) {
        guard presetBorderColors.indices.contains(sender.tag) else { return }
        applyBorderColor(presetBorderColors[sender.tag].hex)
    }

    private func applyBorderColor(_ hex: String?) {
        guard let canvas = currentCanvas else { return }
        canvas.applyTopicOutline(.borderColor(hex), name: String(localized: "Change Border Color"))
        update(canvas: canvas)
    }

    @objc private func resetTopicStyle(_ sender: NSButton) {
        guard let canvas = currentCanvas else { return }
        let styledTopics = actionTargets(in: canvas).filter { $0.style != nil }
        let selection = canvas.selectedTopicIDs

        canvas.performMutation(name: String(localized: "Reset Topic Style")) { sheet in
            sheet.applyTopicOutline(.reset, to: selection)
            for topic in styledTopics {
                sheet.updateTopic(withID: topic.id) { $0.style = nil }
            }
        }
        update(canvas: canvas)
    }

    // MARK: - Canvas Actions

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        guard let canvas = currentCanvas,
              let title = sender.selectedItem?.title,
              let theme = Theme.named(title) else { return }
        canvas.performMutation(name: String(localized: "Change Theme")) { sheet in
            sheet.applyTheme(theme)
        }
        update(canvas: canvas)
    }

    @objc private func structureChanged(_ sender: NSPopUpButton) {
        guard let canvas = currentCanvas,
              let title = sender.selectedItem?.title,
              let s = Structure.allCases.first(where: { structureDisplayName($0) == title }) else { return }
        canvas.performMutation(name: String(localized: "Change Structure")) { sheet in
            sheet.structure = s
        }
        update(canvas: canvas)
    }

    @objc private func branchStyleChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let style: BranchStyle
        switch sender.selectedSegment {
        case 0: style = .curve
        case 1: style = .straight
        case 2: style = .rightAngle
        default: style = .curve
        }
        canvas.performMutation(name: String(localized: "Change Branch Style")) { sheet in
            sheet.theme.branchStyle = style
        }
        update(canvas: canvas)
    }

    @objc private func branchColorModeChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let multiColor = (sender.selectedSegment == 0)
        canvas.performMutation(name: multiColor ? String(localized: "Multicolor Branches") : String(localized: "Solid Color Branches")) { sheet in
            sheet.theme.multiColorBranches = multiColor
        }
        update(canvas: canvas)
    }

    @objc private func branchSolidColorSelected(_ sender: InspectorColorSwatch) {
        guard let hex = sender.hex else { return }
        applyBranchSolidColor(hex)
    }

    private func applyBranchSolidColor(_ hex: String) {
        guard let canvas = currentCanvas else { return }
        canvas.performMutation(name: String(localized: "Change Branch Color")) { sheet in
            sheet.theme.multiColorBranches = false
            sheet.theme.singleBranchHex = hex
        }
        update(canvas: canvas)
    }

    @objc private func themeBorderChanged(_ sender: NSSegmentedControl) {
        guard let canvas = currentCanvas else { return }
        let enable = (sender.selectedSegment == 0)
        canvas.performMutation(name: String(localized: "Toggle Theme Border")) { sheet in
            sheet.theme.hasNodeBorder = enable
            if enable && sheet.theme.nodeBorderHex == nil {
                sheet.theme.nodeBorderHex = sheet.theme.branchHex(at: 0)
            }
        }
        update(canvas: canvas)
    }

    @objc private func themeBorderColorSelected(_ sender: InspectorColorSwatch) {
        guard let canvas = currentCanvas, let hex = sender.hex else { return }
        canvas.performMutation(name: String(localized: "Change Border Color")) { sheet in
            sheet.theme.nodeBorderHex = hex
            sheet.theme.hasNodeBorder = true
        }
        update(canvas: canvas)
    }

    private func structureDisplayName(_ s: Structure) -> String {
        switch s {
        case .logicRight: return String(localized: "Logic Chart (Right)")
        case .logicBalanced: return String(localized: "Balanced Map")
        case .orgChart: return String(localized: "Org Chart")
        case .fishbone: return String(localized: "Fishbone Chart")
        }
    }

    // MARK: - Helpers

    private func sectionHeader(title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = chrome?.text ?? .labelColor
        primaryHeaders.append(label)
        return label
    }

    private func subSectionHeader(title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = chrome?.secondaryText ?? .secondaryLabelColor
        secondaryLabels.append(label)
        return label
    }

    private func configure(
        _ control: NSSegmentedControl,
        label: String,
        options: [String],
        toolTips: [String]? = nil,
        distribution: NSSegmentedControl.Distribution = .fillProportionally,
        action: Selector
    ) {
        control.segmentCount = options.count
        for (index, option) in options.enumerated() {
            control.setLabel(option, forSegment: index)
            if let toolTips, toolTips.indices.contains(index) {
                (control.cell as? NSSegmentedCell)?.setToolTip(toolTips[index], forSegment: index)
            }
        }
        control.segmentStyle = .capsule
        control.controlSize = .small
        control.segmentDistribution = distribution
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.target = self
        control.action = action
        control.setAccessibilityLabel(label)
    }

    private func configureIcons(
        _ control: NSSegmentedControl,
        label: String,
        symbols: [(symbol: String, toolTip: String)],
        action: Selector
    ) {
        control.segmentCount = symbols.count
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        for (index, item) in symbols.enumerated() {
            control.setLabel("", forSegment: index)
            if let image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.toolTip)?
                .withSymbolConfiguration(config) {
                control.setImage(image, forSegment: index)
            }
            (control.cell as? NSSegmentedCell)?.setToolTip(item.toolTip, forSegment: index)
        }
        control.segmentStyle = .capsule
        control.controlSize = .small
        control.segmentDistribution = .fillEqually
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.target = self
        control.action = action
        control.setAccessibilityLabel(label)
    }

    private func labeledField(_ label: String, control: NSView, fill: Bool? = nil) -> NSGridView {
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight).isActive = true
        control.setContentCompressionResistancePriority(.required, for: .vertical)
        let field = NSGridView(views: [[subSectionHeader(title: label), control]])
        field.columnSpacing = Self.columnSpacing
        field.column(at: 0).width = Self.labelColumnWidth
        field.column(at: 0).xPlacement = .fill
        let shouldFill = fill ?? (control is NSControl)
        field.column(at: 1).xPlacement = shouldFill ? .fill : .leading
        field.yPlacement = .center
        return field
    }
}

/// Backwards compatibility alias
typealias StyleInspectorController = StyleInspectorView
