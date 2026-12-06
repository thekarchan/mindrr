import CoreGraphics
import XCTest
@testable import MindKit

final class CanvasChromeTests: XCTestCase {
    func testEveryPresetKeepsControlsLegibleAndDistinctFromTheCanvas() throws {
        let white = SRGB(TopicColors.white)
        for theme in Theme.builtInThemes {
            let colors = CanvasChromeColors(theme: theme)
            let canvas = SRGB(try XCTUnwrap(HexColor.cgColor(theme.backgroundHex)))
            let panel = SRGB(colors.panel)
            let control = SRGB(colors.control)
            XCTAssertGreaterThan(contrast(panel, canvas), 1.07, theme.name)
            XCTAssertLessThan(contrast(panel, canvas), 1.4, theme.name)
            XCTAssertGreaterThan(contrast(control, panel), 1.07, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.text), control), 7, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.secondaryText), panel), 4.5, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.accent), panel), 4.5, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.selectedControl), white), 4.5, theme.name)
        }
    }

    func testColoredPresetsKeepTheirHue() {
        let solarizedPanel = SRGB(CanvasChromeColors(theme: .solarizedLight).panel)
        XCTAssertGreaterThan(solarizedPanel.red - solarizedPanel.blue, 0.08)
        let nordPanel = SRGB(CanvasChromeColors(theme: .nord).panel)
        XCTAssertGreaterThan(nordPanel.blue - nordPanel.red, 0.05)
        let forestSelection = SRGB(CanvasChromeColors(theme: .forest).selectedControl)
        XCTAssertGreaterThan(forestSelection.green - forestSelection.red, 0.2)
    }

    func testChromeThemeColorMatchesThemeSelectionColor() throws {
        for theme in Theme.builtInThemes {
            let colors = CanvasChromeColors(theme: theme)
            let expected = try XCTUnwrap(HexColor.cgColor(theme.selectionColorHex))
            XCTAssertEqual(SRGB(colors.themeColor), SRGB(expected), theme.name)
        }
    }

    func testMidtoneThemeStillGetsReadableText() {
        let theme = Theme(backgroundHex: "#797979", textHex: "#888888")
        let colors = CanvasChromeColors(theme: theme)
        XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.text), SRGB(colors.control)), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.secondaryText), SRGB(colors.panel)), 4.5)
    }

    func testCustomThemeBackgroundsMaintainSurfaceAndTextContrast() throws {
        let white = SRGB(TopicColors.white)
        let customThemes = [
            Theme(name: "Custom Deep Purple", backgroundHex: "#181028", textHex: "#F4F0FF", selectionHex: "#C084FC"),
            Theme(name: "Custom Warm Sand", backgroundHex: "#F7F1E5", textHex: "#2E261D", selectionHex: "#D97706"),
            Theme(name: "Custom Slate Teal", backgroundHex: "#132A2E", textHex: "#E6F4F1", selectionHex: "#2DD4BF")
        ]
        for theme in customThemes {
            let colors = CanvasChromeColors(theme: theme)
            let canvas = SRGB(try XCTUnwrap(HexColor.cgColor(theme.backgroundHex)))
            let panel = SRGB(colors.panel)
            let control = SRGB(colors.control)
            XCTAssertGreaterThan(contrast(panel, canvas), 1.07, theme.name)
            XCTAssertGreaterThan(contrast(control, panel), 1.07, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.text), control), 7, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.secondaryText), panel), 4.5, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.accent), panel), 4.5, theme.name)
            XCTAssertGreaterThanOrEqual(contrast(SRGB(colors.selectedControl), white), 4.5, theme.name)
        }
    }

    private func contrast(_ first: SRGB, _ second: SRGB) -> CGFloat {
        (max(first.luminance, second.luminance) + 0.05) / (min(first.luminance, second.luminance) + 0.05)
    }
}
