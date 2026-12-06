import Foundation
import MindKit

/// Usage stays with the local account, independently of the shared icon library and map files.
@MainActor
enum MarkerPaletteUsage {
    static let didChange = Notification.Name("MapletMarkerPaletteUsageDidChange")
    private static let preferenceKey = "MapletMarkerPaletteUsage"

    private struct Usage: Codable {
        var count = 0
        var lastUsed = Date.distantPast
    }

    private static var usage: [Marker: Usage] = {
        guard let data = UserDefaults.standard.data(forKey: preferenceKey) else { return [:] }
        return (try? JSONDecoder().decode([Marker: Usage].self, from: data)) ?? [:]
    }()
    private static var customIcons: [UUID: ImportedMarkerIcon] = [:]
    private(set) static var libraryIcons: [ImportedMarkerIcon] = []
    private static var libraryLoaded = false
    private static var loadingLibrary = false

    static func loadLibraryIfNeeded() {
        guard !libraryLoaded, !loadingLibrary else { return }
        loadingLibrary = true
        Task {
            let library = await Task.detached(priority: .utility) { try? SharedMarkerFolder.load() }.value
            loadingLibrary = false
            if !libraryLoaded, let library { updateLibrary(library.entries) }
        }
    }

    static func updateLibrary(_ entries: [MarkerIconLibrary.Entry]) {
        libraryLoaded = true
        libraryIcons = entries.map(\.icon)
        customIcons.removeAll(keepingCapacity: true)
        for entry in entries where usage[.custom(entry.icon.id)] != nil {
            customIcons[entry.icon.id] = entry.icon
        }
        notify()
    }

    static func record(_ marker: Marker, icon: ImportedMarkerIcon? = nil) {
        usage[marker, default: Usage()].count += 1
        usage[marker]?.lastUsed = Date()
        if let icon { customIcons[icon.id] = icon }
        UserDefaults.standard.set(try? JSONEncoder().encode(usage), forKey: preferenceKey)
        notify()
    }

    static func remove(_ marker: Marker) {
        usage.removeValue(forKey: marker)
        if case .custom(let id) = marker { customIcons.removeValue(forKey: id) }
        UserDefaults.standard.set(try? JSONEncoder().encode(usage), forKey: preferenceKey)
        notify()
    }

    static func mostUsed(excluding hidden: Set<Marker>, limit: Int) -> [(Marker, ImportedMarkerIcon?)] {
        var available: [(Marker, ImportedMarkerIcon?, Usage)] = []
        for (marker, count) in usage where !hidden.contains(marker) {
            if case .custom(let id) = marker {
                if let icon = customIcons[id] { available.append((marker, icon, count)) }
            } else {
                available.append((marker, nil, count))
            }
        }
        available.sort {
            if $0.2.lastUsed != $1.2.lastUsed { return $0.2.lastUsed > $1.2.lastUsed }
            return $0.2.count > $1.2.count
        }
        return available.prefix(limit).map { ($0.0, $0.1) }
    }

    private static func notify() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}
