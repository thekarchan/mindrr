import AppKit
import MindKit

/// Shares AppKit colors across the toolbar and the map's panels for the same document.
@MainActor
struct CanvasChrome {
    let panel: NSColor
    let control: NSColor
    let separator: NSColor
    let text: NSColor
    let secondaryText: NSColor
    let accent: NSColor
    let selectedControl: NSColor
    let themeColor: NSColor

    init(theme: Theme) {
        let colors = CanvasChromeColors(theme: theme)
        panel = NSColor(cgColor: colors.panel) ?? .windowBackgroundColor
        control = NSColor(cgColor: colors.control) ?? .controlBackgroundColor
        separator = NSColor(cgColor: colors.separator) ?? .separatorColor
        text = NSColor(cgColor: colors.text) ?? .labelColor
        secondaryText = NSColor(cgColor: colors.secondaryText) ?? .secondaryLabelColor
        accent = NSColor(cgColor: colors.accent) ?? .controlAccentColor
        selectedControl = NSColor(cgColor: colors.selectedControl) ?? .controlAccentColor
        themeColor = NSColor(cgColor: colors.themeColor) ?? .controlAccentColor
    }
}
