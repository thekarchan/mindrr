import AppKit
import MindKit

enum TopicMarkerGroup: CaseIterable {
    case symbols
    case progress
    case priority

    var title: String {
        switch self {
        case .symbols: String(localized: "Symbols")
        case .progress: String(localized: "Progress")
        case .priority: String(localized: "Priority")
        }
    }

    var markers: [Marker] {
        switch self {
        case .symbols: [.flag, .star, .question] + Marker.Symbol.allCases.map(Marker.symbol)
        case .progress: (0...8).map(Marker.progress)
        case .priority: (0...20).map(Marker.number)
        }
    }

    static func title(for marker: Marker) -> String {
        switch marker {
        case .flag:
            String(localized: "🚩 Flag")
        case .star:
            String(localized: "⭐ Star")
        case .question:
            String(localized: "❓ Question")
        case .symbol(let symbol):
            "\(symbol.glyph) \(symbolName(symbol))"
        default:
            name(for: marker)
        }
    }

    static func name(for marker: Marker) -> String {
        switch marker {
        case .number(let number), .priority(let number):
            String(localized: "Priority \(number)")
        case .progress(let step):
            String(localized: "Progress \((Double(step) / 8).formatted(.percent.precision(.fractionLength(0...1))))")
        case .flag:
            String(localized: "Flag")
        case .star:
            String(localized: "Star")
        case .question:
            String(localized: "Question")
        case .symbol(let symbol):
            symbolName(symbol)
        case .custom:
            String(localized: "Custom Icon")
        }
    }

    private static func symbolName(_ symbol: Marker.Symbol) -> String {
        switch symbol {
        case .check: String(localized: "Checked")
        case .waiting: String(localized: "Waiting")
        case .attention: String(localized: "Needs Attention")
        case .idea: String(localized: "Idea")
        case .smile: String(localized: "Smile")
        }
    }

    @MainActor
    func addItems(to menu: NSMenu, target: AnyObject?, action: Selector, usesShortcuts: Bool = false) {
        for marker in markers {
            let shortcut: String
            if usesShortcuts {
                if case .number(let level) = marker, (1...3).contains(level) {
                    shortcut = String(level)
                } else if case .priority(let level) = marker, (1...3).contains(level) {
                    shortcut = String(level)
                } else {
                    shortcut = ""
                }
            } else {
                shortcut = ""
            }
            let item = menu.addItem(withTitle: Self.title(for: marker), action: action, keyEquivalent: shortcut)
            item.target = target
            item.representedObject = marker
        }
    }

    @MainActor
    static func menu(target: AnyObject?, action: Selector, clearAction: Selector, usesShortcuts: Bool = false) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Markers"))
        addGroups(to: menu, target: target, action: action, usesShortcuts: usesShortcuts)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Clear All Markers"), action: clearAction, keyEquivalent: "").target = target
        return menu
    }

    @MainActor
    static func addGroups(to menu: NSMenu, target: AnyObject?, action: Selector, usesShortcuts: Bool = false) {
        for group in allCases {
            let submenu = NSMenu(title: group.title)
            group.addItems(to: submenu, target: target, action: action, usesShortcuts: usesShortcuts)
            menu.addItem(withTitle: group.title, action: nil, keyEquivalent: "").submenu = submenu
        }
    }
}
