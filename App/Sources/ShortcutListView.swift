import AppKit

/// The searchable shortcut reference used in Settings and in the shortcut guide panel.
final class ShortcutListView: NSView, NSSearchFieldDelegate {
    private static let cardPadding: CGFloat = 16

    private let inPanel: Bool
    private let search = ShortcutSearchField()
    private let scroll = NSScrollView()
    private let document = ShortcutScrollDocument()
    private let rows = NSStackView()
    private var heading: NSTextField?
    private var headerSlot: NSView?
    private var headerPosition: NSLayoutConstraint?

    var query: String { search.stringValue }

    init(settingsForm: NSView? = nil, horizontalInset: CGFloat = PageLayout.spacing, query: String = "") {
        inPanel = settingsForm == nil
        super.init(frame: .zero)

        search.delegate = self
        search.focusRingType = .none
        search.sendsSearchStringImmediately = true
        search.controlSize = .regular
        search.font = .systemFont(ofSize: 13)
        search.stringValue = query
        search.translatesAutoresizingMaskIntoConstraints = false
        search.heightAnchor.constraint(equalToConstant: 28).isActive = true

        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = inPanel ? 0 : 4
        let rowInset = inPanel ? 0 : horizontalInset
        let cardInset = inPanel ? horizontalInset : 0
        rows.edgeInsets = NSEdgeInsets(top: inPanel ? 14 : 4, left: cardInset,
                                      bottom: PageLayout.spacing, right: cardInset)
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: rowInset),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -rowInset)
        ])

        if let settingsForm {
            configureSettingsHeader(after: settingsForm, inset: horizontalInset)
        } else {
            addSubview(search)
            let divider = separator()
            addSubview(divider)
            NSLayoutConstraint.activate([
                search.topAnchor.constraint(equalTo: topAnchor, constant: 12),
                search.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalInset),
                search.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalInset),
                divider.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 12),
                divider.leadingAnchor.constraint(equalTo: leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor),
                scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
                rows.topAnchor.constraint(equalTo: document.topAnchor)
            ])
        }
        reloadLanguage()
    }

    private func configureSettingsHeader(after form: NSView, inset: CGFloat) {
        let divider = separator()
        let heading = NSTextField(labelWithString: "")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = .labelColor
        self.heading = heading

        let slot = NSView()
        let header = ShortcutSearchHeader()
        headerSlot = slot
        for view in [form, slot, header] {
            view.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(view)
        }
        for view in [divider, heading, search] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
        }

        let top = header.topAnchor.constraint(equalTo: slot.topAnchor)
        headerPosition = top
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            form.topAnchor.constraint(equalTo: document.topAnchor),
            form.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            slot.topAnchor.constraint(equalTo: form.bottomAnchor),
            slot.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            slot.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            slot.heightAnchor.constraint(equalTo: header.heightAnchor),
            rows.topAnchor.constraint(equalTo: slot.bottomAnchor),
            top,
            header.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            divider.topAnchor.constraint(equalTo: header.topAnchor),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: inset),
            divider.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -inset),
            heading.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 16),
            heading.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: inset),
            search.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            search.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -10),
            search.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            search.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -inset)
        ])
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateStickyHeader),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    override func layout() {
        super.layout()
        updateStickyHeader()
    }

    @objc private func updateStickyHeader() {
        guard let headerSlot, let headerPosition else { return }
        let displacement = max(0, scroll.documentVisibleRect.minY - headerSlot.frame.minY)
        if headerPosition.constant != displacement {
            headerPosition.constant = displacement
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func reloadLanguage() {
        heading?.stringValue = String(localized: "Keyboard Shortcuts")
        let title = String(localized: "Search Shortcuts")
        search.placeholderString = title
        search.setAccessibilityLabel(title)
        reloadRows()
    }

    func controlTextDidChange(_ notification: Notification) {
        reloadRows()
    }

    private func reloadRows() {
        let previousScrollY = scroll.documentVisibleRect.minY
        for row in rows.arrangedSubviews {
            rows.removeArrangedSubview(row)
            row.removeFromSuperview()
        }

        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = ShortcutSection.allItems
        let matches = query.isEmpty ? all : all.filter {
            $0.title.localizedStandardContains(query) ||
            $0.key.localizedStandardContains(query) ||
            $0.aliases.contains { $0.localizedStandardContains(query) }
        }

        let sorted = matches.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }

        if sorted.isEmpty {
            let empty = NSTextField(labelWithString: String(localized: "No matching shortcuts"))
            empty.font = .systemFont(ofSize: 13)
            empty.textColor = .secondaryLabelColor
            rows.addArrangedSubview(empty)
        } else {
            let list = inPanel ? makeCardList() : rows
            for (index, item) in sorted.enumerated() {
                let row = makeShortcutRow(item, isAlternate: inPanel && index % 2 == 1)
                list.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
            }
        }

        layoutSubtreeIfNeeded()
        let scrollY = headerSlot.map { max(0, min(previousScrollY, $0.frame.minY)) } ?? 0
        scroll.contentView.scroll(to: CGPoint(x: 0, y: scrollY))
        scroll.reflectScrolledClipView(scroll.contentView)
        updateStickyHeader()
    }

    private func makeCardList() -> NSStackView {
        let card = ShortcutCardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        list.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(list)
        rows.addArrangedSubview(card)
        NSLayoutConstraint.activate([
            card.widthAnchor.constraint(equalTo: rows.widthAnchor, constant: -2 * PageLayout.spacing),
            list.topAnchor.constraint(equalTo: card.topAnchor),
            list.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: card.trailingAnchor)
        ])
        return list
    }

    private func makeShortcutRow(_ item: ShortcutSection.Item, isAlternate: Bool) -> NSView {
        let inset = inPanel ? Self.cardPadding : 0
        let row: NSView
        if isAlternate {
            let stripedRow = ShortcutRowView()
            stripedRow.isAlternate = true
            row = stripedRow
        } else {
            row = NSView()
        }
        row.translatesAutoresizingMaskIntoConstraints = false

        let description = NSTextField(labelWithString: item.title)
        description.font = .systemFont(ofSize: 13, weight: .regular)
        description.textColor = .labelColor
        description.lineBreakMode = .byTruncatingTail
        description.isBezeled = false
        description.drawsBackground = false
        description.isEditable = false
        description.isSelectable = false
        description.translatesAutoresizingMaskIntoConstraints = false

        let badge = KeyBadgeView(key: item.key)
        badge.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(description)
        row.addSubview(badge)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: inPanel ? 36 : 30),
            description.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: inset),
            description.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            description.trailingAnchor.constraint(lessThanOrEqualTo: badge.leadingAnchor, constant: -14),
            badge.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -inset),
            badge.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ])
        return row
    }

    private func separator() -> NSBox {
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return divider
    }
}

