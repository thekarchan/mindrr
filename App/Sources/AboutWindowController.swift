import AppKit

/// Shows Mindrr's version and minimum macOS requirement.
final class AboutWindowController: NSWindowController {
    static let shared = AboutWindowController()

    private static let minimumContentWidth: CGFloat = 340

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.minimumContentWidth, height: 170),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentMinSize.width = Self.minimumContentWidth

        super.init(window: window)
        reloadLanguage()
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLanguage), name: AppLanguage.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func reloadLanguage() {
        guard let window else { return }
        window.title = String(localized: "About Mindrr")

        let inset = PageLayout.spacing
        let header = NSStackView(views: [makeIcon(), makeInformation()])
        header.alignment = .centerY
        header.spacing = inset

        let footer = makeFooter()
        let content = NSStackView(views: [header, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = inset

        let container = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: inset),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset),
            footer.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])

        let size = container.fittingSize
        window.contentView = container
        window.setContentSize(NSSize(width: max(Self.minimumContentWidth, ceil(size.width)), height: ceil(size.height)))
    }

    private func makeIcon() -> NSImageView {
        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 60),
            iconView.heightAnchor.constraint(equalToConstant: 60)
        ])
        return iconView
    }

    private func makeInformation() -> NSStackView {
        let name = NSTextField(labelWithString: "Mindrr")
        name.font = .systemFont(ofSize: 22, weight: .semibold)

        let details = NSStackView(views: [name])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 4

        let info = Bundle.main.infoDictionary
        if let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty {
            details.addArrangedSubview(detail(String(localized: "Version \(version)")))
        }
        if let minimum = info?["LSMinimumSystemVersion"] as? String, !minimum.isEmpty {
            details.addArrangedSubview(detail(String(localized: "Requires macOS \(minimum) or later")))
        }
        return details
    }

    private func detail(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 12)
        field.textColor = .secondaryLabelColor
        field.isSelectable = true
        return field
    }

    private func makeFooter() -> NSStackView {
        let copyright = NSTextField(labelWithString: String(localized: "© 2026 Mindrr · GPL-3.0"))
        copyright.font = .systemFont(ofSize: 11)
        copyright.textColor = .secondaryLabelColor

        let title = String(localized: "Website")
        let website = NSButton(title: title, target: self, action: #selector(openWebsite(_:)))
        website.bezelStyle = .inline
        website.isBordered = false
        website.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor
        ])

        let footer = NSStackView(views: [copyright, NSView(), website])
        footer.distribution = .fill
        footer.alignment = .centerY
        footer.spacing = PageLayout.spacing / 2
        return footer
    }

    @objc private func openWebsite(_ sender: Any?) {
        guard let url = URL(string: "https://github.com/thekarchan/mindrr") else { return }
        NSWorkspace.shared.open(url)
    }

    func show() {
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
