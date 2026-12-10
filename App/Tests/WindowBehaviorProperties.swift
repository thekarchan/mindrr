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

    @Test
    func openPolicyReplacesOnlyUntouchedBlankUntitledWindow() {
        let pristineUntitled = ActiveDocumentWindowState(
            isFreshUntitledCanvas: true,
            hasFileURL: false,
            isDraft: false,
            isDocumentEdited: false,
            hasUnautosavedChanges: false,
            hasUserModifications: false,
            isReservedForOpening: false
        )
        #expect(DocumentOpenPolicy.target(for: pristineUntitled) == .replaceCurrentWindow)
        #expect(DocumentOpenPolicy.target(for: nil) == .newStandaloneWindow)
    }

    @Test
    func openPolicyOpensNewStandaloneWindowWhenActiveDocumentHasContentOrChanges() {
        let cases: [ActiveDocumentWindowState] = [
            // Opened existing saved file (unmodified)
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: false,
                hasFileURL: true,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: false
            ),
            // Imported foreign file (no fileURL, marked non-blank/edited)
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: false,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: true,
                hasUnautosavedChanges: true,
                hasUserModifications: true
            ),
            // Document created from Services or AppIntent (no fileURL, not edited, not blank)
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: false,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: false
            ),
            // Newly created canvas with user edits
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: true,
                hasUnautosavedChanges: true,
                hasUserModifications: true
            ),
            // Newly created canvas after edits were undone (still modified by user)
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: true
            ),
            // Newly created canvas saved to disk without canvas edits
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: true,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: false
            ),
            // Newly created canvas marked as autosaved draft
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: false,
                isDraft: true,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: false
            ),
            // Newly created canvas with unautosaved changes
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: true,
                hasUserModifications: false
            ),
            // Second file in a simultaneous multi-file open while first already reserved the blank window
            ActiveDocumentWindowState(
                isFreshUntitledCanvas: true,
                hasFileURL: false,
                isDraft: false,
                isDocumentEdited: false,
                hasUnautosavedChanges: false,
                hasUserModifications: false,
                isReservedForOpening: true
            )
        ]

        for state in cases {
            #expect(DocumentOpenPolicy.target(for: state) == .newStandaloneWindow)
        }
    }

    @Test
    func openPolicyExhaustiveTruthTable() {
        for isFresh in [false, true] {
            for hasFileURL in [false, true] {
                for isDraft in [false, true] {
                    for isEdited in [false, true] {
                        for hasUnautosaved in [false, true] {
                            for hasUserMods in [false, true] {
                                for isReserved in [false, true] {
                                    let state = ActiveDocumentWindowState(
                                        isFreshUntitledCanvas: isFresh,
                                        hasFileURL: hasFileURL,
                                        isDraft: isDraft,
                                        isDocumentEdited: isEdited,
                                        hasUnautosavedChanges: hasUnautosaved,
                                        hasUserModifications: hasUserMods,
                                        isReservedForOpening: isReserved
                                    )
                                    let expected: DocumentOpenTarget = (
                                        isFresh && !hasFileURL && !isDraft && !isEdited
                                            && !hasUnautosaved && !hasUserMods && !isReserved
                                    ) ? .replaceCurrentWindow : .newStandaloneWindow
                                    #expect(DocumentOpenPolicy.target(for: state) == expected)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test
    func standaloneWindowFrameCascadesAndStaysInsideVisibleFrame() {
        let screen = CGRect(x: 0, y: 0, width: 1710, height: 1073)

        // Centered window shifts down-right by step
        let centered = CGRect(x: 355, y: 279, width: 1000, height: 700)
        let cascaded = DocumentOpenPolicy.standaloneWindowFrame(
            windowSize: centered.size,
            cascadingFrom: centered,
            in: screen,
            step: 28
        )
        #expect(cascaded == CGRect(x: 383, y: 251, width: 1000, height: 700))
        #expect(screen.contains(cascaded))

        // Full-height window still shifts horizontally without escaping visibleFrame
        let fullHeight = CGRect(x: 100, y: 0, width: 1000, height: 1073)
        let shifted = DocumentOpenPolicy.standaloneWindowFrame(
            windowSize: fullHeight.size,
            cascadingFrom: fullHeight,
            in: screen,
            step: 28
        )
        #expect(shifted.origin.x == 128)
        #expect(shifted.origin.y == 0)
        #expect(screen.contains(shifted))

        // Right-edge window shifts left instead of overlapping or going off-screen
        let rightEdge = CGRect(x: 710, y: 200, width: 1000, height: 700)
        let shiftedLeft = DocumentOpenPolicy.standaloneWindowFrame(
            windowSize: rightEdge.size,
            cascadingFrom: rightEdge,
            in: screen,
            step: 28
        )
        #expect(shiftedLeft.origin.x == 682)
        #expect(shiftedLeft.origin.y == 172)
        #expect(screen.contains(shiftedLeft))
    }
}
