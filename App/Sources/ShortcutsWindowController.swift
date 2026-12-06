import AppKit

/// Keeps the reference available next to the user's document.
final class ShortcutsWindowController: NSWindowController {
    static let shared = ShortcutsWindowController()

    private let shortcuts = ShortcutListView()

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 580),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.contentMinSize = NSSize(width: 440, height: 320)
        panel.isReleasedWhenClosed = false
        panel.contentView = shortcuts
        panel.center()
        super.init(window: panel)
        panel.title = String(localized: "Keyboard Shortcuts")
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLanguage), name: AppLanguage.didChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func reloadLanguage() {
        window?.title = String(localized: "Keyboard Shortcuts")
        shortcuts.reloadLanguage()
    }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
