import AppKit
import MindKit

/// Floating utility panel hosted inside the mind map canvas view.
///
/// Provides in-canvas configuration for sheet-level settings including canvas themes,
/// outer theme borders, border colors, branch connector styles, multicolor / solid branch modes,
/// and structure layouts (⌘J).
final class CanvasOptionsView: NSView {
    private static let headerHeight: CGFloat = 32

    weak var canvas: MindrrCanvasView?

    private let background = NSView()
    private var chrome: CanvasChrome?
    private var labels: [NSTextField] = []
    private var separators: [NSBox] = []
    private let headerView = DraggableHeaderView()
    private let closeButton = NSButton()
    private let titleLabel = NonInteractiveTextField(labelWithString: "")
    private let stack = NSStackView()

    private let themePopup = CanvasThemePopup(drawsTrack: true)
    private let themeBorderSegmented = CanvasSegmentedControl()
    private let themeBorderColorsStack = NSStackView()
    private var themeBorderColorButtons: [InspectorColorSwatch] = []
    private var themeBorderColorRowView: NSView?

    private let branchSegmented = CanvasSegmentedControl()
    private let branchColorSegmented = CanvasSegmentedControl()
    private let branchSolidColorsStack = NSStackView()
    private var solidColorButtons: [InspectorColorSwatch] = []
    private var solidColorRowView: NSView?
    private let structurePopup = CanvasThemePopup(drawsTrack: true)

    private var dragStartWindowPoint: NSPoint = .zero
    private var dragStartFrameOrigin: NSPoint = .zero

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

    init(canvas: MindrrCanvasView) {
        self.canvas = canvas
        super.init(frame: NSRect(x: PageLayout.spacing, y: canvas.topCanvasControlMargin, width: PageLayout.inspectorWidth, height: Self.headerHeight))
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        layer?.borderWidth = 0.5

        let dropShadow = NSShadow()
        dropShadow.shadowColor = NSColor.black.withAlphaComponent(0.20)
        dropShadow.shadowBlurRadius = 16
        dropShadow.shadowOffset = NSSize(width: 0, height: -4)
        self.shadow = dropShadow

        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.cornerCurve = .continuous
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)

