import AppKit
import MindKit

/// Floating options capsule presented next to a selected relationship arrow.
///
/// Keeps label editing and connection removal close to the selected line.
final class RelationshipOptionsView: NSView {
    private static let buttonSize: CGFloat = 24

    weak var canvas: MindrrCanvasView?
    var relationshipID: UUID?

    private let background = NSView()
    private let labelButton = NSButton()
    private let deleteButton = NSButton()
    private let stackView = NSStackView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 0.5
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        background.wantsLayer = true
        background.layer?.masksToBounds = true
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        setupButtons()
        setFrameSize(stackView.fittingSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        background.layer?.cornerRadius = radius
        layer?.cornerRadius = radius
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func applyChrome(_ chrome: CanvasChrome) {
        background.layer?.backgroundColor = chrome.panel.cgColor
        layer?.borderColor = chrome.separator.cgColor
        for button in [labelButton, deleteButton] {
            button.contentTintColor = chrome.text
        }
    }

    private func setupButtons() {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .horizontal
        stackView.spacing = 6
        stackView.alignment = .centerY
        stackView.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        configureButton(labelButton, icon: "pencil", toolTip: String(localized: "Edit Label")) { [weak self] in
            guard let self, let id = self.relationshipID else { return }
            self.canvas?.editRelationshipLabel(id: id)
        }

        configureButton(deleteButton, icon: "trash", toolTip: String(localized: "Delete Relationship (⌫)")) { [weak self] in
            guard let self, let id = self.relationshipID else { return }
            self.canvas?.deleteRelationship(id: id)
        }

        stackView.addArrangedSubview(labelButton)
        stackView.addArrangedSubview(deleteButton)
    }

    private func configureButton(_ button: NSButton, icon: String, toolTip: String, action: @escaping () -> Void) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: toolTip)
        button.imageScaling = .scaleProportionallyDown
        button.toolTip = toolTip
        button.contentTintColor = .labelColor
        button.target = self
        button.action = #selector(buttonClicked(_:))
        button.wantsLayer = true
        button.layer?.cornerRadius = 6

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.buttonSize),
            button.heightAnchor.constraint(equalToConstant: Self.buttonSize)
        ])

        actions[button] = action
    }

    private var actions: [NSButton: () -> Void] = [:]

    @objc private func buttonClicked(_ sender: NSButton) {
        actions[sender]?()
    }

    func update(relationship: Relationship, in canvas: MindrrCanvasView) {
        self.canvas = canvas
        self.relationshipID = relationship.id
    }
}