/// The sticky header covers the rows as they pass underneath it.
private final class ShortcutSearchHeader: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
    }
}

/// Keeps the SF Symbol proportional while retaining the native search and clear hit areas.
private final class ShortcutSearchField: NSSearchField {
    private let symbol = NSImageView()

    init() {
        super.init(frame: .zero)
        (cell as? NSSearchFieldCell)?.searchButtonCell?.image = nil
        (cell as? NSSearchFieldCell)?.searchButtonCell?.alternateImage = nil
        symbol.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        symbol.contentTintColor = .secondaryLabelColor
        symbol.imageScaling = .scaleProportionallyDown
        symbol.setAccessibilityElement(false)
        addSubview(symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        guard let cell = cell as? NSSearchFieldCell else { return }
        let slot = cell.searchButtonRect(forBounds: bounds)
        let side: CGFloat = 14
        symbol.frame = NSRect(x: slot.midX - side / 2, y: slot.midY - side / 2, width: side, height: side)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === symbol ? self : hit
    }
}

private final class ShortcutScrollDocument: NSView {
    override var isFlipped: Bool { true }
}

private final class ShortcutRowView: NSView {
    override var wantsUpdateLayer: Bool { true }

    var isAlternate: Bool = false {
        didSet {
            updateTheme()
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        updateTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateLayer() {
        super.updateLayer()
        updateTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTheme()
        needsDisplay = true
    }

    private func updateTheme() {
        guard isAlternate else {
            layer?.backgroundColor = NSColor.clear.cgColor
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = isDark
            ? NSColor(white: 1.0, alpha: 0.05).cgColor
            : NSColor(white: 0.0, alpha: 0.035).cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isAlternate else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bg = isDark
            ? NSColor(white: 1.0, alpha: 0.05)
            : NSColor(white: 0.0, alpha: 0.035)
        bg.setFill()
        dirtyRect.fill()
    }
}

private final class KeyBadgeView: NSView {
    override var wantsUpdateLayer: Bool { true }

    private let label = NSTextField(labelWithString: "")

    init(key: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1

        label.stringValue = key
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -7),
            heightAnchor.constraint(equalToConstant: 24)
        ])
        updateTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize {
        let labelWidth = ceil(label.intrinsicContentSize.width)
        return NSSize(width: max(26, labelWidth + 14), height: 24)
    }

    override func updateLayer() {
        super.updateLayer()
        updateTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTheme()
        needsDisplay = true
    }

    private func updateTheme() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.borderColor = isDark
            ? NSColor(white: 1.0, alpha: 0.22).cgColor
            : NSColor(white: 0.0, alpha: 0.18).cgColor
        layer?.backgroundColor = isDark
            ? NSColor(white: 1.0, alpha: 0.12).cgColor
            : NSColor(white: 1.0, alpha: 0.9).cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark
            ? NSColor(white: 1.0, alpha: 0.12)
            : NSColor(white: 1.0, alpha: 0.9)
        let stroke = isDark
            ? NSColor(white: 1.0, alpha: 0.22)
            : NSColor(white: 0.0, alpha: 0.18)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

private final class ShortcutCardView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        updateTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func updateLayer() {
        super.updateLayer()
        updateTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTheme()
        needsDisplay = true
    }

    private func updateTheme() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.borderColor = isDark
            ? NSColor(white: 1.0, alpha: 0.16).cgColor
            : NSColor(white: 0.0, alpha: 0.12).cgColor
        layer?.backgroundColor = isDark
            ? NSColor(white: 1.0, alpha: 0.05).cgColor
            : NSColor(white: 0.0, alpha: 0.03).cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let fill = isDark
            ? NSColor(white: 1.0, alpha: 0.05)
            : NSColor(white: 0.0, alpha: 0.03)
        let stroke = isDark
            ? NSColor(white: 1.0, alpha: 0.16)
            : NSColor(white: 0.0, alpha: 0.12)
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        fill.setFill()
        path.fill()
        stroke.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
