import CoreGraphics
import CoreText
import XCTest
@testable import MindKit

final class TopicColorTests: XCTestCase {
    func testTextAdaptsToPastelAndDarkFillsAcrossThemes() {
        let pastel = Topic(title: RichText("Pastel"), style: TopicStyle(fillHex: "#FFD8DE"))
        let dark = Topic(title: RichText("Dark"), style: TopicStyle(fillHex: "#232530"))
        XCTAssertEqual(SRGB(Theme.dark.readableTextColor(for: pastel)).hex, "#000000")
        XCTAssertEqual(SRGB(Theme.light.readableTextColor(for: dark)).hex, "#FFFFFF")
        XCTAssertEqual(SRGB(Theme.dark.readableTextColor(for: Topic("Inherited"))).hex, Theme.dark.textHex)
    }

    func testReadableTopicAndRunColorsArePreserved() throws {
        let title = RichText(runs: [
            TextRun(text: "A", colorHex: "#175A22"),
            TextRun(text: "B", colorHex: "#FFFFFF")
        ])
        let topic = Topic(title: title, style: TopicStyle(fillHex: "#FFD8DE", textHex: "#52365D"))
        let colors = TopicColors(topic: topic, theme: .dark, isSummary: false)
        XCTAssertEqual(SRGB(colors.text).hex, "#52365D")

        let attributed = AttributedText.make(
            title, fontSize: 16, defaultColor: colors.text,
            fontName: nil, readableRunColor: colors.readableRunColor
        )
        let key = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        let readableGreen = try XCTUnwrap(HexColor.cgColor("#175A22"))
        let readableRun = try XCTUnwrap(attributed.attribute(key, at: 0, effectiveRange: nil))
        let adjustedRun = try XCTUnwrap(attributed.attribute(key, at: 1, effectiveRange: nil))
        XCTAssertTrue(CFEqual(readableRun as CFTypeRef, readableGreen))
        XCTAssertTrue(CFEqual(adjustedRun as CFTypeRef, colors.text))
        XCTAssertEqual(topic.title.runs.last?.colorHex, "#FFFFFF")
    }

    func testTranslucentFillsUseTheCanvasColorAndNotesRetainContrast() {
        let translucent = Topic(title: RichText("Tint"), style: TopicStyle(fillHex: "#FFFFFF40"))
        XCTAssertEqual(SRGB(Theme.dark.readableTextColor(for: translucent)).hex, Theme.dark.textHex)

        let middleGray = Topic(title: RichText("Gray"), style: TopicStyle(fillHex: "#777777"))
        let colors = TopicColors(topic: middleGray, theme: .dark, isSummary: false)
        XCTAssertEqual(SRGB(colors.text).hex, "#000000")
        XCTAssertEqual(colors.noteText.alpha, 1, accuracy: 0.001)
    }
}
