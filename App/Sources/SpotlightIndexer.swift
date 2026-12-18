import CoreSpotlight
import Foundation
import MindKit
import UniformTypeIdentifiers

/// Indexes individual topics so a search result can return to its exact position.
final class SpotlightIndexer {
    static let shared = SpotlightIndexer()

    struct Location {
        enum Target: Codable {
            case native(sheet: UUID, topic: UUID)
            // XMind parsing assigns fresh UUIDs on each open.
            case xmind(sheet: Int, indices: [Int])
            case legacySheet(Int)
        }

        let url: URL
        let target: Target

        private static let targetEncoder = JSONEncoder()
        private static let targetDecoder = JSONDecoder()

        var identifier: String? {
            guard let data = try? Self.targetEncoder.encode(target),
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            components.fragment = data.base64EncodedString()
            return components.string
        }

        init(url: URL, target: Target) {
            self.url = url
            self.target = target
        }

        init?(identifier: String) {
            if var components = URLComponents(string: identifier), components.scheme == "file",
               let fragment = components.fragment, let data = Data(base64Encoded: fragment),
               let target = try? Self.targetDecoder.decode(Target.self, from: data) {
                components.fragment = nil
                guard let url = components.url, url.isFileURL else { return nil }
                self.init(url: url, target: target)
            } else if identifier.hasPrefix("/"),
                      let suffix = identifier.range(of: "#sheet-", options: .backwards),
                      let index = Int(identifier[suffix.upperBound...]), index >= 0 {
                self.init(url: URL(fileURLWithPath: String(identifier[..<suffix.lowerBound])), target: .legacySheet(index))
            } else {
                return nil
            }
        }

        func resolve(in document: MindMapDocument) -> (sheetID: UUID, topicID: UUID?)? {
            switch target {
            case .native(let sheetID, let topicID):
                guard let sheet = document.sheets.first(where: { $0.id == sheetID }) else { return nil }
                return (sheetID, sheet.topic(withID: topicID)?.id)
            case .xmind(let index, let indices):
                guard document.sheets.indices.contains(index) else { return nil }
                let sheet = document.sheets[index]
                var topic = sheet.root
                for index in indices {
                    guard topic.children.indices.contains(index) else { return (sheet.id, nil) }
                    topic = topic.children[index]
                }
                return (sheet.id, topic.id)
            case .legacySheet(let index):
                guard document.sheets.indices.contains(index) else { return nil }
                return (document.sheets[index].id, nil)
            }
        }
    }

    private let queue = DispatchQueue(label: "com.maplet.spotlight", qos: .utility)
    private var pending: [URL: MindMapDocument] = [:]
    private var isUpdating = false

    private init() {}

    func index(document: MindMapDocument, at url: URL) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        queue.async {
            self.pending[url.standardizedFileURL] = document
            self.updateNextDocument()
        }
    }

    func remove(at url: URL) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let standardized = url.standardizedFileURL
        queue.async {
            self.pending.removeValue(forKey: standardized)
            CSSearchableIndex.default().deleteSearchableItems(
                withDomainIdentifiers: [standardized.absoluteString],
                completionHandler: nil
            )
        }
    }

    private func updateNextDocument() {
        guard !isUpdating, let (url, document) = pending.first else { return }
        pending.removeValue(forKey: url)
        isUpdating = true

        let domain = url.absoluteString
        let index = CSSearchableIndex.default()
        let items = makeItems(document: document, url: url, domain: domain)
        let legacyIDs = document.sheets.indices.map { "\(url.path)#sheet-\($0)" }
        if !legacyIDs.isEmpty { index.deleteSearchableItems(withIdentifiers: legacyIDs, completionHandler: nil) }
        // Serialise replacement so a slower save cannot restore deleted or renamed topics.
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            index.indexSearchableItems(items) { _ in
                self.queue.async {
                    self.isUpdating = false
                    self.updateNextDocument()
                }
            }
        }
    }

    private func makeItems(document: MindMapDocument, url: URL, domain: String) -> [CSSearchableItem] {
        let isXMind = url.pathExtension.lowercased() == "xmind"
        let contentType = UTType(filenameExtension: url.pathExtension) ?? .data
        let documentName = url.deletingPathExtension().lastPathComponent
        var items: [CSSearchableItem] = []
        for (sheetIndex, sheet) in document.sheets.enumerated() {
            func collect(_ topic: Topic, indices: [Int]) {
                let title = topic.title.plain.trimmingCharacters(in: .whitespacesAndNewlines)
                let note = topic.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !title.isEmpty || !note.isEmpty {
                    let target: Location.Target = isXMind
                        ? .xmind(sheet: sheetIndex, indices: indices)
                        : .native(sheet: sheet.id, topic: topic.id)
                    if let identifier = Location(url: url, target: target).identifier {
                        let attributes = CSSearchableItemAttributeSet(contentType: contentType)
                        attributes.title = title.isEmpty ? String(note.prefix(80)) : title
                        attributes.contentDescription = [documentName, sheet.title, String(note.prefix(160))]
                            .filter { !$0.isEmpty }.joined(separator: " • ")
                        attributes.textContent = [title, note].joined(separator: "\n")
                        items.append(CSSearchableItem(uniqueIdentifier: identifier, domainIdentifier: domain,
                                                      attributeSet: attributes))
                    }
                }
                for (index, child) in topic.children.enumerated() {
                    collect(child, indices: indices + [index])
                }
            }
            collect(sheet.root, indices: [])
            if !isXMind {
                for map in sheet.additionalRoots { collect(map.topic, indices: []) }
                for summary in sheet.summaries { collect(summary.summaryTopic, indices: []) }
            }
        }
        return items
    }
}
