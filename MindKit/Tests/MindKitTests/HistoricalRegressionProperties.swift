import CoreGraphics
import Foundation
import Testing
@testable import MindKit

struct HistoricalRegressionProperties {
    // b9b7e3c: normalize legacy summary colors independently of the theme now in use.
    @Test(arguments: Theme.builtInThemes)
    func legacySummaryNormalizationIsIdempotent(source: Theme) throws {
        let child = Topic("Child")
        let inherited = TopicStyle(customWidth: 260)
        let custom = TopicStyle(shape: .capsule, fillHex: "#FFD8DE", borderHex: "#F48B96", hasBorder: true)
        let root = Topic("Root", children: [child])
        let legacyStyles = [source.nodeBorderHex ?? source.textHex, source.textHex, source.branchHex(at: 0)].map { border in
            TopicStyle(shape: .roundedRect, fillHex: (source.nodeFillHex ?? source.backgroundHex).lowercased(),
                       borderHex: border.lowercased(), fontSize: source.defaultFontSize(at: 1), hasBorder: true, customWidth: 260)
        }
        let summaries = (legacyStyles + [custom]).map { style in
            Summary(topicIDs: [child.id], summaryTopic: Topic(title: RichText("Summary"), style: style))
        }
        let sheet = Sheet(theme: source, root: root, summaries: summaries)
        var decoded = try JSONDecoder().decode(Sheet.self, from: JSONEncoder().encode(sheet))
        #expect(decoded.summaries.map(\.summaryTopic.style) == legacyStyles.map { _ in inherited } + [custom])
        let normalized = decoded
        decoded.normalizeLegacySummaryStyles()
        #expect(decoded == normalized)
        for destination in Theme.builtInThemes {
            decoded.applyTheme(destination)
            #expect(decoded.summaries == normalized.summaries)
            let inheritedColors = TopicColors(topic: decoded.summaries[0].summaryTopic, theme: destination, isSummary: true)
            let defaultSummaryColors = TopicColors(topic: Topic("Summary"), theme: destination, isSummary: true)
            #expect(inheritedColors.fill.map { SRGB($0) } == defaultSummaryColors.fill.map { SRGB($0) })
            #expect(SRGB(inheritedColors.text) == SRGB(defaultSummaryColors.text))
        }
    }

    // d90bbf0: the inspector and renderer use the same palette for completed progress markers.
    @Test(arguments: Theme.builtInThemes)
    func progressArtworkUsesTheSamePalette(theme: Theme) {
        let canvas = CanvasChromeColors(theme: theme)
        let topic = TopicColors(topic: Topic("Root"), theme: theme, isSummary: false)
        #expect(SRGB(canvas.themeColor) == SRGB(topic.themeColor))
        let (shapes, _) = MarkerArtwork.artwork(for: .progress(8), foreground: topic.text,
                                               background: topic.backdrop, themeColor: topic.themeColor)
        #expect(shapes.last?.color == CGColor(gray: 1, alpha: 1))
    }

    // 2f6a789: bracket-only summary roots and relationship sides outside the incoming branch.
    @Test(arguments: Structure.allCases)
    func summaryAndRelationshipConnectorsHonorTheirRoles(structure: Structure) throws {
        let children = [Topic("First"), Topic("Second"), Topic("Third")]
        let summaryChild = Topic("Summary detail")
        let summaryTopic = Topic("Summary", children: [summaryChild])
        let summary = Summary(topicIDs: children.map(\.id), summaryTopic: summaryTopic)
        let sheet = Sheet(structure: structure, root: Topic("Root", children: children), summaries: [summary])
        let layout = TreeLayout().layout(sheet: sheet, measurer: FixedWidthMeasurer())
        #expect(layout.summaryBrackets[summary.id] != nil)
        for style in [BranchStyle.curve, .straight, .rightAngle] {
            #expect(BranchGeometry.connector(to: summaryTopic.id, in: layout, style: style) == nil)
            #expect(BranchGeometry.connector(to: summaryChild.id, in: layout, style: style) != nil)
        }
        for child in children {
            let side = try #require(MindMapRenderer.branchSide(of: child.id, in: layout))
            let candidates = MindMapRenderer.candidateRelationshipSides(for: child.id, in: layout)
            #expect(candidates.count == 3)
            #expect(!candidates.contains(side))
        }
    }