        // Header view with draggable title and red close button
        headerView.panel = self
        headerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerView)

        closeButton.bezelStyle = .regularSquare
        closeButton.isBordered = false
        closeButton.wantsLayer = true
        closeButton.layer?.cornerRadius = 6
        closeButton.layer?.cornerCurve = .continuous
        closeButton.layer?.backgroundColor = NSColor(red: 1.0, green: 0.36, blue: 0.32, alpha: 1.0).cgColor
        closeButton.layer?.borderColor = NSColor(red: 0.86, green: 0.22, blue: 0.20, alpha: 1.0).cgColor
        closeButton.layer?.borderWidth = 0.5
        closeButton.toolTip = String(localized: "Close")
        closeButton.setAccessibilityLabel(closeButton.toolTip)
        closeButton.target = self
        closeButton.action = #selector(closeClicked(_:))
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(closeButton)

        titleLabel.stringValue = String(localized: "Canvas")
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        let headerSeparator = separator()
        headerView.addSubview(headerSeparator)

        // Content Stack
        stack.orientation = .vertical
        stack.alignment = .leading
        let inset = PageLayout.spacing
        stack.spacing = inset
        stack.edgeInsets = PageLayout.insets
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            closeButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: inset),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 12),
            closeButton.heightAnchor.constraint(equalToConstant: 12),

            titleLabel.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: inset),

            headerSeparator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerSeparator.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            stack.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        // 1. Theme Row
        for theme in Theme.builtInThemes {
            themePopup.addItem(withTitle: theme.name)
        }
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))
        let themeRow = labeledRow(label: String(localized: "Theme"), control: themePopup)

        // 2. Theme Border Row
        themeBorderSegmented.segmentCount = 2
        themeBorderSegmented.setLabel(String(localized: "Border"), forSegment: 0)
        themeBorderSegmented.setLabel(String(localized: "None"), forSegment: 1)
        themeBorderSegmented.target = self
        themeBorderSegmented.action = #selector(themeBorderChanged(_:))
        let themeBorderRow = labeledRow(label: String(localized: "Default Border"), control: themeBorderSegmented)

        // 2b. Theme Border Color Swatches Row
        setupThemeBorderColorButtons()
        let borderColorRow = labeledRow(label: String(localized: "Default Color"), control: themeBorderColorsStack)
        self.themeBorderColorRowView = borderColorRow

        // 3. Branch Style Row
        branchSegmented.segmentCount = 3
        branchSegmented.setLabel(String(localized: "Curve"), forSegment: 0)
        branchSegmented.setLabel(String(localized: "Straight"), forSegment: 1)
        branchSegmented.setLabel(String(localized: "Right"), forSegment: 2)
        branchSegmented.target = self
        branchSegmented.action = #selector(branchStyleChanged(_:))
        let branchRow = labeledRow(label: String(localized: "Branch"), control: branchSegmented)

        // 4. Branch Line Color Mode
        branchColorSegmented.segmentCount = 2
        branchColorSegmented.setLabel(String(localized: "Multicolor"), forSegment: 0)
        branchColorSegmented.setLabel(String(localized: "Solid Color"), forSegment: 1)
        branchColorSegmented.target = self
        branchColorSegmented.action = #selector(branchColorModeChanged(_:))
        let branchColorRow = labeledRow(label: String(localized: "Branch Colors"), control: branchColorSegmented)

        // 5. Branch Solid Color Swatches Row
        setupBranchSolidColorButtons()
        let solidColorRow = labeledRow(label: String(localized: "Solid Color"), control: branchSolidColorsStack)
        self.solidColorRowView = solidColorRow

        // 6. Structure Row
        for s in Structure.allCases {
            structurePopup.addItem(withTitle: structureDisplayName(s))
        }
        structurePopup.target = self
        structurePopup.action = #selector(structureChanged(_:))
        let structureRow = labeledRow(label: String(localized: "Structure"), control: structurePopup)

        for row in [themeRow, structureRow, branchRow, branchColorRow, solidColorRow, themeBorderRow, borderColorRow] {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * inset).isActive = true
        }
    }

    private func setupBranchSolidColorButtons() {
        branchSolidColorsStack.orientation = .horizontal
        branchSolidColorsStack.spacing = InspectorColorSwatch.spacing
        branchSolidColorsStack.alignment = .centerY

        for color in macaronBranchColors {
            let button = InspectorColorSwatch(name: color.name, hex: color.hex)
            button.target = self
            button.action = #selector(branchSolidColorSelected(_:))
            solidColorButtons.append(button)
            branchSolidColorsStack.addArrangedSubview(button)
        }
    }

    private func setupThemeBorderColorButtons() {
        themeBorderColorsStack.orientation = .horizontal
        themeBorderColorsStack.spacing = InspectorColorSwatch.spacing
        themeBorderColorsStack.alignment = .centerY

        for color in macaronBorderColors {
            let button = InspectorColorSwatch(name: color.name, hex: color.hex)
            button.target = self
            button.action = #selector(themeBorderColorSelected(_:))
            themeBorderColorButtons.append(button)
            themeBorderColorsStack.addArrangedSubview(button)
        }
    }

    private func labeledRow(label: String, control: NSView) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let lbl = NSTextField(labelWithString: label)
        lbl.font = .systemFont(ofSize: 11, weight: .medium)
        lbl.textColor = .secondaryLabelColor
        lbl.alignment = .natural
        labels.append(lbl)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(lbl)
        row.addSubview(control)
        if let control = control as? NSControl {
            control.controlSize = .small
            control.setAccessibilityLabel(label)
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor).isActive = true
        } else {
            control.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            lbl.widthAnchor.constraint(equalToConstant: 76),
            lbl.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            control.leadingAnchor.constraint(equalTo: lbl.trailingAnchor, constant: PageLayout.spacing),
            control.topAnchor.constraint(equalTo: row.topAnchor),
            control.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            control.heightAnchor.constraint(equalToConstant: CanvasSegmentedControl.minimumHeight)
        ])
        return row
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.borderWidth = 0
        box.fillColor = .separatorColor
        separators.append(box)
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return box
    }

    private func structureDisplayName(_ s: Structure) -> String {
        switch s {
        case .logicRight: return String(localized: "Logic Chart (Right)")
        case .logicBalanced: return String(localized: "Balanced Map")
        case .orgChart: return String(localized: "Org Chart")
        case .fishbone: return String(localized: "Fishbone Chart")
        }
    }

    // MARK: - Actions

    @objc private func closeClicked(_ sender: Any?) {
        self.isHidden = true
    }

    override func mouseDown(with event: NSEvent) {
        dragStartWindowPoint = event.locationInWindow
        dragStartFrameOrigin = self.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        let current = event.locationInWindow
        let dx = current.x - dragStartWindowPoint.x
        let dy = current.y - dragStartWindowPoint.y

        var newOrigin = NSPoint(
            x: dragStartFrameOrigin.x + dx,
            y: dragStartFrameOrigin.y - dy
        )

        let minTop = canvas?.topCanvasControlMargin ?? PageLayout.spacing
        let maxX = max(8, superview.bounds.width - frame.width - 8)
        let maxY = max(minTop, superview.bounds.height - frame.height - 8)
        newOrigin.x = max(8, min(maxX, newOrigin.x))
        newOrigin.y = max(minTop, min(maxY, newOrigin.y))
        self.frame.origin = newOrigin
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        guard let canvas,
              let title = sender.selectedItem?.title,
              let theme = Theme.named(title) else { return }
        canvas.performMutation(name: String(localized: "Change Theme")) { sheet in
            sheet.applyTheme(theme)
        }
    }

    @objc private func themeBorderChanged(_ sender: NSSegmentedControl) {
        guard let canvas else { return }
        let hasBorder = (sender.selectedSegment == 0)
        canvas.performMutation(name: String(localized: "Change Theme Border")) { sheet in
            sheet.theme.hasNodeBorder = hasBorder
            if hasBorder && sheet.theme.nodeBorderHex == nil {
                sheet.theme.nodeBorderHex = macaronBorderColors[4].hex
            }
        }
        themeBorderColorRowView?.isHidden = !hasBorder
        updateThemeBorderSelection(hex: canvas.sheet.theme.nodeBorderHex, hasBorder: hasBorder)
    }

    @objc private func themeBorderColorSelected(_ sender: InspectorColorSwatch) {
        guard let canvas, let hex = sender.hex else { return }
        canvas.performMutation(name: String(localized: "Change Border Color")) { sheet in
            sheet.theme.nodeBorderHex = hex
            sheet.theme.hasNodeBorder = true
        }
        updateThemeBorderSelection(hex: hex, hasBorder: true)
    }

    @objc private func branchStyleChanged(_ sender: NSSegmentedControl) {
        guard let canvas else { return }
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
    }

    @objc private func branchColorModeChanged(_ sender: NSSegmentedControl) {
        guard let canvas else { return }
        let multiColor = (sender.selectedSegment == 0)
        canvas.performMutation(name: multiColor ? String(localized: "Multicolor Branches") : String(localized: "Solid Color Branches")) { sheet in
            sheet.theme.multiColorBranches = multiColor
        }
        solidColorRowView?.isHidden = multiColor
    }

    @objc private func branchSolidColorSelected(_ sender: InspectorColorSwatch) {
        guard let canvas, let hex = sender.hex else { return }
        canvas.performMutation(name: String(localized: "Change Branch Color")) { sheet in
            sheet.theme.singleBranchHex = hex
            sheet.theme.multiColorBranches = false
        }
        updateSolidColorSelection(hex)
    }

    @objc private func structureChanged(_ sender: NSPopUpButton) {
        guard let canvas,
              sender.indexOfSelectedItem >= 0,
              sender.indexOfSelectedItem < Structure.allCases.count else { return }
        let structure = Structure.allCases[sender.indexOfSelectedItem]
        canvas.performMutation(name: String(localized: "Change Structure")) { sheet in
            sheet.structure = structure
        }
    }

    // MARK: - Update

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        background.layer?.backgroundColor = chrome.panel.cgColor
        layer?.borderColor = chrome.separator.cgColor
        titleLabel.textColor = chrome.text
        for label in labels { label.textColor = chrome.secondaryText }
        for separator in separators { separator.fillColor = chrome.separator }
        for popup in [themePopup, structurePopup] { popup.applyChrome(chrome) }
        for control in [themeBorderSegmented, branchSegmented, branchColorSegmented] {
            control.applyChrome(chrome)
        }
        for button in themeBorderColorButtons + solidColorButtons {
            button.applyChrome(chrome)
        }
    }

    func update(sheet: Sheet) {
        titleLabel.stringValue = sheet.title.isEmpty ? String(localized: "Canvas") : sheet.title

        if let themeIndex = Theme.builtInThemes.firstIndex(where: { $0.name == sheet.theme.name }) {
            themePopup.selectItem(at: themeIndex)
        }

        themeBorderSegmented.selectedSegment = sheet.theme.hasNodeBorder ? 0 : 1
        updateThemeBorderSelection(hex: sheet.theme.nodeBorderHex, hasBorder: sheet.theme.hasNodeBorder)

        switch sheet.theme.branchStyle {
        case .curve: branchSegmented.selectedSegment = 0
        case .straight: branchSegmented.selectedSegment = 1
        case .rightAngle: branchSegmented.selectedSegment = 2
        }

        branchColorSegmented.selectedSegment = sheet.theme.multiColorBranches ? 0 : 1
        solidColorRowView?.isHidden = sheet.theme.multiColorBranches
        updateSolidColorSelection(sheet.theme.singleBranchHex)

        if let structIndex = Structure.allCases.firstIndex(of: sheet.structure) {
            structurePopup.selectItem(at: structIndex)
        }

        if !isHidden {
            let height = ceil(stack.fittingSize.height) + Self.headerHeight
            if frame.height != height {
                setFrameSize(NSSize(width: frame.width, height: height))
                canvas?.clampCanvasOptionsPosition()
            }
        }
    }

    private func updateThemeBorderSelection(hex: String?, hasBorder: Bool) {
        themeBorderColorRowView?.isHidden = !hasBorder
        guard hasBorder else { return }
        let targetHex = hex ?? macaronBorderColors[4].hex
        for btn in themeBorderColorButtons {
            btn.selectColor(targetHex)
        }
    }

    private func updateSolidColorSelection(_ hex: String?) {
        for btn in solidColorButtons {
            btn.selectColor(hex)
        }
    }
}

// MARK: - NonInteractiveTextField

private final class NonInteractiveTextField: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

// MARK: - DraggableHeaderView

private final class DraggableHeaderView: NSView {
    private var dragStartWindowPoint: NSPoint = .zero
    private var dragStartFrameOrigin: NSPoint = .zero
    weak var panel: CanvasOptionsView?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragStartWindowPoint = event.locationInWindow
        dragStartFrameOrigin = panel?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let panel, let superview = panel.superview else { return }
        let current = event.locationInWindow
        let dx = current.x - dragStartWindowPoint.x
        let dy = current.y - dragStartWindowPoint.y

        var newOrigin = NSPoint(
            x: dragStartFrameOrigin.x + dx,
            y: dragStartFrameOrigin.y - dy
        )

        let margin: CGFloat = 16
        let topMargin = panel.canvas?.topCanvasControlMargin ?? PageLayout.spacing
        let maxX = max(margin, superview.bounds.width - panel.frame.width - margin)
        let maxY = max(topMargin, superview.bounds.height - panel.frame.height - margin)
        newOrigin.x = max(margin, min(maxX, newOrigin.x))
        newOrigin.y = max(topMargin, min(maxY, newOrigin.y))
        panel.frame.origin = newOrigin
    }
}
