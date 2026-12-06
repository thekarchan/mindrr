import AppKit

extension NSSearchField {
    func useMagnifyingGlassSymbol() {
        let configuration = NSImage.SymbolConfiguration(
            pointSize: NSFont.systemFontSize(for: controlSize),
            weight: .regular
        )
        guard let searchButton = (cell as? NSSearchFieldCell)?.searchButtonCell,
              let symbol = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return }

        searchButton.image = symbol
        needsDisplay = true
    }
}
