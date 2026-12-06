import MindKit
@testable import MindKit
import XCTest

final class MarkerTests: XCTestCase {
    func testPriorityAndProgressReplaceOnlyTheirOwnCategory() {
        let root = Topic(title: RichText("Release"), markers: [.priority(1), .progress(4), .symbol(.waiting)])
        var sheet = Sheet(root: root)

        sheet.toggleMarker(.priority(5), on: [root.id])
        sheet.toggleMarker(.progress(6), on: [root.id])
        XCTAssertEqual(sheet.root.markers, [.priority(5), .progress(6), .symbol(.waiting)])

        sheet.toggleMarker(.progress(6), on: [root.id])
        XCTAssertEqual(sheet.root.markers, [.priority(5), .symbol(.waiting)])
    }

    func testMixedSelectionAppliesSymbolToAllAndThenRemovesIt() {
        let waiting = Marker.symbol(.waiting)
        let idea = Marker.symbol(.idea)
        let child = Topic(title: RichText("Child"), markers: [waiting, idea])
        let root = Topic("Root", children: [child])
        var sheet = Sheet(root: root)
        let selection: Set<UUID> = [root.id, child.id]

        sheet.toggleMarker(waiting, on: selection)
        XCTAssertEqual(sheet.root.markers, [waiting])
        XCTAssertEqual(sheet.root.children.first?.markers, [waiting, idea])

        sheet.toggleMarker(waiting, on: selection)
        XCTAssertEqual(sheet.root.markers, [])
        XCTAssertEqual(sheet.root.children.first?.markers, [idea])
    }

    func testDoneProgressMarkerHasWhiteCheckmarkForThemes() {
        for theme in Theme.builtInThemes {
            let colors = TopicColors(topic: Topic("Test"), theme: theme, isSummary: false)
            let (shapes, _) = MarkerArtwork.artwork(for: .progress(8), foreground: colors.text, background: colors.backdrop, themeColor: colors.themeColor)
            XCTAssertEqual(shapes.count, 2)
            let checkmarkColor = shapes[1].color
            XCTAssertEqual(checkmarkColor, CGColor(gray: 1, alpha: 1), "Checkmark for progress(8) should be white in theme \(theme.name)")
        }
    }
}