    // a209217: summary selections across branches include every selected topic in document order.
    @Test(arguments: 3...12)
    func summarySelectionSpansSiblingGapsAndPreservesCrossBranchOrder(count: Int) {
        let branches = (0..<count).map { Topic("Branch \($0)", children: [Topic("Detail \($0)")]) }
        let root = Topic("Root", children: branches)
        let other = Topic("Other", children: [Topic("Other child")])
        let sheet = Sheet(root: root, additionalRoots: [PositionedTopic(topic: other, center: .zero)])
        let missing = UUID()
        for start in branches.indices {
            for end in start..<branches.count {
                let first = branches[start]
                let last = branches[end]
                #expect(sheet.summaryTopicIDs(for: [last.id, root.id, first.id, missing]) == branches[start...end].map(\.id))
                if start < end {
                    let detail = first.children[0]
                    #expect(sheet.summaryTopicIDs(for: [last.id, detail.id, root.id]) == [detail.id, last.id])
                }
            }
        }
        #expect(sheet.summaryTopicIDs(for: [root.id, other.id, missing]) == nil)
        #expect(sheet.summaryTopicIDs(for: [branches[0].id, other.children[0].id]) == nil)
    }

    // Trailing-newline regression: Core Text drops a trailing empty line unless preserved.
    @Test(arguments: [1, 2, 3])
    func trailingNewlinesIncreaseMeasuredHeight(newlines: Int) {
        let base = "Topic"
        let withNewlines = base + String(repeating: "\n", count: newlines)
        for measurer in [FixedWidthMeasurer() as TextMeasuring, CoreTextMeasurer() as TextMeasuring] {
            let single = measurer.measure(RichText(base), fontSize: 14, maxWidth: 240)
            let multi = measurer.measure(RichText(withNewlines), fontSize: 14, maxWidth: 240)
            #expect(multi.height > single.height)
        }
    }

    // Marker slot exclusivity regression: toggling any marker never leaves two markers in the same slot.
    @Test(arguments: 1...16)
    func markerTogglePreservesSlotExclusivity(seed: Int) {
        var random = SeededGenerator(state: UInt64(seed))
        let children = (0..<8).map { i -> Topic in
            var t = Topic("Child \(i)")
            if Bool.random(using: &random) { t.markers.append(.priority(Int.random(in: 1...7, using: &random))) }
            if Bool.random(using: &random) { t.markers.append(.progress(Int.random(in: 0...8, using: &random))) }
            if Bool.random(using: &random) { t.markers.append(.flag) }
            return t
        }
        var sheet = Sheet(root: Topic("Root", children: children))
        let selected = Set(children.filter { _ in Bool.random(using: &random) }.map { $0.id })
        let candidate: Marker = [.priority(2), .progress(5), .flag, .star][seed % 4]
        sheet.toggleMarker(candidate, on: selected)
        for topic in sheet.root.flattened {
            for i in topic.markers.indices {
                for j in topic.markers.indices where j > i {
                    #expect(!topic.markers[i].sharesSlot(with: topic.markers[j]))
                }
            }
        }
    }

    // ZIP slice & size-limit regression: non-zero Data slices decode identically and respect bounds.
    @Test(arguments: [1, 7, 32])
    func zipSliceAndSizeLimitsPreserveIntegrity(prefixBytes: Int) throws {
        let payload = Data(repeating: 0x41, count: 256)
        let archive = try ZipArchive.create(entries: [
            ZipArchive.Entry(path: "a.txt", data: payload),
            ZipArchive.Entry(path: "b.txt", data: Data("hello".utf8))
        ])
        let padded = Data(repeating: 0xFF, count: prefixBytes) + archive
        let slice = padded[prefixBytes...]
        #expect(slice.startIndex == prefixBytes)
        let decoded = try ZipArchive.readEntries(from: slice)
        #expect(decoded["a.txt"] == payload)
        #expect(decoded["b.txt"] == Data("hello".utf8))
        #expect(throws: ZipArchive.Error.self) {
            _ = try ZipArchive.readEntries(from: slice, maximumEntryBytes: 100)
        }
        #expect(throws: ZipArchive.Error.self) {
            _ = try ZipArchive.readEntries(from: slice, maximumTotalBytes: 256)
        }
    }

    // Importer security regression: OPML rejects unsafe URL schemes while accepting http/https.
    @Test(arguments: ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi"])
    func opmlRejectsUnsafeLinks(unsafeURL: String) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0"><body><outline text="Root" url="\(unsafeURL)" /></body></opml>
        """
        let doc = try OPMLFormat.read(Data(xml.utf8))
        #expect(doc.firstSheet?.root.link == nil)
    }
}
