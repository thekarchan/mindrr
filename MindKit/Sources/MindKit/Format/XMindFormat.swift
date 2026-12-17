import Foundation

/// Bidirectional reader and writer for XMind (`.xmind`) packages.
///
/// Reads modern and legacy XMind maps while reporting unsupported content.
public enum XMindFormat {
    /// Lets callers report detached branches that have no equivalent in Mindrr's tree.
    public struct ImportResult {
        public let document: MindMapDocument
        public let skippedDetachedBranches: Int
        /// Counts image references that cannot yet be represented in the imported document.
        public let skippedImages: Int
        /// Image bytes needed to render and save the imported topics.
        public let resources: [String: Data]
    }

    /// Errors encountered while importing or exporting `.xmind` files.
    public enum Error: Swift.Error, LocalizedError, CustomStringConvertible, Sendable {
        case corruptedArchive(String)
        case missingContent(String)
        case malformedData(String)
        case exportFailed(String)

        public var description: String {
            switch self {
            case .corruptedArchive(let msg):
                return "Corrupt XMind package: \(msg)"
            case .missingContent(let msg):
                return "The XMind package is missing content: \(msg)"
            case .malformedData(let msg):
                return "Invalid XMind data: \(msg)"
            case .exportFailed(let msg):
                return "Failed to export XMind: \(msg)"
            }
        }

        public var errorDescription: String? { description }
    }

    // MARK: - Reading

    /// Reads an `.xmind` ZIP archive into a MindMapDocument.
    ///
    /// Checks for modern `content.json` first (supporting both array and wrapped object formats),
    /// falling back to legacy XMind 8 `content.xml` if needed. Use `readWithReport` when
    /// rendering or saving images, because their bytes live outside the returned model.
    public static func read(archiveData: Data) throws -> MindMapDocument {
        try readWithReport(archiveData: archiveData).document
    }

    /// Gives the import UI the source data and enough detail to disclose skipped detached branches.
    public static func readWithReport(archiveData: Data) throws -> ImportResult {
        let entries: [String: Data]
        do {
            entries = try ZipArchive.readEntries(from: archiveData)
        } catch {
            throw Error.corruptedArchive(error.localizedDescription)
        }

        // 1. Try modern content.json
        if let jsonBytes = entries["content.json"] {
            return try parseModernContentJSON(jsonBytes, entries: entries)
        }

        // 2. Fall back to XMind 8 content.xml
        if let xmlBytes = entries["content.xml"] {
            let imageResources = XMindRasterResources(entries: entries)
            let parser = LegacyXMLParser(imageResources: imageResources)
            let document = try parser.parse(data: xmlBytes)
            return ImportResult(
                document: document,
                skippedDetachedBranches: 0,
                skippedImages: imageResources.skippedImages,
                resources: imageResources.resources
            )
        }

        throw Error.missingContent("Neither 'content.json' nor 'content.xml' was found in the archive.")
    }

    // MARK: - Modern JSON Parser

    private static func parseModernContentJSON(_ data: Data, entries: [String: Data]) throws -> ImportResult {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw Error.malformedData("JSON syntax error in content.json: \(error.localizedDescription)")
        }

        let rawSheets: [[String: Any]]
        if let array = jsonObject as? [[String: Any]] {
            rawSheets = array
        } else if let dict = jsonObject as? [String: Any], let array = dict["sheets"] as? [[String: Any]] {
            rawSheets = array
        } else {
            throw Error.malformedData("Root of content.json is neither an array nor a {sheets: []} dictionary.")
        }

