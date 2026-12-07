import AppKit
import Testing
@testable import MindrrWindowBehavior

struct WindowBehaviorProperties {
    // 7ce1526: option-key duplicates added by AppKit leave Mindrr's Save As shortcut intact.
    @MainActor
    @Test(arguments: ["Save As", "另存新檔", "Enregistrer sous", "名前を付けて保存"])
    func saveAsMenuUpdatePreservesOneShortcut(localizedTitle: String) {
        let menu = NSMenu()
        let appSaveAs = NSMenuItem(title: localizedTitle, action: nil, keyEquivalent: "S")
        appSaveAs.keyEquivalentModifierMask = [.command, .shift]
        let move = NSMenuItem(title: "Move…", action: #selector(NSDocument.move(_:)), keyEquivalent: "")
        let unrelated = NSMenuItem(title: "Export…", action: nil, keyEquivalent: "E")
        unrelated.keyEquivalentModifierMask = [.command, .option]
        for item in [appSaveAs, move, unrelated] { menu.addItem(item) }

        let duplicates = [
            NSMenuItem(title: "Save As...", action: nil, keyEquivalent: "S"),
            NSMenuItem(title: localizedTitle, action: nil, keyEquivalent: "S"),
            NSMenuItem(title: "Alternate title…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "S"),
        ]
        for (index, item) in duplicates.enumerated() {
            item.keyEquivalentModifierMask = [.command, .shift, .option]
            menu.insertItem(item, at: index * 2)
        }

        for _ in 0..<2 {
            menu.updateDocumentActions(saveAsTitle: localizedTitle)
            #expect(menu.items == [appSaveAs, move, unrelated])
            #expect(appSaveAs.title == localizedTitle)
            #expect(appSaveAs.keyEquivalentModifierMask == [.command, .shift])
            #expect(move.title == "Move")
            #expect(unrelated.title == "Export…")
        }
    }

    // e1ca6e1: window height and safe area do not disturb the gap above or below the toolbar item.
    @Test(arguments: [350.0, 550.5, 900.0, 1_200.0] as [CGFloat])
    func inspectorTopGapMatchesToolbarGap(windowTop: CGFloat) {
        for safeArea: CGFloat in [24, 36.5, 47, 55] {
            for buttonHeight: CGFloat in [18, 24, 28, 30] {
                let button = CGRect(x: 0, y: windowTop - safeArea + 4, width: 24, height: buttonHeight)
                let inset = PageLayout.balancedInspectorTopInset(windowTop: windowTop, safeAreaTopInset: safeArea,
                                                                buttonCenter: button.midY)
                let inspectorTop = windowTop - safeArea - inset
                #expect(abs((windowTop - button.maxY) - (button.minY - inspectorTop)) < 1e-9)
            }
        }
    }

    @Test
    func centralTopicDefaultFilenameSanitizesAndTruncatesTo32Characters() {
        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: "Central Topic") == nil)
        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: "中心主题", defaultTitles: ["Central Topic", "中心主题"]) == nil)
        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: "   \n  ") == nil)

        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: "12-07-会议") == "12-07-会议")
        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: "Q4/Roadmap: Plan\nReview") == "Q4-Roadmap- Plan Review")

        let longChinese = "一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一二三四五六"
        let truncated = DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: longChinese)
        #expect(truncated?.count == 32)
        #expect(truncated == String(longChinese.prefix(32)))

        let longASCII = String(repeating: "a", count: 40)
        #expect(DocumentNaming.defaultFilenameStem(fromCentralTopicTitle: longASCII)?.count == 32)
    }

    @Test
    func detectsUntitledFilenameStems() {
        #expect(DocumentNaming.isUntitledStem("Untitled"))
        #expect(DocumentNaming.isUntitledStem("Untitled-1"))
        #expect(DocumentNaming.isUntitledStem("Untitled -1"))
        #expect(DocumentNaming.isUntitledStem("Untitled 2"))
        #expect(!DocumentNaming.isUntitledStem("12-07-会议"))
        #expect(!DocumentNaming.isUntitledStem("Untitled Roadmap"))
    }
}