        var sheets: [Sheet] = []
        var skippedDetachedBranches = 0
        let imageResources = XMindRasterResources(entries: entries)
        for rawSheet in rawSheets {
            let title = rawSheet["title"] as? String ?? "Canvas"
            guard var rawRootTopic = rawSheet["rootTopic"] as? [String: Any] else { continue }

            let structureClass = (rawRootTopic["structureClass"] as? String) ?? (rawSheet["structureClass"] as? String) ?? ""
            let structure = mapStructure(structureClass)
            var topicIDs: [String: UUID] = [:]
            var summaries: [Summary] = []
            var positionedTopics: [(topic: [String: Any], center: CGPoint)] = []
            if var children = rawRootTopic["children"] as? [String: Any],
               let detached = children["detached"] as? [Any] {
                children["detached"] = detached.filter { value in
                    guard let topic = value as? [String: Any], let position = topic["position"] as? [String: Any],
                          let x = position["x"] as? Double, let y = position["y"] as? Double,
                          x.isFinite, y.isFinite else { return true }
                    positionedTopics.append((topic, CGPoint(x: x, y: y)))
                    return false
                }
                rawRootTopic["children"] = children
            }
            let root = parseModernTopic(rawRootTopic, topicIDs: &topicIDs, summaries: &summaries,
                                        skippedDetachedBranches: &skippedDetachedBranches, imageResources: imageResources)
            let additionalRoots = positionedTopics.map { item in
                let topic = parseModernTopic(item.topic, topicIDs: &topicIDs, summaries: &summaries,
                                             skippedDetachedBranches: &skippedDetachedBranches, imageResources: imageResources)
                return PositionedTopic(topic: topic, center: item.center)
            }
            let relationships = (rawSheet["relationships"] as? [[String: Any]] ?? []).compactMap { raw -> Relationship? in
                guard let source = raw["end1Id"] as? String, let destination = raw["end2Id"] as? String,
                      let from = topicIDs[source], let to = topicIDs[destination] else { return nil }
                return Relationship(from: from, to: to, label: (raw["title"] as? String).map { RichText($0) })
            }

            let sheet = Sheet(
                id: UUID(),
                title: title,
                structure: structure,
                theme: .light,
                root: root,
                additionalRoots: additionalRoots,
                relationships: relationships,
                summaries: summaries
            )
            sheets.append(sheet)
        }

        guard !sheets.isEmpty else {
            throw Error.malformedData("No valid sheets found in XMind content.json.")
        }

        return ImportResult(document: MindMapDocument(sheets: sheets), skippedDetachedBranches: skippedDetachedBranches,
                            skippedImages: imageResources.skippedImages, resources: imageResources.resources)
    }

    private static func parseModernTopic(
        _ dict: [String: Any], topicIDs: inout [String: UUID], summaries: inout [Summary],
        skippedDetachedBranches: inout Int, imageResources: XMindRasterResources
    ) -> Topic {
        let id = UUID()
        if let sourceID = dict["id"] as? String { topicIDs[sourceID] = id }
        let rawTitle = dict["title"] as? String ?? ""
        var richText = RichText(rawTitle)

        // Check for rich text runs
        if let attributedTitle = dict["attributedTitle"] as? [[String: Any]], !attributedTitle.isEmpty {
            var runs: [TextRun] = []
            for item in attributedTitle {
                if let text = item["text"] as? String {
                    runs.append(TextRun(text: text))
                }
            }
            if !runs.isEmpty {
                richText = RichText(runs: runs)
            }
        }

        // Branch folding
        let branch = dict["branch"] as? String
        let isCollapsed = (dict["collapsed"] as? Bool) ?? (branch == "folded")

        let image = imageResources.image(from: dict["image"])

        // Markers
        var markers: [Marker] = []
        if let rawMarkers = dict["markers"] as? [[String: Any]] {
            for m in rawMarkers {
                if let markerId = m["markerId"] as? String, let mapped = mapMarker(markerId) {
                    markers.append(mapped)
                }
            }
        }

        // Note
        var note: String?
        if let notesDict = dict["notes"] as? [String: Any],
           let plainDict = notesDict["plain"] as? [String: Any],
           let content = plainDict["content"] as? String {
            note = content
        }

        // Link
        var link: URL?
        if let href = dict["href"] as? String, let url = URL(string: href) {
            link = url
        }

        // Only positioned detached topics at the sheet root become separate maps.
        var children: [Topic] = []
        let childrenDict = dict["children"] as? [String: Any] ?? [:]
        skippedDetachedBranches += (childrenDict["detached"] as? [Any])?.count ?? 0
        if let attached = childrenDict["attached"] as? [[String: Any]] {
            for childDict in attached {
                children.append(parseModernTopic(childDict, topicIDs: &topicIDs, summaries: &summaries,
                                                 skippedDetachedBranches: &skippedDetachedBranches, imageResources: imageResources))
            }
        }
        if let definitions = dict["summaries"] as? [[String: Any]],
           let summaryTopics = childrenDict["summary"] as? [[String: Any]] {
            for definition in definitions {
                guard let id = definition["topicId"] as? String,
                      let rawSummary = summaryTopics.first(where: { $0["id"] as? String == id }),
                      let range = childRange(definition["range"] as? String),
                      children.indices.contains(range.lowerBound), children.indices.contains(range.upperBound) else { continue }
                let summary = parseModernTopic(rawSummary, topicIDs: &topicIDs, summaries: &summaries,
                                               skippedDetachedBranches: &skippedDetachedBranches, imageResources: imageResources)
                summaries.append(Summary(topicIDs: children[range].map(\.id), summaryTopic: summary))
            }
        }

        return Topic(
            id: id,
            title: richText,
            collapsed: isCollapsed,
            children: children,
            style: nil,
            markers: markers,
            note: note,
            link: link,
            image: image
        )
    }

    private static func childRange(_ value: String?) -> ClosedRange<Int>? {
        guard let value, value.first == "(", value.last == ")" else { return nil }
        let parts = value.dropFirst().dropLast().split(separator: ",")
        guard parts.count == 2,
              let start = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let end = Int(parts[1].trimmingCharacters(in: .whitespaces)),
              start >= 0, start <= end else { return nil }
        return start...end
    }

    private static func mapStructure(_ str: String) -> Structure {
        switch str {
        case "org.xmind.ui.logic.right", "org.xmind.ui.brace.right", "org.xmind.ui.logic.left":
            return .logicRight
        case "org.xmind.ui.logic.balanced", "org.xmind.ui.map.unbalanced":
            return .logicBalanced
        case "org.xmind.ui.org-chart.down", "org.xmind.ui.tree.right":
            return .orgChart
        case "org.xmind.ui.fishbone.leftHeaded":
            return .fishbone
        default:
            return .logicRight
        }
    }

    private static let progressMarkerIDs = [
        "task-start", "task-oct", "task-quarter", "task-3oct", "task-half",
        "task-5oct", "task-3quar", "task-7oct", "task-done"
    ]

    private static func markerID(for symbol: Marker.Symbol) -> String {
        switch symbol {
        case .check: "symbol-right"
        case .waiting: "symbol-hourglass"
        case .attention: "symbol-attention"
        case .idea: "symbol-idea"
        case .smile: "smiley-smile"
        }
    }

    private static func mapMarker(_ id: String) -> Marker? {
        if id.hasPrefix("number-"), let num = Int(id.dropFirst("number-".count)), num >= 0, num <= 20 {
            return .number(num)
        }
        if id.hasPrefix("priority-"), let num = Int(id.dropFirst("priority-".count)), num >= 1, num <= 9 {
            return .priority(num)
        }
        if let progress = progressMarkerIDs.firstIndex(of: id) {
            return .progress(progress)
        }
        if let symbol = Marker.Symbol.allCases.first(where: { markerID(for: $0) == id }) {
            return .symbol(symbol)
        }
        switch id {
        case "task-3quat": return .progress(6)
        case "star", "star-yellow", "star-green", "star-blue", "star-red": return .star
        case "flag", "flag-red", "flag-orange", "flag-green", "flag-blue": return .flag
        case "question", "c_symbol_question", "symbol-question": return .question
        default: return nil
        }
    }

    // MARK: - Legacy XMind 8 XML Parser

    private final class LegacyXMLParser: NSObject, XMLParserDelegate {
        private let imageResources: XMindRasterResources
        private var sheets: [Sheet] = []
        private var currentSheetTitle = "Sheet"
        private var topicStack: [Topic] = []
        private var currentCharacters = ""
        private var isInsideTitle = false
        private var isInsideNote = false

        init(imageResources: XMindRasterResources) {
            self.imageResources = imageResources
        }

        func parse(data: Data) throws -> MindMapDocument {
            let parser = XMLParser(data: data)
            parser.delegate = self
            guard parser.parse() else {
                throw Error.malformedData("Failed to parse XMind 8 content.xml: \(parser.parserError?.localizedDescription ?? "unknown error")")
            }
            guard !sheets.isEmpty else {
                throw Error.malformedData("No valid sheets found in XMind 8 content.xml.")
            }
            return MindMapDocument(sheets: sheets)
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            currentCharacters = ""
            switch elementName {
            case "sheet":
                currentSheetTitle = "Sheet"

            case "topic":
                let isFolded = attributes["branch"] == "folded"
                let topic = Topic(id: UUID(), title: RichText(""), collapsed: isFolded, children: [], markers: [])
                topicStack.append(topic)

            case "title":
                isInsideTitle = true

            case "plain":
                isInsideNote = true

            case "marker-ref":
                if let markerId = attributes["marker-id"], let marker = XMindFormat.mapMarker(markerId), !topicStack.isEmpty {
                    topicStack[topicStack.count - 1].markers.append(marker)
                }

            case "xhtml:img", "img", "image":
                guard !topicStack.isEmpty else { break }
                let source = attributes["xhtml:src"] ?? attributes["src"] ?? ""
                let width = (attributes["svg:width"] ?? attributes["width"]).flatMap(Double.init)
                let height = (attributes["svg:height"] ?? attributes["height"]).flatMap(Double.init)
                if let image = imageResources.image(source: source, givenWidth: width, givenHeight: height) {
                    topicStack[topicStack.count - 1].image = image
                }

            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            currentCharacters += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName {
            case "title":
                isInsideTitle = false
                let text = currentCharacters.trimmingCharacters(in: .whitespacesAndNewlines)
                if !topicStack.isEmpty {
                    topicStack[topicStack.count - 1].title = RichText(text)
                } else {
                    currentSheetTitle = text
                }

            case "plain":
                isInsideNote = false
                let text = currentCharacters.trimmingCharacters(in: .whitespacesAndNewlines)
                if !topicStack.isEmpty {
                    topicStack[topicStack.count - 1].note = text
                }

            case "topic":
                guard !topicStack.isEmpty else { break }
                let completed = topicStack.removeLast()
                if let parentIndex = topicStack.indices.last {
                    topicStack[parentIndex].children.append(completed)
                } else {
                    // Completed root of sheet
                    let sheet = Sheet(title: currentSheetTitle, structure: .logicRight, theme: .light, root: completed)
                    sheets.append(sheet)
                }

            default:
                break
            }
        }
    }

    // MARK: - Writing

    /// Includes referenced resources so exported topics retain their images in XMind.
    public static func write(document: MindMapDocument, previewPNG: Data? = nil,
                             resources: [String: Data] = [:]) throws -> Data {
        var entries: [ZipArchive.Entry] = []
        var resourceNames = Set<String>()
        func collectImages(_ topic: Topic) {
            if let image = topic.image { resourceNames.insert(image.resourceName) }
            for child in topic.children { collectImages(child) }
        }
        for sheet in document.sheets {
            for root in sheet.centralTopics { collectImages(root) }
            for summary in sheet.summaries { collectImages(summary.summaryTopic) }
        }
        var imagePaths: [String: String] = [:]
        for (index, name) in resourceNames.sorted().enumerated() {
            guard let data = resources[name], let fileExtension = XMindRasterResources.fileExtension(for: data) else {
                throw Error.exportFailed("Image resource is missing or unsupported: \(name)")
            }
            let path = "resources/image-\(index).\(fileExtension)"
            imagePaths[name] = path
            entries.append(ZipArchive.Entry(path: path, data: data, compressionMethod: .store))
        }

        // 1. content.json
        var rawSheets: [[String: Any]] = []
        for sheet in document.sheets {
            var summaries: [UUID: [Summary]] = [:]
            for summary in sheet.summaries {
                if let member = summary.topicIDs.first { summaries[member, default: []].append(summary) }
            }
            var root = buildModernTopicDict(sheet.root, structure: sheet.structure, summaries: summaries, imagePaths: imagePaths)
            if !sheet.additionalRoots.isEmpty {
                var children = root["children"] as? [String: Any] ?? [:]
                children["detached"] = sheet.additionalRoots.map { map in
                    var topic = buildModernTopicDict(map.topic, structure: sheet.structure, summaries: summaries, imagePaths: imagePaths)
                    topic["position"] = ["x": map.center.x, "y": map.center.y]
                    return topic
                }
                root["children"] = children
            }
            var sheetDict: [String: Any] = [
                "id": xmindID(sheet.id),
                "title": sheet.title,
                "rootTopic": root,
            ]
            if !sheet.relationships.isEmpty {
                sheetDict["relationships"] = sheet.relationships.map { relationship -> [String: Any] in
                    var value: [String: Any] = [
                        "id": xmindID(relationship.id), "end1Id": xmindID(relationship.from), "end2Id": xmindID(relationship.to)
                    ]
                    if let title = relationship.label?.plain { value["title"] = title }
                    return value
                }
            }
            rawSheets.append(sheetDict)
        }

        let contentJSONData = try JSONSerialization.data(withJSONObject: rawSheets, options: [.prettyPrinted, .sortedKeys])
        entries.append(ZipArchive.Entry(path: "content.json", data: contentJSONData, compressionMethod: .deflate))

        // 2. metadata.json
        let metadataDict: [String: Any] = [
            "dataStructureVersion": "2",
            "layoutEngineVersion": "3",
            "creator": [
                "name": "Mindrr",
                "version": "0.1.0"
            ]
        ]
        let metadataData = try JSONSerialization.data(withJSONObject: metadataDict, options: [.prettyPrinted, .sortedKeys])
        entries.append(ZipArchive.Entry(path: "metadata.json", data: metadataData, compressionMethod: .deflate))

        // 3. manifest.json
        var fileEntries: [String: [String: String]] = ["content.json": [:], "metadata.json": [:], "Thumbnails/thumbnail.png": [:]]
        for path in imagePaths.values { fileEntries[path] = [:] }
        let manifestDict: [String: Any] = ["file-entries": fileEntries]
        let manifestData = try JSONSerialization.data(withJSONObject: manifestDict, options: [.prettyPrinted, .sortedKeys])
        entries.append(ZipArchive.Entry(path: "manifest.json", data: manifestData, compressionMethod: .deflate))

        // 4. Thumbnails/thumbnail.png
        if let previewPNG, !previewPNG.isEmpty {
            entries.append(ZipArchive.Entry(path: "Thumbnails/thumbnail.png", data: previewPNG, compressionMethod: .store))
        }

        do {
            return try ZipArchive.create(entries: entries)
        } catch {
            throw Error.exportFailed(error.localizedDescription)
        }
    }

    private static func buildModernTopicDict(
        _ topic: Topic, structure: Structure? = nil, summaries: [UUID: [Summary]] = [:], imagePaths: [String: String] = [:]
    ) -> [String: Any] {
        var dict: [String: Any] = [
            "id": xmindID(topic.id),
            "title": topic.title.plain,
        ]

        if let structure {
            switch structure {
            case .logicRight: dict["structureClass"] = "org.xmind.ui.logic.right"
            case .logicBalanced: dict["structureClass"] = "org.xmind.ui.logic.balanced"
            case .orgChart: dict["structureClass"] = "org.xmind.ui.org-chart.down"
            case .fishbone: dict["structureClass"] = "org.xmind.ui.fishbone.leftHeaded"
            }
        }

        if let image = topic.image, let path = imagePaths[image.resourceName] {
            dict["image"] = ["src": "xap:\(path)", "width": image.width, "height": image.height]
        }

        if topic.collapsed {
            dict["branch"] = "folded"
        }

        if let note = topic.note, !note.isEmpty {
            dict["notes"] = [
                "plain": [
                    "content": note
                ]
            ]
        }

        if let link = topic.link {
            dict["href"] = link.absoluteString
        }

        if !topic.markers.isEmpty {
            var markersArray: [[String: Any]] = []
            for marker in topic.markers {
                let id: String
                switch marker {
                case .number(let n): id = "number-\(n)"
                case .priority(let p): id = "priority-\(p)"
                case .progress(let p):
                    id = progressMarkerIDs[min(max(0, p), 8)]
                case .star: id = "star-yellow"
                case .flag: id = "flag-red"
                case .question: id = "symbol-question"
                case .symbol(let symbol): id = markerID(for: symbol)
                case .custom: continue
                }
                markersArray.append(["markerId": id])
            }
            dict["markers"] = markersArray
        }

        if !topic.children.isEmpty {
            var children = ["attached": topic.children.map { buildModernTopicDict($0, summaries: summaries, imagePaths: imagePaths) }]
            let matchedSummaries = topic.children.flatMap { summaries[$0.id] ?? [] }
            if !matchedSummaries.isEmpty {
                let indices = Dictionary(topic.children.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
                var definitions: [[String: String]] = []
                var summaryTopics: [[String: Any]] = []
                for summary in matchedSummaries {
                    let members = summary.topicIDs.compactMap { indices[$0] }.sorted()
                    guard let start = members.first, let end = members.last, members.count == summary.topicIDs.count,
                          members.elementsEqual(start...end) else { continue }
                    definitions.append([
                        "id": xmindID(summary.id), "range": "(\(start),\(end))", "topicId": xmindID(summary.summaryTopic.id)
                    ])
                    summaryTopics.append(buildModernTopicDict(summary.summaryTopic, imagePaths: imagePaths))
                }
                if !definitions.isEmpty {
                    children["summary"] = summaryTopics
                    dict["summaries"] = definitions
                }
            }
            dict["children"] = children
        }

        return dict
    }

    private static func xmindID(_ id: UUID) -> String {
        id.uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(24).description
    }
}
