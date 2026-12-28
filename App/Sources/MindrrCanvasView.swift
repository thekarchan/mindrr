import AppKit
import ImageIO
import MindKit

/// The drawing and interaction surface for the mind map.
///
/// Implements high-performance single-view rendering, responsive pan/zoom,
/// hit-testing, native inline editing, multi-selection, and drag-and-drop reparenting.
final class MindrrCanvasView: NSView, NSMenuItemValidation {
    private(set) var sheet: Sheet {
        didSet {
            if oldValue.markerIcons != sheet.markerIcons { decodedMarkers.removeAll() }
        }
    }
    private var decodedMarkers: [UUID: CGImage] = [:]
    private var decodedResourceImages: [String: CGImage] = [:]
    private(set) var layoutResult: LayoutResult = .empty {
        didSet {
            cachedTopicHits = nil
            cachedChildrenByParent = nil
            cachedOrderIndex = nil
        }
    }
    private var cachedTopicHits: TopicHitIndex?
    private var cachedChildrenByParent: [UUID: [UUID]]?
    private var cachedOrderIndex: [UUID: Int]?
    private var topicHits: TopicHitIndex {
        if let cachedTopicHits { return cachedTopicHits }
        let index = TopicHitIndex(layout: layoutResult)
        cachedTopicHits = index
        return index
    }
    private var childrenByParent: [UUID: [UUID]] {
        if let cachedChildrenByParent { return cachedChildrenByParent }
        var map: [UUID: [UUID]] = [:]
        map.reserveCapacity(layoutResult.parents.count)
        for (child, parent) in layoutResult.parents {
            map[parent, default: []].append(child)
        }
        cachedChildrenByParent = map
        return map
    }
    private var orderIndex: [UUID: Int] {
        if let cachedOrderIndex { return cachedOrderIndex }
        var map: [UUID: Int] = [:]
        map.reserveCapacity(layoutResult.order.count)
        for (idx, id) in layoutResult.order.enumerated() { map[id] = idx }
        cachedOrderIndex = map
        return map
    }
    private var renderer: MindMapRenderer
    private var drawingSnapshot: MindMapRenderer.DrawingSnapshot?
    private var measurer: CoreTextMeasurer
    private var measuredFontName: String?
    private var displayedStructure: Structure?
    private let config = LayoutConfig()

    private(set) var chrome: CanvasChrome?
    private let zoomIndicator = CanvasZoomIndicator()
    private(set) var zoom: CGFloat = 1 {
        didSet {
            zoomIndicator.display(scale: zoom)
        }
    }
    private(set) var offset: CGPoint = .zero
    private var didFit = false
    private(set) var hasUserAdjustedViewport = false

    private let minZoom: CGFloat = 0.1
    private let maxZoom: CGFloat = 4

    // Selection
    private struct MarkerSelection: Equatable {
        let topicID: UUID
        let index: Int
        let value: Marker
    }
    private var selectedMarker: MarkerSelection?
    var selectedMarkerValue: Marker? { selectedMarker?.value }
    private var markerPopover: TopicMarkerPopover?
    private var suppressRepeatedSelectionDelete = false

    private(set) var selectedTopicIDs: Set<UUID> = [] {
        didSet {
            if let marker = selectedMarker, selectedTopicIDs != [marker.topicID] {
                clearMarkerSelection()
            }
            if oldValue != selectedTopicIDs {
                window?.invalidateCursorRects(for: self)
                updateMarchingAntsTimer()
                onSelectionChanged?()
            }
        }
    }
    var primarySelectedTopicID: UUID? {
        selectedTopicIDs.first
    }

    // Inline Editing
    private(set) var editingTopicID: UUID?
    private var editorContainer: NSView?
    private(set) var editorTextView: NodeEditorTextView?

    // Resources (Image assets stored out-of-line in .mindx package)
    var resources: [String: Data] = [:] {
        didSet {
            renderer.resources = resources
            for key in decodedResourceImages.keys where resources[key] != oldValue[key] {
                decodedResourceImages.removeValue(forKey: key)
            }
            needsDisplay = true
        }
    }
    var onResourceAdded: ((String, Data) -> Void)?

    // Drag & Drop / Rubberband / Pan / Resize
    enum ResizeEdge {
        case left
        case right
    }

    private enum RelationshipHandle {
        case sourceAnchor, targetAnchor, sourceControl, targetControl

        var isSource: Bool { self == .sourceAnchor || self == .sourceControl }
        var isAnchor: Bool { self == .sourceAnchor || self == .targetAnchor }
    }

    private struct RelationshipDrag {
        let original: Relationship
        let geometry: RelationshipGeometry
        let handle: RelationshipHandle
        let origin: CGPoint
        var preview: Relationship?
    }

    private enum DragMode {
        case none
        case relationship(RelationshipDrag)
        case pan(lastPoint: CGPoint)
        case rubberband(origin: CGPoint, current: CGPoint)
        case node(draggedIDs: [UUID], primaryID: UUID, startPoint: CGPoint, currentPoint: CGPoint, targets: TopicDropTargets, hit: TopicDropTargets.Hit)
        case centralMap(id: UUID, startPoint: CGPoint, center: CGPoint, previewCenter: CGPoint)
        case resizeImage(topicID: UUID, startPoint: CGPoint, initialWidth: CGFloat, initialHeight: CGFloat, aspectRatio: CGFloat)
        case resizeTopicWidth(topicID: UUID, edge: ResizeEdge, startPoint: CGPoint, initialWidth: CGFloat, currentWidth: CGFloat, originalCustomWidth: Double?)
    }
    private var dragMode: DragMode = .none {
        didSet {
            updateMarchingAntsTimer()
        }
    }
    private var marchingAntsTimer: Timer?
    private var marchingAntsPhase: CGFloat = 0
    private var pendingClickTopic: (id: UUID, startPoint: CGPoint)?
    private var hoveredResizeTarget: (topicID: UUID, edge: ResizeEdge)?
    private var initialRubberbandSelection: Set<UUID> = []
    private enum SpaceGesture {
        case idle, pressed, usedForPan
    }
    private var spaceGesture: SpaceGesture = .idle
    private var isSpaceKeyDown: Bool {
        spaceGesture != .idle
    }
    private(set) var canvasOptionsView: CanvasOptionsView?

    // Relationships & Summaries
    var selectedRelationshipID: UUID? {
        didSet { relationshipLabelSelected = false }
    }
    private var relationshipLabelSelected = false
    private var relationshipDragPreview: Relationship? {
        if case .relationship(let drag) = dragMode { return drag.preview }
        return nil
    }
    var connectingRelationshipSourceID: UUID?
    var connectingCurrentPoint: CGPoint?
    private(set) var relationshipOptionsView: RelationshipOptionsView?
    private var canvasTrackingArea: NSTrackingArea?

    // Relationship label inline editing
    var editingRelationshipID: UUID?
    var relationshipLabelContainer: RelationshipLabelContainerView?
    var relationshipLabelTextView: RelationshipEditorTextView?

    // Hover & Note Popover
    private(set) var hoveredTopicID: UUID?
    private var hoveredNoteDisclosureID: UUID?
    private var notePopover: TopicNotePopover?
    private var expandedNoteIDs: Set<UUID> = []
    private var revealedTopicID: UUID?
    private var unfoldedSheet: Sheet?

    var onSheetModified: ((Sheet) -> Void)?
    var onActivateSheet: ((UUID) -> Bool)?
    var onSelectionChanged: (() -> Void)?

    init(sheet: Sheet, openingLayout: LayoutResult? = nil, showsZoomIndicator: Bool = true) {
        self.sheet = sheet
        self.measuredFontName = sheet.theme.fontName
        self.measurer = CoreTextMeasurer(fontName: sheet.theme.fontName)
        self.renderer = MindMapRenderer(theme: sheet.theme, config: config, fontName: sheet.theme.fontName)
        super.init(frame: .zero)
        self.wantsLayer = true
        if let openingLayout {
            layoutResult = openingLayout
            displayedStructure = sheet.structure
            drawingSnapshot = renderer.drawingSnapshot(sheet: sheet, layout: openingLayout)
        } else {
            rebuildLayout()
        }

        self.clipsToBounds = true

        guard showsZoomIndicator else { return }
        zoomIndicator.target = self
        zoomIndicator.action = #selector(resetZoom(_:))
        zoomIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(zoomIndicator)
        NSLayoutConstraint.activate([
            zoomIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            zoomIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            zoomIndicator.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
            zoomIndicator.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    var topCanvasControlMargin: CGFloat {
        max(PageLayout.spacing, safeAreaInsets.top + PageLayout.inspectorInset)
    }

    func clampCanvasOptionsPosition() {
        guard let options = canvasOptionsView, !options.isHidden else { return }
        let margin = PageLayout.spacing
        let topMargin = topCanvasControlMargin
        let maxX = max(margin, bounds.width - options.frame.width - margin)
        let maxY = max(topMargin, bounds.height - options.frame.height - margin)
        var frame = options.frame
        frame.origin.x = max(margin, min(maxX, frame.origin.x))
        frame.origin.y = max(topMargin, min(maxY, frame.origin.y))
        options.frame = frame
    }

    func handleTopInsetChange(deltaTop: CGFloat) {
        clampCanvasOptionsPosition()
        guard bounds.width > 1, bounds.height > 1 else { return }
        if !didFit || !hasUserAdjustedViewport {
            didFit = true
            fitToWindow(userInitiated: false)
            return
        }
        guard abs(deltaTop) > 0.5 else { return }
        let previousTopEdgeY = offset.y
        var adjustedOffsetY = offset.y - deltaTop * 0.5
        if deltaTop > 0, previousTopEdgeY >= 0 {
            adjustedOffsetY = max(adjustedOffsetY, PageLayout.spacing)
        }
        offset.y = adjustedOffsetY
        refreshNoteDisclosureHover()
        updateEditorPosition()
        updateRelationshipOptionsPosition()
        needsDisplay = true
    }

    private var canvasToolTipTag: NSView.ToolTipTag?

    func updateCanvasToolTip() {
        if let tag = canvasToolTipTag {
            removeToolTip(tag)
            canvasToolTipTag = nil
        }
        if bounds.width > 0 && bounds.height > 0 {
            canvasToolTipTag = addToolTip(bounds, owner: self, userData: nil)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateCanvasToolTip()
        updateMarchingAntsTimer()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        clampCanvasOptionsPosition()
        updateCanvasToolTip()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if editingTopicID != nil {
            return super.performKeyEquivalent(with: event)
        }

        guard window?.firstResponder == self else {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Tab (keyCode 48): create subtopic (下级 topic)
        if event.keyCode == 48 {
            if flags.isEmpty || flags == .shift {
                insertChildAndEdit()
                return true
            }
        }

        // Return / Enter (keyCode 36 or 76): create sibling topic (同级 topic)
        if event.keyCode == 36 || event.keyCode == 76 {
            if flags.isDisjoint(with: [.command, .shift, .option, .control]) {
                if !event.isARepeat { insertSiblingAndEdit() }
                return true
            }
        }

        // Option + Command + C: Copy as Markdown List
        if flags == [.command, .option] {
            if event.charactersIgnoringModifiers?.lowercased() == "c" {
                copyAsMarkdownList(nil)
                return true
            }
        }

        // Option + Shift + Command + C: Copy as Markdown Outline
        if flags == [.command, .option, .shift] {
            if event.charactersIgnoringModifiers?.lowercased() == "c" {
                copyAsMarkdownOutline(nil)
                return true
            }
        }

        // Shift + Command + C: Copy Selection as PNG Image
        if flags == [.command, .shift], !selectedTopicIDs.isEmpty {
            if event.charactersIgnoringModifiers?.lowercased() == "c" {
                copySelectionAsPNG(nil)
                return true
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        }
        cancelSpaceGesture()
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(
                self, selector: #selector(cancelSpaceGesture), name: NSWindow.didResignKeyNotification, object: newWindow
            )
        } else {
            marchingAntsTimer?.invalidate()
            marchingAntsTimer = nil
        }
    }

    private func multiSelectionViewBounds() -> CGRect? {
        guard selectedTopicIDs.count > 1 else { return nil }
        let selectedFrames = selectedTopicIDs.compactMap { layoutResult.frames[$0] }
        guard var unionRect = selectedFrames.first else { return nil }
        for f in selectedFrames.dropFirst() {
            unionRect = unionRect.union(f)
        }
        return viewRect(for: unionRect).insetBy(dx: -6, dy: -6)
    }

    private func updateMarchingAntsTimer() {
        let isRubberband: Bool = if case .rubberband = dragMode { true } else { false }
        let needsAnts = window != nil
            && (selectedTopicIDs.count > 1 || isRubberband)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if needsAnts {
            guard marchingAntsTimer == nil else { return }
            let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.marchingAntsPhase = (self.marchingAntsPhase + 1.0).truncatingRemainder(dividingBy: 9.0)
                    if case .rubberband(let origin, let current) = self.dragMode {
                        let rect = CGRect(
                            x: min(origin.x, current.x),
                            y: min(origin.y, current.y),
                            width: abs(current.x - origin.x),
                            height: abs(current.y - origin.y)
                        )
                        self.setNeedsDisplay(rect.insetBy(dx: -4, dy: -4))
                    }
                    if let multiRect = self.multiSelectionViewBounds() {
                        self.setNeedsDisplay(multiRect.insetBy(dx: -4, dy: -4))
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            marchingAntsTimer = timer
        } else if marchingAntsTimer != nil {
            marchingAntsTimer?.invalidate()
            marchingAntsTimer = nil
            marchingAntsPhase = 0
        }
    }

    override func resignFirstResponder() -> Bool {
        cancelSpaceGesture()
        return super.resignFirstResponder()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if connectingRelationshipSourceID != nil {
            addCursorRect(bounds, cursor: .crosshair)
        } else if case .pan = dragMode {
            addCursorRect(bounds, cursor: .closedHand)
        } else if case .relationship = dragMode {
            addCursorRect(bounds, cursor: .closedHand)
        } else if case .resizeTopicWidth = dragMode {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        } else if isSpaceKeyDown {
            addCursorRect(bounds, cursor: .openHand)
        } else {
            // Only register small interactive handles; per-topic cursors are updated dynamically in mouseMoved.
            if let id = hoveredNoteDisclosureID, let rect = noteDisclosureButton(for: id) {
                addCursorRect(viewRect(for: rect), cursor: .pointingHand)
            }
            for handle in relationshipHandleLocations() {
                addCursorRect(CGRect(x: handle.point.x - 7, y: handle.point.y - 7, width: 14, height: 14), cursor: .openHand)
            }
            if let handleRect = resizeHandleRect() {
                addCursorRect(handleRect.insetBy(dx: -3, dy: -3), cursor: .crosshair)
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let canvasTrackingArea {
            removeTrackingArea(canvasTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        self.canvasTrackingArea = area
    }

    private func updateHoverCursor(at location: CGPoint, resizeTarget: (topicID: UUID, edge: ResizeEdge)?) {
        if isSpaceKeyDown {
            NSCursor.openHand.set()
        } else if resizeTarget != nil {
            NSCursor.resizeLeftRight.set()
        } else if topicDisclosureID(at: location) != nil
            || noteBadgeTopicID(at: location) != nil
            || noteDisclosureTopicID(at: location) != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func hoverDirtyRect(for topicID: UUID?) -> CGRect {
        guard let topicID, let frame = layoutResult.frames[topicID] else { return .null }
        var rect = frame
        if let disclosure = layoutResult.topicDisclosure(for: topicID) {
            rect = rect.union(disclosure.rect)
        }
        return viewRect(for: rect).insetBy(dx: -24, dy: -24)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let location = convert(event.locationInWindow, from: nil)
        updateNoteDisclosureHover(at: location)
        if connectingRelationshipSourceID != nil {
            connectingCurrentPoint = location
            needsDisplay = true
            return
        }

        let newHovered = topicID(at: location) ?? topicDisclosureID(at: location) ?? topicIDNearConnector(at: location) ?? hoveredTopicID.flatMap { id in
            let point = layoutPoint(from: location)
            let keepsHover = keepsHoverOnNoteBadge(for: id, at: location)
                || keepsHoverOnTopicDisclosure(for: id, at: point)
                || keepsHoverNearConnector(for: id, at: point)
            return keepsHover ? id : nil
        }
        if newHovered != hoveredTopicID {
            let dirty = hoverDirtyRect(for: hoveredTopicID).union(hoverDirtyRect(for: newHovered))
            hoveredTopicID = newHovered
            if dirty.isNull || dirty.isEmpty {
                needsDisplay = true
            } else {
                setNeedsDisplay(dirty)
            }
        }

        let newResize = topicResizeTarget(at: location)
        hoveredResizeTarget = newResize
        updateHoverCursor(at: location, resizeTarget: newResize)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateNoteDisclosureHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateNoteDisclosureHover(at: nil)
        if hoveredResizeTarget != nil {
            hoveredResizeTarget = nil
            window?.invalidateCursorRects(for: self)
        }
        if hoveredTopicID != nil {
            hoveredTopicID = nil
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    @objc private func cancelSpaceGesture() {
        spaceGesture = .idle
        if case .pan = dragMode { dragMode = .none }
        updateNoteDisclosureHover(at: nil)
        window?.invalidateCursorRects(for: self)
        NSCursor.arrow.set()
    }

    func selectTopic(id: UUID) {
        selectedRelationshipID = nil
        hideRelationshipOptions()
        clearMarkerSelection()
        selectedTopicIDs = [id]
        needsDisplay = true
    }

    func revealTopic(id: UUID) {
        commitEditing()
        guard sheet.topic(withID: id) != nil else { return }
        revealedTopicID = id
        rebuildLayout()
        guard let frame = layoutResult.frames[id] else { return }
        layoutSubtreeIfNeeded()
        selectTopic(id: id)
        let center = viewPoint(from: CGPoint(x: frame.midX, y: frame.midY))
        offset.x += bounds.midX - center.x
        offset.y += bounds.midY - center.y
        hasUserAdjustedViewport = true
        window?.makeFirstResponder(self)
    }

    // Search can reveal a folded branch without changing collapse states in the document.
    private func makeUnfoldedSheet(for id: UUID) -> Sheet? {
        func unfold(_ topic: Topic, to id: UUID) -> Topic? {
            if topic.id == id { return topic }
            for index in topic.children.indices {
                if let child = unfold(topic.children[index], to: id) {
                    var result = topic
                    result.collapsed = false
                    result.children[index] = child
                    return result
                }
            }
            return nil
        }
        var result = sheet
        if let root = unfold(sheet.root, to: id) {
            result.root = root
            return result
        }
        for index in sheet.summaries.indices {
            let summary = sheet.summaries[index]
            if let root = unfold(summary.summaryTopic, to: id) {
                result.summaries[index].summaryTopic = root
                for topicID in summary.topicIDs {
                    try? result.editTopicTree(containing: topicID) { unfold($0, to: topicID) ?? $0 }
                }
                return result
            }
        }
        guard let root = sheet.topicTree(containing: id), let unfolded = unfold(root, to: id) else { return nil }
        try? result.editTopicTree(containing: id) { _ in unfolded }
        return result
    }

    // MARK: - Content & Mutation Single Entry Point

    func applyChrome(_ chrome: CanvasChrome) {
        self.chrome = chrome
        zoomIndicator.applyChrome(chrome)
        canvasOptionsView?.applyChrome(chrome)
        relationshipOptionsView?.applyChrome(chrome)
        notePopover?.applyChrome(chrome)
        markerPopover?.applyChrome(chrome)
    }

    func reloadLanguage() {
        if let old = canvasOptionsView {
            let options = CanvasOptionsView(canvas: self)
            options.frame = old.frame
            options.autoresizingMask = old.autoresizingMask
            options.isHidden = old.isHidden
            options.update(sheet: sheet)
            if let chrome { options.applyChrome(chrome) }
            replaceSubview(old, with: options)
            canvasOptionsView = options
            clampCanvasOptionsPosition()
        }
        if let old = relationshipOptionsView {
            old.removeFromSuperview()
            relationshipOptionsView = nil
            if !old.isHidden, let rel = sheet.relationships.first(where: { $0.id == selectedRelationshipID }) {
                showRelationshipOptions(for: rel)
            }
        }
        zoomIndicator.reloadLanguage()
        notePopover?.reloadLanguage()
        markerPopover?.reloadLanguage()
    }

    func loadDocument(sheet: Sheet, resources: [String: Data], openingLayout: LayoutResult?) {
        if editingTopicID != nil { endInlineEditing() }
        if editingRelationshipID != nil { endRelationshipLabelEditing() }
        notePopover?.close(commit: false)
        clearMarkerSelection()
        markerPopover?.close()
        hideRelationshipOptions()

        dragMode = .none
        pendingClickTopic = nil
        hoveredTopicID = nil
        hoveredNoteDisclosureID = nil
        hoveredResizeTarget = nil
        initialRubberbandSelection.removeAll()
        spaceGesture = .idle
        revealedTopicID = nil
        unfoldedSheet = nil
        expandedNoteIDs.removeAll()
        selectedRelationshipID = nil
        connectingRelationshipSourceID = nil
        connectingCurrentPoint = nil
        decodedMarkers.removeAll()
        suppressRepeatedSelectionDelete = false

        self.resources = resources
        self.sheet = sheet
        if measuredFontName != sheet.theme.fontName {
            measuredFontName = sheet.theme.fontName
            measurer = CoreTextMeasurer(fontName: measuredFontName)
        }
        renderer = MindMapRenderer(theme: sheet.theme, config: config, fontName: sheet.theme.fontName, resources: resources)
        if let openingLayout {
            layoutResult = openingLayout
            displayedStructure = sheet.structure
            drawingSnapshot = renderer.drawingSnapshot(sheet: sheet, layout: openingLayout)
        } else {
            layoutResult = .empty
            displayedStructure = nil
            rebuildLayout()
        }

        hasUserAdjustedViewport = false
        didFit = false
        selectTopic(id: sheet.root.id)
        if bounds.width > 1, bounds.height > 1 {
            didFit = true
            fitToWindow(userInitiated: false)
        }
        canvasOptionsView?.update(sheet: sheet)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func update(sheet: Sheet) {
        guard sheet != self.sheet else { return }
        if editingTopicID != nil { endInlineEditing() }
        if editingRelationshipID != nil { endRelationshipLabelEditing() }
        let isDifferentTree = sheet.id != self.sheet.id || sheet.root.id != self.sheet.root.id
        if isDifferentTree {
            revealedTopicID = nil
            expandedNoteIDs.removeAll()
            selectedRelationshipID = nil
            if case .relationship = dragMode { dragMode = .none }
            connectingRelationshipSourceID = nil
            connectingCurrentPoint = nil
            hoveredTopicID = nil
            notePopover?.close(commit: false)
            clearMarkerSelection()
            hideRelationshipOptions()
        }
        self.sheet = sheet
        rebuildLayout()
        if isDifferentTree {
            hasUserAdjustedViewport = false
            selectTopic(id: sheet.root.id)
            fitToWindow(userInitiated: false)
        }
        canvasOptionsView?.update(sheet: sheet)
        needsDisplay = true
    }

    private func previewSheetForActiveEditor() -> Sheet {
        var previewSheet = unfoldedSheet ?? sheet
        if case .centralMap(let id, _, _, let center) = dragMode,
           let index = previewSheet.additionalRoots.firstIndex(where: { $0.topic.id == id }) {
            previewSheet.additionalRoots[index].center = center
        }
        if let topicID = editingTopicID, let editor = editorTextView {
            previewSheet.updateTopic(withID: topicID) { topic in
                let draft = editor.string
                let fallbackTitle = !editor.placeholderString.isEmpty ? editor.placeholderString : "\u{200B}"
                let visibleTitle = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackTitle : draft
                if visibleTitle != topic.title.plain { topic.title = RichText(visibleTitle) }
                let color = editorTextColor(for: topic)
                if editor.textColor != color { editor.textColor = color }
                let depth = layoutResult.depths[topic.id] ?? 0
                let fontSize = CGFloat(sheet.theme.effectiveFontSize(for: topic, at: depth))
                let font = editorFont(for: topic, size: fontSize)
                if editor.font != font { editor.font = font }
            }
        }
        return previewSheet
    }

    private func rebuildLayout(preservingLayoutOrigin: Bool = false) {
        if measuredFontName != sheet.theme.fontName {
            measuredFontName = sheet.theme.fontName
            measurer = CoreTextMeasurer(fontName: measuredFontName)
        }

        unfoldedSheet = revealedTopicID.flatMap(makeUnfoldedSheet)
        // Drafts affect geometry, but the document keeps the committed title until the editor closes.
        let previewSheet = previewSheetForActiveEditor()

        let previousLayout = layoutResult
        layoutResult = TreeLayout(config: config).layout(
            sheet: previewSheet, measurer: measurer, expandedNoteIDs: expandedNoteIDs
        )
        if !previousLayout.order.isEmpty,
           preservingLayoutOrigin || previousLayout.centralTopicIDs.count > 1 || layoutResult.centralTopicIDs.count > 1 {
            // Preserve the screen position when a relationship extends the bounds or when maps move independently.
            offset.x += (layoutResult.bounds.minX - previousLayout.bounds.minX) * zoom
            offset.y += (layoutResult.bounds.minY - previousLayout.bounds.minY) * zoom
        }
        renderer = MindMapRenderer(theme: sheet.theme, config: config, fontName: sheet.theme.fontName, resources: resources)
        let index = topicHits
        if let existing = drawingSnapshot {
            drawingSnapshot = existing.updating(sheet: previewSheet, layout: layoutResult, hitIndex: index, using: renderer)
        } else {
            drawingSnapshot = renderer.drawingSnapshot(sheet: previewSheet, layout: layoutResult, hitIndex: index)
        }
        if let marker = selectedMarker, topic(containing: marker) == nil {
            clearMarkerSelection()
        }
        updateRelationshipOptionsPosition()
        let structureChanged = displayedStructure.map { $0 != sheet.structure } ?? false
        displayedStructure = sheet.structure
        if structureChanged {
            fitToWindow(userInitiated: false)
        } else {
            refreshNoteDisclosureHover()
        }
        window?.invalidateCursorRects(for: self)
    }

    /// Single entry point for all semantic tree mutations.
    ///
    /// Ensures undo/redo steps and autosave notifications are consistently dispatched.
    func performMutation(name: String, block: (inout Sheet) throws -> Void) {
        DiagnosticLogStore.shared.record(.action, name)
        let previousSheet = self.sheet
        var mutatedSheet = self.sheet

        do {
            try block(&mutatedSheet)
        } catch {
            DiagnosticLogStore.shared.record(.failure, name, error: error)
            NSSound.beep()
            return
        }

        self.sheet = mutatedSheet
        rebuildLayout(preservingLayoutOrigin: previousSheet.relationships != mutatedSheet.relationships)
        canvasOptionsView?.update(sheet: mutatedSheet)
        onSheetModified?(mutatedSheet)

        registerSheetUndo(name: name) { target in
            target.revertToSnapshot(previousSheet, actionName: name)
        }

        updateEditorPosition()
        needsDisplay = true
    }

    private func revertToSnapshot(_ snapshot: Sheet, actionName: String) {
        let currentSheet = self.sheet
        self.sheet = snapshot
        rebuildLayout(preservingLayoutOrigin: currentSheet.relationships != snapshot.relationships)
        canvasOptionsView?.update(sheet: snapshot)
        onSheetModified?(snapshot)

        registerSheetUndo(name: actionName) { target in
            target.revertToSnapshot(currentSheet, actionName: actionName)
        }

        selectedTopicIDs = selectedTopicIDs.filter { snapshot.topic(withID: $0) != nil }
        needsDisplay = true
    }

    private func registerSheetUndo(name: String, action: @escaping (MindrrCanvasView) -> Void) {
        guard let undoManager else { return }
        let sheetID = sheet.id
        undoManager.registerUndo(withTarget: self) { target in
            guard target.sheet.id == sheetID || target.onActivateSheet?(sheetID) == true else { return }
            let command = target.undoManager?.isRedoing == true ? "Redo" : "Undo"
            DiagnosticLogStore.shared.record(.action, "\(command) · \(name)")
            action(target)
        }
        undoManager.setActionName(name)
    }

    @objc func undo(_ sender: Any? = nil) {
        commitPendingEdits()
        if undoManager?.canUndo == true {
            undoManager?.undo()
        }
    }

    @objc func redo(_ sender: Any? = nil) {
        commitPendingEdits()
        if undoManager?.canRedo == true {
            undoManager?.redo()
        }
    }

    // MARK: - Hit Testing & Geometry

    func topicID(at point: CGPoint) -> UUID? {
        topicHits.frontmostTopic(at: layoutPoint(from: point))
    }

    func candidateTargetTopicID(at viewPoint: CGPoint, excluding sourceID: UUID) -> UUID? {
        let point = layoutPoint(from: viewPoint)
        let index = topicHits
        return index.frontmostTopic(at: point) { $0 != sourceID }
            ?? index.frontmostTopic(at: point, padding: 8 / max(zoom, 0.1)) { $0 != sourceID }
    }

    private func visibleTopicDisclosureRect(for id: UUID) -> CGRect? {
        guard let disclosure = layoutResult.topicDisclosure(for: id),
              disclosure.hiddenChildCount > 0 || selectedTopicIDs.contains(id) || hoveredTopicID == id else { return nil }
        return disclosure.rect
    }

    private func topicDisclosureID(at point: CGPoint) -> UUID? {
        let lPoint = layoutPoint(from: point)
        var bestID: UUID?
        var bestOrder = -1
        let positions = orderIndex
        topicHits.visitNear(lPoint, padding: 48) { id, _ in
            guard let rect = visibleTopicDisclosureRect(for: id), rect.contains(lPoint) else { return }
            let pos = positions[id] ?? -1
            if pos >= bestOrder {
                bestOrder = pos
                bestID = id
            }
        }
        return bestID
    }

    private func keepsHoverOnTopicDisclosure(for id: UUID, at point: CGPoint) -> Bool {
        guard let badge = visibleTopicDisclosureRect(for: id), let frame = layoutResult.frame(of: id) else { return false }
        let contact = CGPoint(
            x: min(frame.maxX, max(frame.minX, badge.midX)),
            y: min(frame.maxY, max(frame.minY, badge.midY))
        )
        return badge.union(CGRect(origin: contact, size: CGSize(width: 1, height: 1))).contains(point)
    }

    private func summaryTopicID(at point: CGPoint) -> UUID? {
        let lPoint = layoutPoint(from: point)
        let hitMargin: CGFloat = max(10.0, 8.0 / max(zoom, 0.1))
        for summary in sheet.summaries {
            guard let bracketRect = layoutResult.summaryBrackets[summary.id],
                  let summaryFrame = layoutResult.frames[summary.summaryTopic.id] else { continue }
            let path = MindMapRenderer.summaryBracketPath(bracketRect: bracketRect, summaryFrame: summaryFrame)
            let stroked = path.copy(strokingWithWidth: hitMargin * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
            if stroked.contains(lPoint) {
                return summary.summaryTopic.id
            }
        }
        return nil
    }

    private func pathContains(_ path: CGPath, point: CGPoint, hitMargin: CGFloat) -> Bool {
        let bbox = path.boundingBox.insetBy(dx: -hitMargin, dy: -hitMargin)
        guard bbox.contains(point) else { return false }
        let stroked = path.copy(strokingWithWidth: hitMargin * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return stroked.contains(point)
    }

    private func topicIDNearConnector(at point: CGPoint) -> UUID? {
        let lPoint = layoutPoint(from: point)
        let hitMargin: CGFloat = max(14.0, 12.0 / max(zoom, 0.1))
        let quickMargin = hitMargin + 32

        for (childID, parentID) in layoutResult.parents {
            guard let quickBounds = layoutResult.connectorQuickBounds(for: childID),
                  quickBounds.insetBy(dx: -quickMargin, dy: -quickMargin).contains(lPoint) else { continue }
            guard let connector = BranchGeometry.connector(to: childID, in: layoutResult, style: sheet.theme.branchStyle) else { continue }
            if pathContains(connector.path, point: lPoint, hitMargin: hitMargin) {
                return parentID
            }
        }

        for rootID in layoutResult.centralTopicIDs {
            guard let spine = BranchGeometry.spine(in: layoutResult, rootID: rootID) else { continue }
            if pathContains(spine, point: lPoint, hitMargin: hitMargin) {
                return rootID
            }
        }
        return nil
    }

    private func keepsHoverNearConnector(for id: UUID, at point: CGPoint) -> Bool {
        let hitMargin: CGFloat = max(18.0, 16.0 / max(zoom, 0.1))
        let quickMargin = hitMargin + 32
        for childID in childrenByParent[id, default: []] {
            guard let quickBounds = layoutResult.connectorQuickBounds(for: childID),
                  quickBounds.insetBy(dx: -quickMargin, dy: -quickMargin).contains(point) else { continue }
            guard let connector = BranchGeometry.connector(to: childID, in: layoutResult, style: sheet.theme.branchStyle) else { continue }
            if pathContains(connector.path, point: point, hitMargin: hitMargin) {
                return true
            }
        }
        if let spine = BranchGeometry.spine(in: layoutResult, rootID: id),
           pathContains(spine, point: point, hitMargin: hitMargin) {
            return true
        }
        return false
    }

    private func marker(at point: CGPoint) -> MarkerSelection? {
        guard let id = topicID(at: point), id != editingTopicID,
              let topic = sheet.topic(withID: id), !topic.markers.isEmpty else { return nil }
        let layoutPoint = layoutPoint(from: point)
        guard let index = renderer.markerRects(for: topic, layout: layoutResult).firstIndex(where: {
            $0.contains(layoutPoint)
        }) else { return nil }
        return MarkerSelection(topicID: id, index: index, value: topic.markers[index])
    }

    private func topic(containing marker: MarkerSelection) -> Topic? {
        guard layoutResult.frames[marker.topicID] != nil, let topic = sheet.topic(withID: marker.topicID),
              topic.markers.indices.contains(marker.index), topic.markers[marker.index] == marker.value
        else { return nil }
        return topic
    }

    private func selectMarker(_ marker: MarkerSelection) {
        guard topic(containing: marker) != nil else { return }
        selectTopic(id: marker.topicID)
        selectedRelationshipID = nil
        hideRelationshipOptions()
        selectedMarker = marker
        onSelectionChanged?()
        showMarkerActions(for: marker)
    }

    private func showMarkerActions(for marker: MarkerSelection) {
        guard let topic = topic(containing: marker), let frame = layoutResult.frame(of: topic.id) else { return }
        let rects = renderer.markerRects(for: topic, layout: layoutResult)
        let markerRect = rects[marker.index]
        let anchor = CGRect(x: markerRect.minX, y: frame.minY, width: markerRect.width, height: frame.height)
        if markerPopover == nil {
            let popover = TopicMarkerPopover()
            if let chrome { popover.applyChrome(chrome) }
            markerPopover = popover
        }
        let icons = (sheet.markerIcons ?? [:]).values.sorted { lhs, rhs in
            if Marker.custom(lhs.id) == marker.value { return Marker.custom(rhs.id) != marker.value }
            if Marker.custom(rhs.id) == marker.value { return false }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id.uuidString < rhs.id.uuidString : order == .orderedAscending
        }
        markerPopover?.show(for: topic, at: marker.index, embeddedIcons: icons,
                            relativeTo: viewRect(for: anchor), in: self) { [weak self] replacement, icon in
            self?.replaceMarker(marker, with: replacement, importing: icon)
        }
    }

    private func clearMarkerSelection() {
        guard selectedMarker != nil else { return }
        selectedMarker = nil
        markerPopover?.close()
        onSelectionChanged?()
        needsDisplay = true
    }

    private func replaceMarker(_ marker: MarkerSelection, with preset: Marker?, importing icon: ImportedMarkerIcon? = nil) {
        guard (selectedMarker == marker || icon != nil), let topic = topic(containing: marker) else { return }
        var preparedSheet = sheet
        let replacement = icon.map { preparedSheet.embedMarkerIcon($0) } ?? preset
        if let replacement, !topic.canReplaceMarker(at: marker.index, with: replacement) { return }

        if replacement == nil && NSApp.currentEvent?.type == .keyDown {
            suppressRepeatedSelectionDelete = true
        }
        clearMarkerSelection()
        let name = replacement == nil ? String(localized: "Delete Marker") : String(localized: "Replace Marker")
        performMutation(name: name) { sheet in
            sheet.markerIcons = preparedSheet.markerIcons
            sheet.updateTopic(withID: topic.id) { $0.replaceMarker(at: marker.index, with: replacement) }
        }
        if let replacement {
            selectedMarker = MarkerSelection(topicID: topic.id, index: marker.index, value: replacement)
            onSelectionChanged?()
            MarkerPaletteUsage.record(icon.map { .custom($0.id) } ?? replacement, icon: icon)
        }
        if icon != nil { window?.makeKeyAndOrderFront(nil) }
        window?.makeFirstResponder(self)
    }

    private func layoutPoint(from viewPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: (viewPoint.x - offset.x) / zoom + layoutResult.bounds.minX,
            y: (viewPoint.y - offset.y) / zoom + layoutResult.bounds.minY
        )
    }

    private func viewPoint(from layoutPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: (layoutPoint.x - layoutResult.bounds.minX) * zoom + offset.x,
            y: (layoutPoint.y - layoutResult.bounds.minY) * zoom + offset.y
        )
    }

    private func viewRect(for layoutRect: CGRect) -> CGRect {
        CGRect(
            x: (layoutRect.minX - layoutResult.bounds.minX) * zoom + offset.x,
            y: (layoutRect.minY - layoutResult.bounds.minY) * zoom + offset.y,
            width: layoutRect.width * zoom,
            height: layoutRect.height * zoom
        )
    }

    func noteBadgeRect(for topicID: UUID) -> CGRect? {
        guard selectedTopicIDs.contains(topicID) || hoveredTopicID == topicID else { return nil }
        if topicID == editingTopicID, sheet.topic(withID: topicID)?.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            return nil
        }
        guard let drawingSnapshot, let rect = renderer.noteBadgeRect(for: topicID, in: drawingSnapshot) else { return nil }
        return viewRect(for: rect)
    }

    private func noteBadgeTopicID(at point: CGPoint) -> UUID? {
        var candidates = selectedTopicIDs
        if let hoveredTopicID { candidates.insert(hoveredTopicID) }
        guard !candidates.isEmpty else { return nil }
        let positions = orderIndex
        var bestID: UUID?
        var bestOrder = -1
        for id in candidates {
            guard noteBadgeSearchArea(for: id)?.contains(point) == true,
                  let rect = noteBadgeRect(for: id),
                  rect.insetBy(dx: 0, dy: -2).contains(point) else { continue }
            let pos = positions[id] ?? -1
            if pos >= bestOrder {
                bestOrder = pos
                bestID = id
            }
        }
        return bestID
    }

    private func noteBadgeSearchArea(for topicID: UUID) -> CGRect? {
        guard selectedTopicIDs.contains(topicID) || hoveredTopicID == topicID,
              let frame = layoutResult.frames[topicID],
              let badge = layoutResult.noteBadgeRect(for: topicID, config: config) else { return nil }
        let column = CGRect(x: badge.minX, y: frame.minY, width: badge.width, height: frame.height)
        return viewRect(for: column.union(badge)).insetBy(dx: 0, dy: -2)
    }

    private func keepsHoverOnNoteBadge(for topicID: UUID, at point: CGPoint) -> Bool {
        guard let badge = noteBadgeRect(for: topicID), let frame = layoutResult.frames[topicID] else { return false }
        let node = viewRect(for: frame)
        return node.insetBy(dx: -4, dy: -4).contains(point) || badge.insetBy(dx: -4, dy: -4).contains(point)
    }

    private func openNoteEditor(for topicID: UUID, anchor: CGRect? = nil, preferredEdge: NSRectEdge = .maxX) {
        if editingTopicID != nil { commitEditing() }
        guard let topic = sheet.topic(withID: topicID),
              let frame = layoutResult.frames[topicID] else { return }
        selectTopic(id: topicID)
        let positioningRect = anchor ?? noteBadgeRect(for: topicID) ?? viewRect(for: frame)
        if notePopover == nil {
            let popover = TopicNotePopover()
            if let chrome { popover.applyChrome(chrome) }
            notePopover = popover
        }
        notePopover?.show(
            for: topic,
            relativeTo: positioningRect,
            of: self,
            in: self,
            preferredEdge: anchor != nil ? preferredEdge : .maxX
        )
    }

    @objc func editSelectedTopicNote(_ sender: Any?) {
        guard let topicID = primarySelectedTopicID else { return }
        openNoteEditor(for: topicID)
    }

    private func updateNoteDisclosureHover(at point: CGPoint?) {
        let id = point.flatMap { noteDisclosureHoverTarget(at: $0) }
        guard id != hoveredNoteDisclosureID else { return }
        hoveredNoteDisclosureID = id
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func refreshNoteDisclosureHover() {
        let point = window.flatMap { $0.isKeyWindow ? convert($0.mouseLocationOutsideOfEventStream, from: nil) : nil }
        updateNoteDisclosureHover(at: point)
    }

    private func noteDisclosureHoverTarget(at viewPoint: CGPoint) -> UUID? {
        guard bounds.contains(viewPoint), connectingRelationshipSourceID == nil, !isSpaceKeyDown,
              case .none = dragMode, let drawingSnapshot else { return nil }
        // Keep the reveal distance constant on screen as the canvas zoom changes.
        let margin: CGFloat = 8 / zoom
        let point = layoutPoint(from: viewPoint)
        func hitsNoteDisclosure(_ id: UUID) -> Bool {
            guard id != editingTopicID, layoutResult.hasNoteDisclosure(for: id),
                  let area = renderer.noteDisclosureGeometry(for: id, in: drawingSnapshot)?.hoverArea else { return false }
            return area.insetBy(dx: -margin, dy: -margin).contains(point)
        }
        if let cachedTopicHits {
            return cachedTopicHits.frontmostTopic(at: point, padding: margin, accepting: hitsNoteDisclosure)
        }
        // Layout refreshes also update note hover. Keep the index lazy until a topic hit is needed.
        return layoutResult.order.reversed().first { id in
            layoutResult.hasNoteDisclosure(for: id)
                && layoutResult.frames[id]?.insetBy(dx: -margin, dy: -margin).contains(point) == true
                && hitsNoteDisclosure(id)
        }
    }

    private func noteDisclosureButton(for id: UUID) -> CGRect? {
        guard id != editingTopicID, let drawingSnapshot else { return nil }
        return renderer.noteDisclosureGeometry(for: id, in: drawingSnapshot)?.button
    }

    private func noteDisclosureTopicID(at point: CGPoint) -> UUID? {
        guard let id = hoveredNoteDisclosureID, let rect = noteDisclosureButton(for: id),
              rect.contains(layoutPoint(from: point)) else { return nil }
        return id
    }

    private func noteDisclosureTitle(for id: UUID) -> String {
        expandedNoteIDs.contains(id) ? String(localized: "Collapse Note") : String(localized: "Expand Note")
    }

    private func toggleNoteDisclosure(for id: UUID) {
        if editingTopicID != nil { commitEditing() }
        guard layoutResult.hasNoteDisclosure(for: id),
              let frame = layoutResult.frame(of: id) else { return }
        clearMarkerSelection()
        let anchor = viewRect(for: frame).origin
        if !expandedNoteIDs.insert(id).inserted { expandedNoteIDs.remove(id) }
        rebuildLayout()
        if let updated = layoutResult.frame(of: id) {
            let origin = viewRect(for: updated).origin
            offset.x += anchor.x - origin.x
            offset.y += anchor.y - origin.y
        }
        refreshNoteDisclosureHover()
        updateRelationshipOptionsPosition()
        needsDisplay = true
    }

    @objc private func toggleNoteDisclosureFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        toggleNoteDisclosure(for: id)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        ctx.translateBy(x: offset.x, y: offset.y)
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -layoutResult.bounds.minX, y: -layoutResult.bounds.minY)

        var hiddenIDs: Set<UUID> = []
        if let edit = editingTopicID { hiddenIDs.insert(edit) }

        drawingSnapshot?.prepareText(in: ctx.boundingBoxOfClipPath, using: renderer, measurer: measurer)
        if let drawingSnapshot {
            renderer.draw(
                drawingSnapshot,
                selectedTopicIDs: selectedTopicIDs,
                hiddenTextTopicIDs: hiddenIDs,
                selectedRelationshipID: relationshipLabelSelected ? nil : selectedRelationshipID,
                editingRelationshipID: editingRelationshipID,
                relationshipPreview: relationshipDragPreview,
                hoveredTopicID: hoveredTopicID,
                hoveredNoteDisclosureID: hoveredNoteDisclosureID,
                showsExpandedTopicControls: true,
                markerImage: customMarkerImage,
                resourceImage: decodedResourceImage,
                in: ctx
            )
        }
        ctx.restoreGState()

        drawInteractions(in: ctx)
    }

    private func customMarkerImage(_ id: UUID) -> CGImage? {
        if let image = decodedMarkers[id] { return image }
        let image = sheet.markerIcons?[id]?.image()
        decodedMarkers[id] = image
        return image
    }

    private func decodedResourceImage(_ name: String) -> CGImage? {
        if let image = decodedResourceImages[name] { return image }
        guard let data = resources[name],
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        decodedResourceImages[name] = image
        return image
    }

    private func drawInteractions(in ctx: CGContext) {
        drawRelationshipSelection(in: ctx)
        if let marker = selectedMarker, let topic = topic(containing: marker) {
            let rect = renderer.markerRects(for: topic, layout: layoutResult)[marker.index]
            ctx.saveGState()
            ctx.setStrokeColor((chrome?.accent ?? .controlAccentColor).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: viewRect(for: rect).insetBy(dx: -2, dy: -2))
            ctx.restoreGState()
        }

        // Multi-selection marching-ants bounding box (no decorative handles)
        if let multiBounds = multiSelectionViewBounds() {
            ctx.saveGState()
            let selectionColor = HexColor.cgColor(sheet.theme.selectionColorHex) ?? CGColor(red: 0.18, green: 0.61, blue: 0.86, alpha: 1)
            ctx.setStrokeColor(selectionColor.copy(alpha: 0.85) ?? selectionColor)
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: -marchingAntsPhase, lengths: [5, 4])
            let boxPath = CGPath(roundedRect: multiBounds, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.addPath(boxPath)
            ctx.strokePath()
            ctx.restoreGState()
        }

        switch dragMode {
        case .none, .pan, .resizeImage, .resizeTopicWidth, .centralMap, .relationship:
            break

        case .rubberband(let origin, let current):
            let selectionRect = CGRect(
                x: min(origin.x, current.x),
                y: min(origin.y, current.y),
                width: abs(current.x - origin.x),
                height: abs(current.y - origin.y)
            )
            ctx.saveGState()
            let themeColor = HexColor.cgColor(sheet.theme.selectionColorHex) ?? CGColor(red: 0.18, green: 0.61, blue: 0.86, alpha: 1)
            ctx.setFillColor(themeColor.copy(alpha: 0.08) ?? themeColor)
            ctx.fill(selectionRect)
            ctx.setStrokeColor(themeColor.copy(alpha: 0.85) ?? themeColor)
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: -marchingAntsPhase, lengths: [5, 4])
            ctx.stroke(selectionRect)
            ctx.restoreGState()

        case .node(let draggedIDs, let primaryID, let start, let current, _, let hit):
            guard hypot(current.x - start.x, current.y - start.y) > 4 else { break }

            ctx.saveGState()

            // 1. Draw Target Feedback
            let invalidTarget = hit == .invalid
            if case .target(let intent, let guide) = hit {
                if let guide {
                    ctx.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.95))
                    ctx.setLineWidth(3)
                    ctx.setLineCap(.round)
                    ctx.move(to: viewPoint(from: guide.start))
                    ctx.addLine(to: viewPoint(from: guide.end))
                    ctx.strokePath()
                } else if let frame = layoutResult.frames[intent.targetTopicID] {
                    let vFrame = viewRect(for: frame)
                    switch intent {
                    case .asChild:
                        // Highlight target node as parent with a soft halo
                        let haloRect = vFrame.insetBy(dx: -4, dy: -3)
                        let haloPath = CGPath(roundedRect: haloRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
                        ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.15))
                        ctx.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.9))
                        ctx.setLineWidth(2.5)
                        ctx.addPath(haloPath)
                        ctx.drawPath(using: .fillStroke)

                    case .beforeSibling:
                        // Insertion line before
                        ctx.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.95))
                        ctx.setLineWidth(3.0)
                        ctx.setLineCap(.round)
                        if sheet.structure == .orgChart || sheet.structure == .fishbone {
                            let lineX = vFrame.minX - 4
                            ctx.move(to: CGPoint(x: lineX, y: vFrame.minY))
                            ctx.addLine(to: CGPoint(x: lineX, y: vFrame.maxY))
                            ctx.strokePath()
                            ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0))
                            ctx.fillEllipse(in: CGRect(x: lineX - 4, y: vFrame.midY - 4, width: 8, height: 8))
                        } else {
                            let lineY = vFrame.minY - 4
                            ctx.move(to: CGPoint(x: vFrame.minX - 6, y: lineY))
                            ctx.addLine(to: CGPoint(x: vFrame.maxX + 6, y: lineY))
                            ctx.strokePath()
                            ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0))
                            ctx.fillEllipse(in: CGRect(x: vFrame.minX - 10, y: lineY - 4, width: 8, height: 8))
                        }

                    case .afterSibling:
                        // Insertion line after
                        ctx.setStrokeColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.95))
                        ctx.setLineWidth(3.0)
                        ctx.setLineCap(.round)
                        if sheet.structure == .orgChart || sheet.structure == .fishbone {
                            let lineX = vFrame.maxX + 4
                            ctx.move(to: CGPoint(x: lineX, y: vFrame.minY))
                            ctx.addLine(to: CGPoint(x: lineX, y: vFrame.maxY))
                            ctx.strokePath()
                            ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0))
                            ctx.fillEllipse(in: CGRect(x: lineX - 4, y: vFrame.midY - 4, width: 8, height: 8))
                        } else {
                            let lineY = vFrame.maxY + 4
                            ctx.move(to: CGPoint(x: vFrame.minX - 6, y: lineY))
                            ctx.addLine(to: CGPoint(x: vFrame.maxX + 6, y: lineY))
                            ctx.strokePath()
                            ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0))
                            ctx.fillEllipse(in: CGRect(x: vFrame.minX - 10, y: lineY - 4, width: 8, height: 8))
                        }
                    }
                }
            }

            // 2. Draw Floating Drag Ghost Card
            let count = draggedIDs.count
            if let draggedTopic = sheet.topic(withID: primaryID) ?? (draggedIDs.first.flatMap { sheet.topic(withID: $0) }) {
                let ghostWidth: CGFloat = count > 1 ? 145 : 130
                let ghostHeight: CGFloat = 32
                let ghostRect = CGRect(x: current.x + 14, y: current.y + 14, width: ghostWidth, height: ghostHeight)
                let ghostPath = CGPath(roundedRect: ghostRect, cornerWidth: 6, cornerHeight: 6, transform: nil)

                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 8, color: CGColor(gray: 0, alpha: 0.25))
                ctx.setFillColor(sheet.theme.isDark ? CGColor(gray: 0.15, alpha: 0.92) : CGColor(gray: 1.0, alpha: 0.92))
                ctx.setStrokeColor(invalidTarget ? CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 0.9) : CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 0.9))
                ctx.setLineWidth(1.5)
                ctx.addPath(ghostPath)
                ctx.drawPath(using: .fillStroke)
                ctx.restoreGState()

                // Topic Title in Ghost Card
                let baseTitle = draggedTopic.title.plain.isEmpty ? String(localized: "Topic") : draggedTopic.title.plain
                let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
                let textColor = sheet.theme.isDark ? NSColor.white : NSColor(red: 0.08, green: 0.12, blue: 0.2, alpha: 1.0)
                let attr = NSAttributedString(string: baseTitle, attributes: [
                    .font: font,
                    .foregroundColor: textColor
                ])
                let line = CTLineCreateWithAttributedString(attr)
                let titleAvailableWidth = count > 1 ? Double(ghostWidth - 46) : Double(ghostWidth - 16)
                let truncatedLine = CTLineCreateTruncatedLine(line, titleAvailableWidth, .end, nil) ?? line

                ctx.saveGState()
                ctx.translateBy(x: ghostRect.minX + 8, y: ghostRect.minY + 21)
                ctx.scaleBy(x: 1.0, y: -1.0)
                ctx.textPosition = .zero
                CTLineDraw(truncatedLine, ctx)
                ctx.restoreGState()

                // Multi-item Count Badge on the Ghost Card (e.g. "3" or "12")
                if count > 1 {
                    let countText = "\(count)"
                    let countFont = NSFont.systemFont(ofSize: 10, weight: .bold)
                    let countAttr = NSAttributedString(string: countText, attributes: [
                        .font: countFont,
                        .foregroundColor: NSColor.white
                    ])
                    let countLine = CTLineCreateWithAttributedString(countAttr)
                    let countTextWidth = CGFloat(CTLineGetTypographicBounds(countLine, nil, nil, nil))
                    let badgeW = max(20, countTextWidth + 8)
                    let badgeH: CGFloat = 18
                    let countBadgeRect = CGRect(x: ghostRect.maxX - badgeW - 6, y: ghostRect.midY - badgeH / 2, width: badgeW, height: badgeH)
                    let countBadgePath = CGPath(roundedRect: countBadgeRect, cornerWidth: badgeH / 2, cornerHeight: badgeH / 2, transform: nil)

                    ctx.saveGState()
                    ctx.setFillColor(CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0))
                    ctx.addPath(countBadgePath)
                    ctx.fillPath()

                    ctx.translateBy(x: countBadgeRect.midX - countTextWidth / 2, y: countBadgeRect.minY + 13)
                    ctx.scaleBy(x: 1.0, y: -1.0)
                    ctx.textPosition = .zero
                    CTLineDraw(countLine, ctx)
                    ctx.restoreGState()
                }

                // Tooltip badge for intent / status
                let badgeText: String?
                let badgeColor: CGColor
                if invalidTarget {
                    badgeText = String(localized: "Cannot Move into Descendant")
                    badgeColor = CGColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1.0)
                } else if case .target(let intent, _) = hit {
                    switch intent {
                    case .asChild:
                        badgeText = count > 1 ? String(localized: "↳ As Subtopics") : String(localized: "↳ As Subtopic")
                        badgeColor = CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0)
                    case .beforeSibling:
                        badgeText = String(localized: "↑ Move Before")
                        badgeColor = CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0)
                    case .afterSibling:
                        badgeText = String(localized: "↓ Move After")
                        badgeColor = CGColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1.0)
                    }
                } else {
                    badgeText = nil
                    badgeColor = CGColor(gray: 0.5, alpha: 1.0)
                }

                if let badgeText {
                    let badgeFont = NSFont.systemFont(ofSize: 10, weight: .bold)
                    let badgeAttr = NSAttributedString(string: badgeText, attributes: [
                        .font: badgeFont,
                        .foregroundColor: NSColor.white
                    ])
                    let badgeLine = CTLineCreateWithAttributedString(badgeAttr)
                    let badgeTextWidth = CGFloat(CTLineGetTypographicBounds(badgeLine, nil, nil, nil))
                    let badgeRect = CGRect(x: ghostRect.minX, y: ghostRect.maxY + 4, width: badgeTextWidth + 12, height: 18)
                    let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
                    ctx.setFillColor(badgeColor)
                    ctx.addPath(badgePath)
                    ctx.fillPath()

                    ctx.saveGState()
                    ctx.translateBy(x: badgeRect.minX + 6, y: badgeRect.minY + 13)
                    ctx.scaleBy(x: 1.0, y: -1.0)
                    ctx.textPosition = .zero
                    CTLineDraw(badgeLine, ctx)
                    ctx.restoreGState()
                }
            }

            ctx.restoreGState()
        }

        // Draw image resize handle for selected topic
        if let handleRect = resizeHandleRect() {
            ctx.saveGState()
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillEllipse(in: handleRect)
            let themeColor = HexColor.cgColor(sheet.theme.selectionColorHex) ?? CGColor(red: 0.18, green: 0.61, blue: 0.86, alpha: 1)
            ctx.setStrokeColor(themeColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: handleRect)
            ctx.restoreGState()
        }

        // Draw interactive connection line when connecting relationship
        if let sourceID = connectingRelationshipSourceID,
           let mousePt = connectingCurrentPoint,
           let sourceFrame = layoutResult.frames[sourceID] {
            let vSourceFrame = viewRect(for: sourceFrame)

            ctx.saveGState()
            let lineColor = HexColor.cgColor(sheet.theme.selectionColorHex) ?? CGColor(red: 0.18, green: 0.61, blue: 0.86, alpha: 1)

            // Always draw a halo around the source topic
            let vSourceHalo = vSourceFrame.insetBy(dx: -4, dy: -4)
            ctx.setStrokeColor(lineColor)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setLineWidth(2.5)
            let sourceHaloPath = CGPath(roundedRect: vSourceHalo, cornerWidth: 8, cornerHeight: 8, transform: nil)
            ctx.addPath(sourceHaloPath)
            ctx.strokePath()

            ctx.setLineWidth(2.0)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [5, 4])

            if let targetID = candidateTargetTopicID(at: mousePt, excluding: sourceID),
               let targetFrame = layoutResult.frames[targetID] {
                // Hovering over target topic: automatically snap to the edge midpoints of both topics (excluding branch link lines)
                let snappedToSide = MindMapRenderer.nearestRelationshipSide(
                    for: targetID, frame: targetFrame, toward: layoutPoint(from: mousePt), in: layoutResult, fallback: .top
                )
                let targetMid = MindMapRenderer.edgeMidpoint(of: targetFrame, side: snappedToSide)
                let snappedFromSide = MindMapRenderer.nearestRelationshipSide(
                    for: sourceID, frame: sourceFrame, toward: targetMid, in: layoutResult, fallback: .right
                )

                let (_, p1, p2, c1, c2) = MindMapRenderer.relationshipPath(
                    from: sourceFrame,
                    to: targetFrame,
                    lineStyle: .curve,
                    fromSide: snappedFromSide,
                    toSide: snappedToSide,
                    layout: layoutResult,
                    fromID: sourceID,
                    toID: targetID
                )
                let vp1 = viewPoint(from: p1)
                let vp2 = viewPoint(from: p2)
                let vc1 = viewPoint(from: c1)
                let vc2 = viewPoint(from: c2)

                let curvePath = CGMutablePath()
                curvePath.move(to: vp1)
                curvePath.addCurve(to: vp2, control1: vc1, control2: vc2)
                ctx.addPath(curvePath)
                ctx.strokePath()

                // Start anchor circle at source edge midpoint
                ctx.saveGState()
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.setStrokeColor(lineColor)
                ctx.setLineWidth(1.5)
                let anchorRect = CGRect(x: vp1.x - 3.5, y: vp1.y - 3.5, width: 7, height: 7)
                ctx.fillEllipse(in: anchorRect)
                ctx.strokeEllipse(in: anchorRect)
                ctx.restoreGState()

                // Arrow head at target edge midpoint
                MindMapRenderer.drawArrowHead(at: vp2, control: vc2, color: lineColor, in: ctx)

                // Halo around candidate target topic
                let vTarget = viewRect(for: targetFrame).insetBy(dx: -4, dy: -4)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setLineWidth(2.5)
                let haloPath = CGPath(roundedRect: vTarget, cornerWidth: 8, cornerHeight: 8, transform: nil)
                ctx.addPath(haloPath)
                ctx.strokePath()

                // Draw snap guide dots at each candidate midpoint
                for side in MindMapRenderer.candidateRelationshipSides(for: targetID, in: layoutResult) {
                    let pt = MindMapRenderer.edgeMidpoint(of: targetFrame, side: side)
                    let vPt = viewPoint(from: pt)
                    let isSnapped = (side == snappedToSide)
                    let dotSize: CGFloat = isSnapped ? 8 : 5
                    let dotRect = CGRect(x: vPt.x - dotSize / 2, y: vPt.y - dotSize / 2, width: dotSize, height: dotSize)
                    ctx.saveGState()
                    ctx.setFillColor(isSnapped ? lineColor : CGColor(gray: 0.7, alpha: 0.9))
                    ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
                    ctx.setLineWidth(1.5)
                    ctx.fillEllipse(in: dotRect)
                    ctx.strokeEllipse(in: dotRect)
                    ctx.restoreGState()
                }
            } else {
                // Not hovering over target topic: curve from closest source candidate edge midpoint to mousePt
                let sourceCandidates = MindMapRenderer.candidateRelationshipSides(for: sourceID, in: layoutResult)
                let startSide = sourceCandidates.min(by: { s1, s2 in
                    let p1 = viewPoint(from: MindMapRenderer.edgeMidpoint(of: sourceFrame, side: s1))
                    let p2 = viewPoint(from: MindMapRenderer.edgeMidpoint(of: sourceFrame, side: s2))
                    return hypot(p1.x - mousePt.x, p1.y - mousePt.y) < hypot(p2.x - mousePt.x, p2.y - mousePt.y)
                }) ?? .right
                let startPt = viewPoint(from: MindMapRenderer.edgeMidpoint(of: sourceFrame, side: startSide))

                let path = CGMutablePath()
                path.move(to: startPt)
                let c1 = CGPoint(x: (startPt.x + mousePt.x) / 2, y: startPt.y)
                let c2 = CGPoint(x: (startPt.x + mousePt.x) / 2, y: mousePt.y)
                path.addCurve(to: mousePt, control1: c1, control2: c2)
                ctx.addPath(path)
                ctx.strokePath()

                // Start anchor circle
                ctx.saveGState()
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                ctx.setStrokeColor(lineColor)
                ctx.setLineWidth(1.5)
                let anchorRect = CGRect(x: startPt.x - 3.5, y: startPt.y - 3.5, width: 7, height: 7)
                ctx.fillEllipse(in: anchorRect)
                ctx.strokeEllipse(in: anchorRect)
                ctx.restoreGState()

                // Arrow head at mousePt
                MindMapRenderer.drawArrowHead(at: mousePt, control: c2, color: lineColor, in: ctx)
            }
            ctx.restoreGState()
        }
    }

    func resizeHandleRect() -> CGRect? {
        guard selectedTopicIDs.count == 1,
              let selectedID = primarySelectedTopicID,
              let topic = sheet.topic(withID: selectedID),
              topic.image != nil,
              let layoutImageRect = layoutResult.imageRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY)
        else { return nil }

        let vImageRect = viewRect(for: layoutImageRect)
        return CGRect(x: vImageRect.maxX - 6, y: vImageRect.maxY - 6, width: 12, height: 12)
    }

    // MARK: - Topic Width Resizing

    func eligibleResizeEdges(for topicID: UUID) -> [ResizeEdge] {
        if sheet.isCentralTopic(topicID) {
            return [.right, .left]
        }
        if topicIsLeftFacing(topicID) {
            return [.left]
        }
        return [.right]
    }

    func topicIsLeftFacing(_ topicID: UUID) -> Bool {
        guard sheet.structure == .logicBalanced else { return false }
        guard let frame = layoutResult.frames[topicID],
              let rootFrame = layoutResult.frames[sheet.root.id] else { return false }
        return frame.midX < rootFrame.midX
    }

    func topicResizeHitZone(for topicID: UUID, edge: ResizeEdge) -> CGRect? {
        guard let frame = layoutResult.frames[topicID] else { return nil }
        let vFrame = viewRect(for: frame)
        return topicResizeHitZone(for: vFrame, edge: edge)
    }

    func topicResizeHitZone(for vFrame: CGRect, edge: ResizeEdge) -> CGRect {
        let hitThickness: CGFloat = 10
        switch edge {
        case .right:
            return CGRect(x: vFrame.maxX - hitThickness / 2, y: vFrame.minY, width: hitThickness, height: vFrame.height)
        case .left:
            return CGRect(x: vFrame.minX - hitThickness / 2, y: vFrame.minY, width: hitThickness, height: vFrame.height)
        }
    }

    func topicResizeTarget(at location: CGPoint) -> (topicID: UUID, edge: ResizeEdge)? {
        if topicDisclosureID(at: location) != nil
            || noteDisclosureTopicID(at: location) != nil
            || noteBadgeTopicID(at: location) != nil
            || marker(at: location) != nil {
            return nil
        }
        if let handleRect = resizeHandleRect(), handleRect.insetBy(dx: -4, dy: -4).contains(location) {
            return nil
        }

        func resizeEdge(for id: UUID) -> ResizeEdge? {
            guard let frame = layoutResult.frames[id] else { return nil }
            let vFrame = viewRect(for: frame)
            return eligibleResizeEdges(for: id).first { topicResizeHitZone(for: vFrame, edge: $0).contains(location) }
        }

        for id in selectedTopicIDs {
            if let edge = resizeEdge(for: id) { return (id, edge) }
        }
        if let id = hoveredTopicID, let edge = resizeEdge(for: id) { return (id, edge) }
        let point = layoutPoint(from: location)
        // Use a conservative layout-space area, then check the same view-space resize zones.
        if let id = topicHits.frontmostTopic(at: point, padding: 6 / zoom, accepting: { resizeEdge(for: $0) != nil }),
           let edge = resizeEdge(for: id) {
            return (id, edge)
        }
        return nil
    }

    func setCustomWidth(_ width: Double?, for topicID: UUID) {
        guard let topic = sheet.topic(withID: topicID) else { return }
        let prevW = topic.customWidth
        registerSheetUndo(name: String(localized: "Resize Topic Width")) { target in
            target.setCustomWidth(prevW, for: topicID)
        }
        sheet.updateTopic(withID: topicID) {
            $0.customWidth = width
        }
        rebuildLayout()
        onSheetModified?(sheet)
        updateEditorPosition()
        needsDisplay = true
    }

    func resetTopicWidth(topicID: UUID) {
        guard let topic = sheet.topic(withID: topicID), topic.customWidth != nil else { return }
        setCustomWidth(nil, for: topicID)
    }

    override func layout() {
        super.layout()
        clampCanvasOptionsPosition()
        if !didFit, bounds.width > 1, bounds.height > 1 {
            didFit = true
            fitToWindow(userInitiated: false)
        }
    }

    func fitToWindow(userInitiated: Bool = true) {
        if selectedMarker != nil { markerPopover?.close() }
        if userInitiated {
            hasUserAdjustedViewport = false
        }
        let content = layoutResult.bounds.size
        guard content.width > 1, content.height > 1, bounds.width > 1 else { return }
        let fitScale = min(bounds.width / content.width, bounds.height / content.height) * 0.92
        zoom = clamp(min(1.0, fitScale))
        if userInitiated {
            zoomIndicator.flash(scale: zoom)
        }
        offset = CGPoint(
            x: (bounds.width - content.width * zoom) / 2,
            y: (bounds.height - content.height * zoom) / 2
        )
        refreshNoteDisclosureHover()
        updateEditorPosition()
        needsDisplay = true
    }

    func zoomIn() {
        zoom(by: 1.25, at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func zoomOut() {
        zoom(by: 1 / 1.25, at: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    func actualSize() {
        setZoom(1, at: CGPoint(x: bounds.midX, y: bounds.midY))
        zoomIndicator.flash(scale: zoom)
    }

    @objc private func resetZoom(_ sender: Any?) {
        actualSize()
    }

    private func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }

    private func zoom(by factor: CGFloat, at viewPoint: CGPoint) {
        setZoom(zoom * factor, at: viewPoint)
    }

    private func setZoom(_ value: CGFloat, at viewPoint: CGPoint) {
        if selectedMarker != nil { markerPopover?.close() }
        let newZoom = clamp(value)
        guard newZoom != zoom else {
            zoomIndicator.flash(scale: zoom)
            return
        }
        let lPoint = layoutPoint(from: viewPoint)
        hasUserAdjustedViewport = true
        zoom = newZoom
        zoomIndicator.flash(scale: zoom)
        offset = CGPoint(
            x: viewPoint.x - (lPoint.x - layoutResult.bounds.minX) * zoom,
            y: viewPoint.y - (lPoint.y - layoutResult.bounds.minY) * zoom
        )
        refreshNoteDisclosureHover()
        updateEditorPosition()
        needsDisplay = true
    }

    // MARK: - Mouse & Touch Input

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)

        // Space takes precedence over node hits and double-click editing.
        if isSpaceKeyDown {
            markerPopover?.close()
            spaceGesture = .usedForPan
            dragMode = .pan(lastPoint: location)
            window?.invalidateCursorRects(for: self)
            NSCursor.closedHand.set()
            return
        }

        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Commit relationship label if clicking outside label container
        if editingRelationshipID != nil {
            let outside: Bool
            if let container = relationshipLabelContainer {
                let locationInContainer = container.convert(location, from: self)
                outside = !container.bounds.contains(locationInContainer)
            } else {
                outside = true
            }
            if outside {
                commitEditingRelationshipLabel()
            }
        }

        if modifiers.isEmpty, connectingRelationshipSourceID == nil {
            if event.clickCount == 1, beginRelationshipDrag(at: location) { return }
            if let label = relationshipLabel(at: location) {
                if editingTopicID != nil { commitEditing() }
                selectRelationship(label, label: true)
                if event.clickCount == 2 { editRelationshipLabel(id: label.id) }
                return
            }
        }
        if modifiers.isEmpty, connectingRelationshipSourceID == nil, let id = topicDisclosureID(at: location) {
            if event.clickCount == 1 { toggleTopicCollapse(for: id) }
            return
        }
        if modifiers.isEmpty, connectingRelationshipSourceID == nil, let id = noteDisclosureTopicID(at: location) {
            toggleNoteDisclosure(for: id)
            return
        }
        if modifiers.isEmpty, connectingRelationshipSourceID == nil, let marker = marker(at: location) {
            if editingTopicID != nil { commitEditing() }
            selectMarker(marker)
            return
        }
        clearMarkerSelection()

        // Check image resize handle first
        if let handleRect = resizeHandleRect(),
           handleRect.insetBy(dx: -4, dy: -4).contains(location),
           let selectedID = primarySelectedTopicID,
           let topic = sheet.topic(withID: selectedID),
           let img = topic.image {
            let initialW = CGFloat(img.width)
            let initialH = CGFloat(img.height)
            let ratio = initialH > 0 ? (initialW / initialH) : 1.0
            dragMode = .resizeImage(topicID: selectedID, startPoint: location, initialWidth: initialW, initialHeight: initialH, aspectRatio: ratio)
            return
        }

        // Check topic width resize border
        if modifiers.isEmpty, connectingRelationshipSourceID == nil,
           let resizeTarget = topicResizeTarget(at: location) {
            if event.clickCount == 2 {
                resetTopicWidth(topicID: resizeTarget.topicID)
                return
            }
            if editingTopicID != nil { commitEditing() }
            selectTopic(id: resizeTarget.topicID)
            let initialW = layoutResult.frames[resizeTarget.topicID]?.width ?? CGFloat(config.defaultMaxTopicWidth)
            let originalCustom = sheet.topic(withID: resizeTarget.topicID)?.customWidth
            dragMode = .resizeTopicWidth(
                topicID: resizeTarget.topicID,
                edge: resizeTarget.edge,
                startPoint: location,
                initialWidth: initialW,
                currentWidth: initialW,
                originalCustomWidth: originalCustom
            )
            window?.invalidateCursorRects(for: self)
            NSCursor.resizeLeftRight.set()
            needsDisplay = true
            return
        }

        // Check note badge click: open note editor popover for direct in-canvas input
        if let noteTopicID = noteBadgeTopicID(at: location) {
            openNoteEditor(for: noteTopicID)
            return
        }

        // Check connecting relationship mode
        if let sourceID = connectingRelationshipSourceID {
            let hitTargetID = candidateTargetTopicID(at: location, excluding: sourceID) ?? topicID(at: location)
            connectingRelationshipSourceID = nil
            connectingCurrentPoint = nil
            window?.invalidateCursorRects(for: self)
            NSCursor.arrow.set()
            needsDisplay = true
            if let targetID = hitTargetID, targetID != sourceID,
               let targetFrame = layoutResult.frames[targetID],
               let sourceFrame = layoutResult.frames[sourceID] {
                let snappedToSide = MindMapRenderer.nearestRelationshipSide(
                    for: targetID, frame: targetFrame, toward: layoutPoint(from: location), in: layoutResult, fallback: .top
                )
                let targetMid = MindMapRenderer.edgeMidpoint(of: targetFrame, side: snappedToSide)
                let snappedFromSide = MindMapRenderer.nearestRelationshipSide(
                    for: sourceID, frame: sourceFrame, toward: targetMid, in: layoutResult, fallback: .right
                )

                addRelationship(from: sourceID, to: targetID, fromSide: snappedFromSide, toSide: snappedToSide)
            }
            return
        }

        if event.clickCount == 2 {
            if let rel = relationship(at: location) {
                editRelationshipLabel(id: rel.id)
                return
            }
            if let hitID = topicID(at: location) ?? summaryTopicID(at: location) {
                if let topic = sheet.topic(withID: hitID) {
                    if let noteRect = renderer.noteRect(for: topic, layout: layoutResult),
                       viewRect(for: noteRect).contains(location) {
                        openNoteEditor(for: hitID, anchor: viewRect(for: noteRect), preferredEdge: .maxY)
                        return
                    }
                    if let imageRect = layoutResult.imageRect(for: topic, nodePaddingX: config.nodePaddingX, nodePaddingY: config.nodePaddingY),
                       viewRect(for: imageRect).contains(location) {
                        previewImage(for: topic)
                        return
                    }
                }
                beginEditing(topicID: hitID)
                return
            } else {
                let topHeaderHeight = safeAreaInsets.top
                if location.y < topHeaderHeight {
                    window?.performZoom(nil)
                    return
                }
                // The first Command-click already inserted a topic.
                if modifiers.contains(.command) { return }
                insertCentralTopicAndEdit(at: location)
                return
            }
        }

        // Commit active editing session
        pendingClickTopic = nil
        if let editingID = editingTopicID {
            let hitID = topicID(at: location) ?? summaryTopicID(at: location)
            if hitID != editingID {
                commitEditing()
            }
        }

        // Check if clicked relationship line
        if let rel = relationship(at: location) {
            selectRelationship(rel, label: false)
            return
        } else {
            selectedRelationshipID = nil
            hideRelationshipOptions()
        }

        if let hitID = topicID(at: location) ?? summaryTopicID(at: location) {
            if event.modifierFlags.contains(.command) {
                // Command + Left Click on topic: create a new child topic under it and start editing!
                selectTopic(id: hitID)
                insertChildAndEdit()
                return
            } else if event.modifierFlags.contains(.shift) {
                // Shift-click: add to selection
                selectedTopicIDs.insert(hitID)
            } else {
                if !selectedTopicIDs.contains(hitID) {
                    selectedTopicIDs = [hitID]
                }
            }
            if let map = sheet.additionalRoots.first(where: { $0.topic.id == hitID }) {
                dragMode = .centralMap(id: hitID, startPoint: location, center: map.center, previewCenter: map.center)
            } else if let tree = sheet.topicTree(containing: hitID), hitID != tree.id {
                let movingIDs = tree.normalizedTopicIDs(from: selectedTopicIDs)
                if !movingIDs.isEmpty {
                    dragMode = .node(
                        draggedIDs: movingIDs,
                        primaryID: hitID,
                        startPoint: location,
                        currentPoint: location,
                        targets: TopicDropTargets(layout: layoutResult, sourceTree: tree, draggedIDs: movingIDs),
                        hit: .none
                    )
                }
            } else if modifiers.isEmpty {
                pendingClickTopic = (hitID, location)
            }
        } else {
            // Clicked background
            let topHeaderHeight = safeAreaInsets.top
            if location.y < topHeaderHeight {
                window?.performDrag(with: event)
                return
            }

            if event.modifierFlags.contains([.control, .command]) {
                // Control + Command drag anywhere on canvas background moves the window
                window?.performDrag(with: event)
                return
            }

            if modifiers.contains(.command) {
                insertChildAndEdit(under: sheet.root.id)
                return
            } else if event.modifierFlags.contains(.option) {
                // Option drag on background: pan canvas
                dragMode = .pan(lastPoint: location)
            } else {
                // Start rubberband selection! If Shift held, add to existing selection
                initialRubberbandSelection = event.modifierFlags.contains(.shift) ? selectedTopicIDs : []
                dragMode = .rubberband(origin: location, current: location)
            }
        }

        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        updateNoteDisclosureHover(at: nil)

        switch dragMode {
        case .relationship(var drag):
            drag.preview = relationshipPreview(for: drag, at: location)
            dragMode = .relationship(drag)
            needsDisplay = true

        case .none:
            break

        case .pan(let lastPoint):
            offset = CGPoint(x: offset.x + (location.x - lastPoint.x), y: offset.y + (location.y - lastPoint.y))
            hasUserAdjustedViewport = true
            dragMode = .pan(lastPoint: location)
            updateEditorPosition()
            needsDisplay = true

        case .rubberband(let origin, _):
            dragMode = .rubberband(origin: origin, current: location)
            let p1 = layoutPoint(from: origin)
            let p2 = layoutPoint(from: location)
            let layoutBox = CGRect(
                x: min(p1.x, p2.x),
                y: min(p1.y, p2.y),
                width: abs(p2.x - p1.x),
                height: abs(p2.y - p1.y)
            )
            let newlySelected = Set(topicHits.topicsIntersecting(layoutBox))
            selectedTopicIDs = initialRubberbandSelection.union(newlySelected)
            needsDisplay = true

        case .node(let draggedIDs, let primaryID, let startPoint, _, let targets, _):
            dragMode = .node(
                draggedIDs: draggedIDs,
                primaryID: primaryID,
                startPoint: startPoint,
                currentPoint: location,
                targets: targets,
                hit: targets.hit(at: layoutPoint(from: location), zoom: zoom)
            )
            needsDisplay = true

        case .centralMap(let id, let startPoint, let center, _):
            let delta = CGPoint(x: location.x - startPoint.x, y: location.y - startPoint.y)
            let moved = hypot(delta.x, delta.y) > 4
            let preview = moved ? CGPoint(x: center.x + delta.x / zoom, y: center.y + delta.y / zoom) : center
            dragMode = .centralMap(id: id, startPoint: startPoint, center: center, previewCenter: preview)
            rebuildLayout()
            needsDisplay = true

        case .resizeImage(let topicID, let startPoint, let initialWidth, _, let aspectRatio):
            let dx = (location.x - startPoint.x) / zoom
            let newWidth = max(50, min(1000, initialWidth + dx))
            let newHeight = max(30, round(newWidth / aspectRatio))
            sheet.updateTopic(withID: topicID) {
                $0.image?.width = Double(newWidth)
                $0.image?.height = Double(newHeight)
            }
            rebuildLayout()
            updateEditorPosition()
            needsDisplay = true

        case .resizeTopicWidth(let topicID, let edge, let startPoint, let initialWidth, _, let originalCustomWidth):
            let dx = (location.x - startPoint.x) / zoom
            let delta = edge == .right ? dx : -dx
            let minAllowedWidth = max(config.minNodeWidth, 60)
            let newWidth = max(minAllowedWidth, min(2400, initialWidth + delta))
            sheet.updateTopic(withID: topicID) {
                $0.customWidth = Double(round(newWidth))
            }
            dragMode = .resizeTopicWidth(
                topicID: topicID,
                edge: edge,
                startPoint: startPoint,
                initialWidth: initialWidth,
                currentWidth: newWidth,
                originalCustomWidth: originalCustomWidth
            )
            rebuildLayout()
            updateEditorPosition()
            NSCursor.resizeLeftRight.set()
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pendingClick = pendingClickTopic
        pendingClickTopic = nil
        defer {
            dragMode = .none
            let upLocation = convert(event.locationInWindow, from: nil)
            updateNoteDisclosureHover(at: upLocation)
            window?.invalidateCursorRects(for: self)
            updateHoverCursor(at: upLocation, resizeTarget: topicResizeTarget(at: upLocation))
            needsDisplay = true
        }

        let clickModifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])

        switch dragMode {
        case .relationship(let drag):
            finishRelationshipDrag(drag, at: convert(event.locationInWindow, from: nil))

        case .none:
            if let pending = pendingClick, clickModifiers.isEmpty, event.clickCount == 1 {
                let location = convert(event.locationInWindow, from: nil)
                if hypot(location.x - pending.startPoint.x, location.y - pending.startPoint.y) <= 4 {
                    selectedTopicIDs = [pending.id]
                }
            }

        case .pan:
            break

        case .centralMap(let id, let startPoint, let center, let previewCenter):
            dragMode = .none
            let location = convert(event.locationInWindow, from: nil)
            if hypot(location.x - startPoint.x, location.y - startPoint.y) <= 4 {
                if clickModifiers.isEmpty {
                    selectedTopicIDs = [id]
                }
                return
            }
            guard center != previewCenter,
                  let index = sheet.additionalRoots.firstIndex(where: { $0.topic.id == id }) else { return }
            performMutation(name: String(localized: "Move Topic")) { sheet in
                sheet.additionalRoots[index].center = previewCenter
            }

        case .resizeImage(let topicID, _, let initialWidth, let initialHeight, _):
            let finalW = sheet.topic(withID: topicID)?.image?.width ?? Double(initialWidth)
            let finalH = sheet.topic(withID: topicID)?.image?.height ?? Double(initialHeight)
            if abs(CGFloat(finalW) - initialWidth) > 1 || abs(CGFloat(finalH) - initialHeight) > 1 {
                registerSheetUndo(name: String(localized: "Resize Image")) { target in
                    target.setImageSize(width: Double(initialWidth), height: Double(initialHeight), for: topicID)
                }
                onSheetModified?(sheet)
            }
            dragMode = .none
            needsDisplay = true

        case .resizeTopicWidth(let topicID, _, _, let initialWidth, let currentWidth, let originalCustomWidth):
            if abs(currentWidth - initialWidth) > 1 {
                registerSheetUndo(name: String(localized: "Resize Topic Width")) { target in
                    target.setCustomWidth(originalCustomWidth, for: topicID)
                }
                onSheetModified?(sheet)
            }
            dragMode = .none
            needsDisplay = true

        case .rubberband(let origin, let current):
            if hypot(current.x - origin.x, current.y - origin.y) < 3 {
                if !event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.shift) {
                    selectedTopicIDs.removeAll()
                }
            }

        case .node(let draggedIDs, let primaryID, let start, _, let targets, _):
            let location = convert(event.locationInWindow, from: nil)
            if hypot(location.x - start.x, location.y - start.y) <= 4 {
                if clickModifiers.isEmpty {
                    selectedTopicIDs = [primaryID]
                }
                return
            }
            guard case .target(let intent, _) = targets.hit(at: layoutPoint(from: location), zoom: zoom),
                  let tree = sheet.topicTree(containing: primaryID)
            else { return }

            let actionName = draggedIDs.count > 1 ? String(localized: "Move Topics") : String(localized: "Move Topic")
            do {
                let movedTree = switch intent {
                case .asChild(let parentID):
                    try tree.moving(topicIDs: draggedIDs, toNewParent: parentID)
                case .beforeSibling(let siblingID):
                    try tree.moving(topicIDs: draggedIDs, adjacentTo: siblingID, after: false)
                case .afterSibling(let siblingID):
                    try tree.moving(topicIDs: draggedIDs, adjacentTo: siblingID, after: true)
                }
                guard movedTree != tree else { return }
                performMutation(name: actionName) { sheet in
                    try sheet.editTopicTree(containing: primaryID) { _ in movedTree }
                }
                selectedTopicIDs = Set(draggedIDs)
            } catch {
                DiagnosticLogStore.shared.record(.failure, actionName, error: error)
                NSSound.beep()
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if selectedMarker != nil { markerPopover?.close() }
        if event.modifierFlags.contains(.command) {
            let factor = 1 + event.scrollingDeltaY * 0.01
            zoom(by: factor, at: convert(event.locationInWindow, from: nil))
            return
        }
        offset = CGPoint(x: offset.x + event.scrollingDeltaX, y: offset.y + event.scrollingDeltaY)
        hasUserAdjustedViewport = true
        refreshNoteDisclosureHover()
        updateEditorPosition()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    // MARK: - Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        clearMarkerSelection()
        let location = convert(event.locationInWindow, from: nil)
        let disclosureID = topicDisclosureID(at: location)

        let label = relationshipLabel(at: location)
        if disclosureID == nil, let rel = label ?? relationship(at: location) {
            selectRelationship(rel, label: label != nil)
            let relMenu = NSMenu(title: "Relationship")
            let labelItem = relMenu.addItem(withTitle: String(localized: "Edit Label"), action: #selector(contextEditRelationshipLabel(_:)), keyEquivalent: "")
            labelItem.target = self

            relMenu.addItem(NSMenuItem.separator())
            let deleteTitle = label == nil ? String(localized: "Delete Relationship") : String(localized: "Delete Label")
            let deleteItem = relMenu.addItem(withTitle: deleteTitle, action: #selector(contextDeleteRelationship(_:)), keyEquivalent: "")
            deleteItem.target = self
            return relMenu
        }

        selectedRelationshipID = nil
        hideRelationshipOptions()
        let hitID = disclosureID ?? topicID(at: location) ?? noteBadgeTopicID(at: location) ?? summaryTopicID(at: location)
        if let hitID, !selectedTopicIDs.contains(hitID) {
            selectedTopicIDs = [hitID]
            needsDisplay = true
        }
        return buildContextMenu(targetTopicID: hitID)
    }

    private func buildContextMenu(targetTopicID: UUID?) -> NSMenu {
        let menu = NSMenu(title: "Context Menu")

        if selectedTopicIDs.count >= 2 {
            let summaryItem = menu.addItem(withTitle: String(localized: "Insert Summary (⌘]})"), action: #selector(contextAddSummary(_:)), keyEquivalent: "")
            summaryItem.target = self
        }

        if targetTopicID != nil {
            let relItem = menu.addItem(withTitle: String(localized: "Insert Relationship (⌘⇧H)"), action: #selector(contextAddRelationship(_:)), keyEquivalent: "")
            relItem.target = self
        }

        if targetTopicID != nil {
            let editItem = menu.addItem(withTitle: String(localized: "Edit Topic"), action: #selector(contextEditTopic(_:)), keyEquivalent: "\r")
            editItem.target = self

            let subtopicItem = menu.addItem(withTitle: String(localized: "Add Subtopic"), action: #selector(contextAddSubtopic(_:)), keyEquivalent: "\t")
            subtopicItem.target = self

            let siblingItem = menu.addItem(withTitle: String(localized: "Add Sibling Topic"), action: #selector(contextAddSibling(_:)), keyEquivalent: "")
            siblingItem.target = self

            if let id = targetTopicID, let disclosure = layoutResult.topicDisclosure(for: id) {
                let item = menu.addItem(withTitle: topicCollapseActionTitle(collapsing: disclosure.hiddenChildCount == 0),
                                        action: #selector(contextToggleTopicCollapse(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = id
            }

            if let targetID = targetTopicID, let tree = sheet.topicTree(containing: targetID), targetID != tree.id {
                let moveMenu = NSMenu(title: String(localized: "Hierarchy & Order"))

                let upItem = NSMenuItem(title: String(localized: "Move Up"), action: #selector(moveTopicUp(_:)), keyEquivalent: "")
                upItem.target = self
                upItem.isEnabled = tree.canMoveSibling(topicID: targetID, direction: .up)
                moveMenu.addItem(upItem)

                let downItem = NSMenuItem(title: String(localized: "Move Down"), action: #selector(moveTopicDown(_:)), keyEquivalent: "")
                downItem.target = self
                downItem.isEnabled = tree.canMoveSibling(topicID: targetID, direction: .down)
                moveMenu.addItem(downItem)

                moveMenu.addItem(NSMenuItem.separator())

                let indentItem = NSMenuItem(title: String(localized: "Indent (Make Subtopic)"), action: #selector(indentTopic(_:)), keyEquivalent: "")
                indentItem.target = self
                indentItem.isEnabled = tree.canIndent(topicID: targetID)
                moveMenu.addItem(indentItem)

                let outdentItem = NSMenuItem(title: String(localized: "Outdent (Promote)"), action: #selector(outdentTopic(_:)), keyEquivalent: "")
                outdentItem.target = self
                outdentItem.isEnabled = tree.canOutdent(topicID: targetID)
                moveMenu.addItem(outdentItem)

                let moveParent = menu.addItem(withTitle: String(localized: "Hierarchy & Order"), action: nil, keyEquivalent: "")
                moveParent.submenu = moveMenu
            }

            menu.addItem(NSMenuItem.separator())

            // Node Shape Submenu
            let shapeMenu = NSMenu(title: String(localized: "Branch Shape"))
            let shapes: [(name: String, shape: NodeShape)] = [
                (String(localized: "Rounded Rectangle"), .roundedRect),
                (String(localized: "Rectangle"), .rectangle),
                (String(localized: "Capsule"), .capsule),
                (String(localized: "Underline"), .underline)
            ]
            for s in shapes {
                let item = NSMenuItem(title: s.name, action: #selector(contextChangeShape(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = s.shape.rawValue
                shapeMenu.addItem(item)
            }
            let shapeParent = menu.addItem(withTitle: String(localized: "Branch Shape"), action: nil, keyEquivalent: "")
            shapeParent.submenu = shapeMenu

            // Topic Border Submenu
            let borderMenu = NSMenu(title: String(localized: "Branch Border"))
            let borderOptions: [(name: String, value: Bool?)] = [
                (String(localized: "Inherit"), nil),
                (String(localized: "With Border"), true),
                (String(localized: "No Border"), false)
            ]
            for opt in borderOptions {
                let item = NSMenuItem(title: opt.name, action: #selector(contextChangeBorder(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = opt.value
                borderMenu.addItem(item)
            }
            let borderParent = menu.addItem(withTitle: String(localized: "Branch Border"), action: nil, keyEquivalent: "")
            borderParent.submenu = borderMenu

            // Fill Color Submenu
            let colorMenu = NSMenu(title: "Color")
            let colors: [(name: String, hex: String?)] = [
                (String(localized: "Default (None)"), nil),
                (String(localized: "Macaron Pink"), "#FFD8DE"),
                (String(localized: "Macaron Peach"), "#FFE5D9"),
                (String(localized: "Macaron Lemon"), "#FFF3B0"),
                (String(localized: "Macaron Mint"), "#D8F3DC"),
                (String(localized: "Macaron Blue"), "#D7EDFF"),
                (String(localized: "Macaron Purple"), "#EBDDF9"),
                (String(localized: "Macaron Cocoa"), "#EFEBE9")
            ]
            for c in colors {
                let item = NSMenuItem(title: c.name, action: #selector(contextChangeColor(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = c.hex
                colorMenu.addItem(item)
            }
            let colorParent = menu.addItem(withTitle: String(localized: "Node Fill Color"), action: nil, keyEquivalent: "")
            colorParent.submenu = colorMenu

            // Alignment Submenu
            let alignMenu = NSMenu(title: String(localized: "Alignment"))
            let currentAlignment = targetTopicID.flatMap { sheet.topic(withID: $0) }?.textAlignment ?? .left
            let alignments: [(name: String, alignment: TopicTextAlignment)] = [
                (String(localized: "Align Left"), .left),
                (String(localized: "Center"), .center),
                (String(localized: "Align Right"), .right),
                (String(localized: "Justify"), .justified)
            ]
            for a in alignments {
                let item = NSMenuItem(title: a.name, action: #selector(contextChangeAlignment(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = a.alignment.rawValue
                item.state = (currentAlignment == a.alignment) ? .on : .off
                alignMenu.addItem(item)
            }
            let alignParent = menu.addItem(withTitle: String(localized: "Alignment"), action: nil, keyEquivalent: "")
            alignParent.submenu = alignMenu

            // Markers Submenu
            let markerParent = menu.addItem(withTitle: String(localized: "Markers"), action: nil, keyEquivalent: "")
            markerParent.submenu = TopicMarkerGroup.menu(
                target: self,
                action: #selector(selectMarkerFromMenu(_:)),
                clearAction: #selector(clearMarkers(_:))
            )

            menu.addItem(NSMenuItem.separator())
        }

        if targetTopicID == nil {
            let canvasOptionsItem = menu.addItem(
                withTitle: String(localized: "Canvas Options"),
                action: #selector(contextToggleCanvasOptions(_:)),
                keyEquivalent: "j"
            )
            canvasOptionsItem.target = self
            menu.addItem(NSMenuItem.separator())
        }

        // Sheet-level styles
        let themeMenu = NSMenu(title: "Themes")
        for t in Theme.builtInThemes {
            let item = NSMenuItem(title: t.name, action: #selector(contextChangeTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = t.name
            themeMenu.addItem(item)
        }
        let themeParent = menu.addItem(withTitle: String(localized: "Themes"), action: nil, keyEquivalent: "")
        themeParent.submenu = themeMenu

        let themeBorderItem = NSMenuItem(title: String(localized: "Theme Border"), action: #selector(contextToggleThemeBorder(_:)), keyEquivalent: "")
        themeBorderItem.target = self
        if sheet.theme.hasNodeBorder { themeBorderItem.state = .on }
        menu.addItem(themeBorderItem)

        let branchMenu = NSMenu(title: "Branch Style")
        for b in BranchStyle.allCases {
            let item = NSMenuItem(title: b.rawValue.capitalized, action: #selector(contextChangeBranchStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = b.rawValue
            branchMenu.addItem(item)
        }
        let branchParent = menu.addItem(withTitle: String(localized: "Branch Style"), action: nil, keyEquivalent: "")
        branchParent.submenu = branchMenu

        let branchColorMenu = NSMenu(title: "Branch Line Color")
        let multiItem = NSMenuItem(title: String(localized: "Multicolor"), action: #selector(contextChangeBranchColorMode(_:)), keyEquivalent: "")
        multiItem.target = self
        multiItem.representedObject = true
        if sheet.theme.multiColorBranches { multiItem.state = .on }
        branchColorMenu.addItem(multiItem)

        let solidItem = NSMenuItem(title: String(localized: "Solid Color"), action: #selector(contextChangeBranchColorMode(_:)), keyEquivalent: "")
        solidItem.target = self
        solidItem.representedObject = false
        if !sheet.theme.multiColorBranches { solidItem.state = .on }
        branchColorMenu.addItem(solidItem)

        let branchColorParent = menu.addItem(withTitle: String(localized: "Branch Color"), action: nil, keyEquivalent: "")
        branchColorParent.submenu = branchColorMenu

        let structureMenu = NSMenu(title: "Structure")
        let structures: [(name: String, s: Structure)] = [
            (String(localized: "Logic Chart (Right)"), .logicRight),
            (String(localized: "Balanced Map"), .logicBalanced),
            (String(localized: "Org Chart"), .orgChart),
            (String(localized: "Fishbone"), .fishbone)
        ]
        for s in structures {
            let item = NSMenuItem(title: s.name, action: #selector(contextChangeStructure(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.s.rawValue
            structureMenu.addItem(item)
        }
        let structureParent = menu.addItem(withTitle: String(localized: "Structure"), action: nil, keyEquivalent: "")
        structureParent.submenu = structureMenu

        menu.addItem(NSMenuItem.separator())

        if let targetID = targetTopicID, let targetTopic = sheet.topic(withID: targetID) {
            let isSummaryTopic = sheet.summaries.contains(where: { $0.summaryTopic.id == targetID })
            let hasNote = !(targetTopic.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let noteMenuTitle = hasNote ? String(localized: "Edit Note") : String(localized: "Add Note")
            let notesItem = menu.addItem(withTitle: noteMenuTitle, action: #selector(contextOpenNotes(_:)), keyEquivalent: "N")
            notesItem.representedObject = targetID
            notesItem.keyEquivalentModifierMask = [.command, .shift]
            notesItem.target = self

            if layoutResult.hasNoteDisclosure(for: targetID) {
                let disclosure = menu.addItem(withTitle: noteDisclosureTitle(for: targetID),
                                              action: #selector(toggleNoteDisclosureFromMenu(_:)), keyEquivalent: "")
                disclosure.representedObject = targetID
                disclosure.target = self
            }

            let copyListItem = menu.addItem(withTitle: String(localized: "Copy as Markdown List"), action: #selector(contextCopyAsMarkdownList(_:)), keyEquivalent: "")
            copyListItem.target = self
            copyListItem.representedObject = targetID

            let copyOutlineItem = menu.addItem(withTitle: String(localized: "Copy as Markdown Outline"), action: #selector(contextCopyAsMarkdownOutline(_:)), keyEquivalent: "")
            copyOutlineItem.target = self
            copyOutlineItem.representedObject = targetID

            let copyPNGItem = menu.addItem(withTitle: String(localized: "Copy Selection as PNG Image"), action: #selector(contextCopySelectionAsPNG(_:)), keyEquivalent: "C")
            copyPNGItem.keyEquivalentModifierMask = [.command, .shift]
            copyPNGItem.target = self
            copyPNGItem.representedObject = targetID

            menu.addItem(NSMenuItem.separator())
            if isSummaryTopic {
                let deleteItem = menu.addItem(withTitle: String(localized: "Delete Summary"), action: #selector(contextDeleteSummary(_:)), keyEquivalent: "\u{08}")
                deleteItem.target = self
                deleteItem.representedObject = targetID
            } else {
                let deleteItem = menu.addItem(withTitle: String(localized: "Delete Topic"), action: #selector(contextDeleteTopic(_:)), keyEquivalent: "\u{08}")
                deleteItem.target = self
            }
        } else {
            if !selectedTopicIDs.isEmpty {
                let copyPNGItem = menu.addItem(withTitle: String(localized: "Copy Selection as PNG Image"), action: #selector(copySelectionAsPNG(_:)), keyEquivalent: "C")
                copyPNGItem.keyEquivalentModifierMask = [.command, .shift]
                copyPNGItem.target = self
            }
            let copyAllListItem = menu.addItem(withTitle: String(localized: "Copy All as Markdown List"), action: #selector(copyAsMarkdownList(_:)), keyEquivalent: "")
            copyAllListItem.target = self
            let copyAllOutlineItem = menu.addItem(withTitle: String(localized: "Copy All as Markdown Outline"), action: #selector(copyAsMarkdownOutline(_:)), keyEquivalent: "")
            copyAllOutlineItem.target = self
        }

        if let targetID = targetTopicID, let targetTopic = sheet.topic(withID: targetID), targetTopic.image != nil {
            menu.addItem(NSMenuItem.separator())
            let previewItem = menu.addItem(withTitle: String(localized: "Preview Image"), action: #selector(contextPreviewImage(_:)), keyEquivalent: "")
            previewItem.target = self
            previewItem.representedObject = targetID

            let sizeMenu = NSMenu(title: String(localized: "Image Size"))
            let scales: [(String, Double)] = [
                (String(localized: "50% (Small)"), 0.5),
                (String(localized: "75%"), 0.75),
                (String(localized: "100% (Normal)"), 1.0),
                (String(localized: "150%"), 1.5),
                (String(localized: "200% (Large)"), 2.0)
            ]
            for (title, factor) in scales {
                let item = NSMenuItem(title: title, action: #selector(contextScaleImage(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = (targetID, factor)
                sizeMenu.addItem(item)
            }
            let sizeParent = menu.addItem(withTitle: String(localized: "Image Size"), action: nil, keyEquivalent: "")
            sizeParent.submenu = sizeMenu

            let removeItem = menu.addItem(withTitle: String(localized: "Remove Image"), action: #selector(contextRemoveImage(_:)), keyEquivalent: "")
            removeItem.target = self
            removeItem.representedObject = targetID
        }

        let styleItem = menu.addItem(withTitle: String(localized: "Style Inspector"), action: #selector(MindrrWindowController.toggleStyleInspector(_:)), keyEquivalent: "s")
        styleItem.keyEquivalentModifierMask = [.command, .option]

        return menu
    }

    @objc func contextEditTopic(_ sender: Any?) {
        editSelectedTopic()
    }

    func editSelectedTopic() {
        guard let id = primarySelectedTopicID else { return }
        beginEditing(topicID: id)
    }

    @objc private func contextAddSubtopic(_ sender: Any?) {
        insertChildAndEdit()
    }

    @objc private func contextAddRelationship(_ sender: Any?) {
        triggerRelationshipAction()
    }

    @objc private func contextAddSummary(_ sender: Any?) {
        addSummary()
    }

    @objc private func contextEditRelationshipLabel(_ sender: Any?) {
        guard let id = selectedRelationshipID else { return }
        editRelationshipLabel(id: id)
    }

    @objc private func contextDeleteRelationship(_ sender: Any?) {
        guard selectedRelationshipID != nil else { return }
        deleteSelected()
    }

    @objc private func contextAddSibling(_ sender: Any?) {
        insertSiblingAndEdit()
    }

    @objc func deleteTopicFromMenu(_ sender: Any?) {
        deleteSelected()
    }

    @objc private func contextDeleteTopic(_ sender: Any?) {
        deleteSelected()
    }

    @objc private func contextDeleteSummary(_ sender: Any?) {
        let topicID = ((sender as? NSMenuItem)?.representedObject as? UUID) ?? primarySelectedTopicID
        guard let topicID else { return }
        performMutation(name: String(localized: "Delete Summary")) { sheet in
            sheet.summaries.removeAll { $0.summaryTopic.id == topicID }
        }
        selectedTopicIDs.remove(topicID)
        needsDisplay = true
    }

    @objc private func contextOpenNotes(_ sender: Any?) {
        let topicID = ((sender as? NSMenuItem)?.representedObject as? UUID) ?? primarySelectedTopicID
        guard let topicID else { return }
        openNoteEditor(for: topicID)
    }

    @objc private func contextCopyAsMarkdownList(_ sender: Any?) {
        if let menuItem = sender as? NSMenuItem, let topicID = menuItem.representedObject as? UUID {
            selectedTopicIDs = [topicID]
        }
        copyAsMarkdownList(sender)
    }

    @objc private func contextCopyAsMarkdownOutline(_ sender: Any?) {
        if let menuItem = sender as? NSMenuItem, let topicID = menuItem.representedObject as? UUID {
            selectedTopicIDs = [topicID]
        }
        copyAsMarkdownOutline(sender)
    }

    @objc private func contextCopySelectionAsPNG(_ sender: Any?) {
        if selectedTopicIDs.isEmpty,
           let menuItem = sender as? NSMenuItem,
           let topicID = menuItem.representedObject as? UUID {
            selectedTopicIDs = [topicID]
        }
        copySelectionAsPNG(sender)
    }

    @objc private func contextPreviewImage(_ sender: NSMenuItem) {
        guard let topicID = (sender.representedObject as? UUID) ?? primarySelectedTopicID,
              let topic = sheet.topic(withID: topicID) else { return }
        previewImage(for: topic)
    }

    @objc private func contextScaleImage(_ sender: NSMenuItem) {
        guard let (topicID, factor) = sender.representedObject as? (UUID, Double),
              let topic = sheet.topic(withID: topicID),
              let img = topic.image else { return }
        let newWidth = max(50, min(1000, round(img.width * factor)))
        let ratio = img.height > 0 ? (img.width / img.height) : 1.0
        let newHeight = max(30, round(newWidth / ratio))
        setImageSize(width: newWidth, height: newHeight, for: topicID)
    }

    @objc private func contextRemoveImage(_ sender: NSMenuItem) {
        guard let topicID = (sender.representedObject as? UUID) ?? primarySelectedTopicID else { return }
        removeImage(for: topicID)
    }

    func previewImage(for topic: Topic) {
        guard let img = topic.image,
              let data = resources[img.resourceName],
              let nsImage = NSImage(data: data) else { return }
        ImagePreviewWindowController.shared.show(image: nsImage, title: topic.title.plain)
    }

    func setImageSize(width: Double, height: Double, for topicID: UUID) {
        guard let current = sheet.topic(withID: topicID)?.image else { return }
        let prevW = current.width
        let prevH = current.height
        registerSheetUndo(name: String(localized: "Resize Image")) { target in
            target.setImageSize(width: prevW, height: prevH, for: topicID)
        }
        sheet.updateTopic(withID: topicID) {
            $0.image?.width = width
            $0.image?.height = height
        }
        rebuildLayout()
        onSheetModified?(sheet)
        updateEditorPosition()
        needsDisplay = true
    }

    func removeImage(for topicID: UUID) {
        guard sheet.topic(withID: topicID)?.image != nil else { return }
        performMutation(name: String(localized: "Remove Image")) { sheet in
            sheet.updateTopic(withID: topicID) { $0.image = nil }
        }
    }

    @objc private func contextChangeShape(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let shape = NodeShape(rawValue: raw) else { return }
        applyTopicOutline(.shape(shape), name: String(localized: "Change Node Shape"))
    }

    @objc private func contextChangeColor(_ sender: NSMenuItem) {
        let hex = sender.representedObject as? String
        performMutation(name: String(localized: "Change Fill Color")) { sheet in
            for targetID in self.selectedTopicIDs {
                sheet.updateTopic(withID: targetID) { topic in
                    var st = topic.style ?? TopicStyle()
                    st.fillHex = hex
                    topic.style = st
                }
            }
        }
    }

    @objc private func contextToggleThemeBorder(_ sender: NSMenuItem) {
        performMutation(name: String(localized: "Toggle Theme Border")) { sheet in
            sheet.theme.hasNodeBorder.toggle()
            if sheet.theme.hasNodeBorder && sheet.theme.nodeBorderHex == nil {
                sheet.theme.nodeBorderHex = sheet.theme.branchHex(at: 0)
            }
        }
    }

    @objc private func contextChangeBorder(_ sender: NSMenuItem) {
        applyTopicOutline(.border(sender.representedObject as? Bool), name: String(localized: "Change Topic Border"))
    }

    @objc private func contextChangeAlignment(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let alignment = TopicTextAlignment(rawValue: raw) else { return }
        setTextAlignment(alignment)
    }

    func setTextAlignment(_ alignment: TopicTextAlignment) {
        let targets = selectedTopicIDs.isEmpty ? [sheet.root.id] : Array(selectedTopicIDs)
        performMutation(name: String(localized: "Change Text Alignment")) { sheet in
            for targetID in targets {
                sheet.updateTopic(withID: targetID) { topic in
                    var st = topic.style ?? TopicStyle()
                    st.textAlignment = alignment == .left ? nil : alignment
                    topic.style = st == TopicStyle() ? nil : st
                }
            }
        }
    }

    func applyTopicOutline(_ change: TopicOutlineChange, name: String) {
        var updated = sheet
        updated.applyTopicOutline(change, to: selectedTopicIDs)
        guard updated != sheet else { return }
        performMutation(name: name) { sheet in
            sheet = updated
        }
    }

    @objc func selectMarkerFromMenu(_ sender: NSMenuItem) {
        guard let marker = sender.representedObject as? Marker else { return }
        toggleMarker(marker)
    }

    func openMarkerLibrary(selecting iconID: UUID? = nil) {
        if let selected = selectedMarker {
            MarkerLibraryPanel.shared.show(near: window, selecting: iconID) { [weak self] icon in
                self?.replaceMarker(selected, with: nil, importing: icon)
            }
            return
        }
        let topicIDs = selectedTopicIDs
        MarkerLibraryPanel.shared.show(near: window, selecting: iconID) { [weak self] icon in
            self?.applyLibraryMarker(icon, targets: topicIDs)
        }
    }

    func applyLibraryMarker(_ icon: ImportedMarkerIcon, targets: Set<UUID>? = nil) {
        if targets == nil, let selectedMarker {
            MarkerPaletteUsage.record(.custom(icon.id), icon: icon)
            replaceMarker(selectedMarker, with: nil, importing: icon)
            return
        }
        let topicIDs = targets ?? selectedTopicIDs
        guard !topicIDs.isEmpty else {
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(self)
            return
        }
        MarkerPaletteUsage.record(.custom(icon.id), icon: icon)
        var preparedSheet = sheet
        let marker = preparedSheet.embedMarkerIcon(icon)
        let availableIDs = topicIDs.filter { id in
            sheet.topic(withID: id).map { !$0.markers.contains(marker) } ?? false
        }
        if availableIDs.isEmpty {
            performMutation(name: String(localized: "Remove Marker")) { sheet in
                for id in topicIDs {
                    sheet.updateTopic(withID: id) { top in
                        top.markers.removeAll { $0 == marker }
                    }
                }
            }
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(self)
            return
        }
        performMutation(name: String(localized: "Use Icon")) { sheet in
            sheet.markerIcons = preparedSheet.markerIcons
            for id in availableIDs { sheet.updateTopic(withID: id) { $0.markers.append(marker) } }
        }
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
    }

    func toggleMarker(_ marker: Marker) {
        if let selected = selectedMarker {
            replaceMarker(selected, with: selected.value == marker ? nil : marker)
            return
        }
        let topicIDs = selectedTopicIDs
        guard !topicIDs.isEmpty else { return }
        let addsMarker = topicIDs.contains { id in
            sheet.topic(withID: id).map { !$0.markers.contains(marker) } ?? false
        }
        performMutation(name: String(localized: "Toggle Marker")) { sheet in
            sheet.toggleMarker(marker, on: topicIDs)
        }
        if addsMarker { MarkerPaletteUsage.record(marker) }
    }

    var hasMarkersToClear: Bool {
        if selectedTopicIDs.isEmpty {
            return sheet.centralTopics.contains { root in
                root.flattened.contains { !$0.markers.isEmpty }
            }
        }
        return selectedTopicIDs.contains { sheet.topic(withID: $0)?.markers.isEmpty == false }
    }

    @objc func clearMarkers(_ sender: Any?) {
        let topicIDs = selectedTopicIDs.isEmpty ? Set(sheet.centralTopics.flatMap { $0.flattened.map(\.id) }) : selectedTopicIDs
        guard !topicIDs.isEmpty else { return }
        performMutation(name: String(localized: "Clear Markers")) { sheet in
            for targetID in topicIDs {
                sheet.updateTopic(withID: targetID) { topic in
                    topic.markers.removeAll()
                }
            }
        }
    }

    func toggleCanvasOptions() {
        if canvasOptionsView == nil {
            let options = CanvasOptionsView(canvas: self)
            options.autoresizingMask = [.maxXMargin, .maxYMargin]
            options.isHidden = true
            if let chrome { options.applyChrome(chrome) }
            canvasOptionsView = options
        }
        guard let options = canvasOptionsView else { return }
        options.isHidden.toggle()
        if !options.isHidden {
            clampCanvasOptionsPosition()
            options.update(sheet: sheet)
            addSubview(options)
        }
    }

    @objc private func contextToggleCanvasOptions(_ sender: Any?) {
        toggleCanvasOptions()
    }

    @objc private func contextChangeTheme(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let theme = Theme.named(name) else { return }
        performMutation(name: String(localized: "Change Theme")) { sheet in
            sheet.applyTheme(theme)
        }
    }

    @objc private func contextChangeBranchStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = BranchStyle(rawValue: raw) else { return }
        performMutation(name: String(localized: "Change Branch Style")) { sheet in
            sheet.theme.branchStyle = style
        }
    }

    @objc private func contextChangeBranchColorMode(_ sender: NSMenuItem) {
        guard let isMulti = sender.representedObject as? Bool else { return }
        performMutation(name: isMulti ? String(localized: "Multicolor Branches") : String(localized: "Solid Color Branches")) { sheet in
            sheet.theme.multiColorBranches = isMulti
        }
    }

    @objc private func contextChangeStructure(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let s = Structure(rawValue: raw) else { return }
        performMutation(name: String(localized: "Change Structure")) { sheet in
            sheet.structure = s
        }
    }

    // MARK: - Keyboard Actions (SPEC Shortcuts)

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Command + Shift shortcuts
        if flags == [.command, .shift] {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z":
                redo(nil)
                return
            case "+":
                zoomIn()
                return
            case "h":
                triggerRelationshipAction()
                return
            case "s", "]":
                addSummary()
                return
            case "n":
                editSelectedTopicNote(nil)
                return
            default:
                break
            }
        }

        // Command + Option + Shift shortcuts
        if flags == [.command, .option, .shift] {
            if event.charactersIgnoringModifiers?.lowercased() == "c" {
                copyAsMarkdownOutline(nil)
                return
            }
        }

        // Command + Option or Option shortcuts: Move Sibling Up / Down, Copy as Markdown List
        if flags == [.command, .option] || flags == [.option] {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c" where flags == [.command, .option]:
                copyAsMarkdownList(nil)
                return
            case "\u{F700}": // Up arrow
                moveSelectedSibling(direction: .up)
                return
            case "\u{F701}": // Down arrow
                moveSelectedSibling(direction: .down)
                return
            default:
                break
            }
        }

        // Command shortcuts
        if flags == .command {
            switch event.charactersIgnoringModifiers {
            case "z":
                undo(nil)
                return
            case "y":
                redo(nil)
                return
            case "]":
                if selectedTopicIDs.count >= 2 {
                    addSummary()
                    return
                }
                indentSelected()
                return
            case "[":
                outdentSelected()
                return
            case "c":
                copy(nil)
                return
            case "x":
                cut(nil)
                return
            case "v":
                paste(nil)
                return
            case "a":
                selectAll(nil)
                return
            case "d":
                duplicateSelected(nil)
                return
            case "j":
                toggleCanvasOptions()
                return
            case ",":
                SettingsWindowController.shared.show()
                return
            case "/", "?":
                ShortcutsWindowController.shared.show()
                return
            case "k":
                (window?.windowController as? MindrrWindowController)?.showCommandPalette(nil)
                return
            case "+", "=":
                zoomIn()
                return
            case "-", "_":
                zoomOut()
                return
            case "0":
                actualSize()
                return
            default:
                break
            }
        }

        // Backspace / Delete acts on the most specific selection.
        if event.keyCode == 51 || event.keyCode == 117 || event.charactersIgnoringModifiers == "\u{7F}" || event.charactersIgnoringModifiers == "\u{F728}" || event.charactersIgnoringModifiers == "\u{08}" {
            if !event.isARepeat { suppressRepeatedSelectionDelete = selectedMarker != nil || relationshipLabelSelected }
            if !event.isARepeat || !suppressRepeatedSelectionDelete { deleteSelected() }
            return
        }

        // Tab: New subtopic (下级 topic) & edit
        if Self.isChildTopicKey(event) {
            insertChildAndEdit()
            return
        }

        // Enter: New sibling (同级 topic) & edit
        if Self.isSiblingTopicKey(event) {
            if flags.isDisjoint(with: [.command, .shift, .option, .control]) {
                guard editingTopicID == nil, !event.isARepeat else { return }
                if let relID = selectedRelationshipID {
                    beginEditingRelationshipLabel(id: relID)
                } else if let marker = selectedMarker {
                    showMarkerActions(for: marker)
                } else {
                    insertSiblingAndEdit()
                }
                return
            }
        }

        // Space key: hold space to switch to open hand cursor & enable panning; single tap folds/unfolds on release
        if (event.keyCode == 49 || event.charactersIgnoringModifiers == " "),
           flags.intersection([.command, .shift, .option, .control]).isEmpty {
            if !event.isARepeat {
                if case .none = dragMode {
                    spaceGesture = .pressed
                    updateNoteDisclosureHover(at: nil)
                    window?.invalidateCursorRects(for: self)
                    NSCursor.openHand.set()
                }
            } else {
                // Key repeat while holding space: maintain hand cursor
                if case .pan = dragMode {
                    NSCursor.closedHand.set()
                } else if isSpaceKeyDown {
                    NSCursor.openHand.set()
                }
            }
            return
        }

        // Plain keys
        switch event.charactersIgnoringModifiers {

        case "\u{F700}": // Up arrow: previous sibling
            navigateSelection(direction: .up)

        case "\u{F701}": // Down arrow: next sibling
            navigateSelection(direction: .down)

        case "\u{F702}": // Left arrow: parent topic
            navigateSelection(direction: .left)

        case "\u{F703}": // Right arrow: first child topic
            navigateSelection(direction: .right)

        case "\u{F705}": // F2: edit selected topic or relationship label
            if let relID = selectedRelationshipID {
                beginEditingRelationshipLabel(id: relID)
            } else if let selectedID = primarySelectedTopicID {
                beginEditing(topicID: selectedID)
            }

        case "+" where primarySelectedTopicID == nil,
             "=" where primarySelectedTopicID == nil:
            zoom(by: 1.15, at: CGPoint(x: bounds.midX, y: bounds.midY))

        case "-" where primarySelectedTopicID == nil,
             "_" where primarySelectedTopicID == nil:
            zoom(by: 1 / 1.15, at: CGPoint(x: bounds.midX, y: bounds.midY))

        case "0" where primarySelectedTopicID == nil:
            fitToWindow()

        case "\u{1b}": // Esc
            if case .relationship = dragMode {
                cancelRelationshipDrag()
                return
            }
            if editingRelationshipID != nil {
                cancelEditingRelationshipLabel()
                return
            }
            if selectedMarker != nil {
                clearMarkerSelection()
                return
            }
            if connectingRelationshipSourceID != nil {
                connectingRelationshipSourceID = nil
                connectingCurrentPoint = nil
                window?.invalidateCursorRects(for: self)
                NSCursor.arrow.set()
                needsDisplay = true
                return
            }
            if selectedRelationshipID != nil {
                selectedRelationshipID = nil
                hideRelationshipOptions()
                needsDisplay = true
                return
            }
            if editingTopicID != nil {
                cancelEditing()
            } else {
                selectedTopicIDs.removeAll()
                needsDisplay = true
            }

        default:
            if let selectedID = primarySelectedTopicID, shouldBeginEditing(for: event) {
                beginEditing(topicID: selectedID)
                editorTextView?.keyDown(with: event)
                return
            }
            super.keyDown(with: event)
        }
    }

    private func shouldBeginEditing(for event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) {
            return false
        }
        if event.specialKey != nil {
            return false
        }
        guard let chars = event.characters, !chars.isEmpty else {
            return false
        }
        for scalar in chars.unicodeScalars {
            // Control characters (0x00...0x1F, 0x7F) are not printable text
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return false
            }
            // Unicode Private Use Area for macOS function/navigation keys (0xF700...0xF8FF)
            if (0xF700...0xF8FF).contains(scalar.value) {
                return false
            }
        }
        return true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 || event.charactersIgnoringModifiers == " " {
            let shouldToggle = (spaceGesture == .pressed)
            spaceGesture = .idle
            window?.invalidateCursorRects(for: self)
            NSCursor.arrow.set()
            if shouldToggle {
                toggleCollapseSelected()
            }
            refreshNoteDisclosureHover()
            return
        }
        super.keyUp(with: event)
    }

    // MARK: - Navigation

    enum NavigationDirection {
        case up, down, left, right
    }

    func navigateSelection(direction: NavigationDirection) {
        let targetID: UUID?
        if let currentID = primarySelectedTopicID {
            let tree = sheet.topicTree(containing: currentID)
            let parentInfo = tree?.findParentAndIndex(of: currentID)
            switch direction {
            case .right:
                if let firstChild = sheet.topic(withID: currentID)?.children.first,
                   layoutResult.frame(of: firstChild.id) != nil {
                    targetID = firstChild.id
                } else {
                    targetID = nil
                }

            case .left:
                targetID = parentInfo?.parent.id

            case .down:
                if let parentInfo {
                    let nextIdx = parentInfo.index + 1
                    targetID = nextIdx < parentInfo.parent.children.count ? parentInfo.parent.children[nextIdx].id : nil
                } else if currentID == tree?.id, let firstChild = tree?.children.first {
                    targetID = firstChild.id
                } else {
                    targetID = nil
                }

            case .up:
                if let parentInfo {
                    let prevIdx = parentInfo.index - 1
                    targetID = prevIdx >= 0 ? parentInfo.parent.children[prevIdx].id : nil
                } else if currentID == tree?.id, let lastChild = tree?.children.last {
                    targetID = lastChild.id
                } else {
                    targetID = nil
                }
            }
        } else {
            targetID = sheet.root.id
        }

        guard let targetID, targetID != primarySelectedTopicID else { return }
        if editingTopicID != nil {
            commitEditing()
        }
        selectTopic(id: targetID)
    }

    // MARK: - Tree Editing Actions

    static func isChildTopicKey(_ event: NSEvent) -> Bool {
        event.keyCode == 48 || event.charactersIgnoringModifiers == "\t" || event.charactersIgnoringModifiers == "\u{0019}"
    }

    static func isSiblingTopicKey(_ event: NSEvent) -> Bool {
        event.keyCode == 36 || event.keyCode == 76 || event.charactersIgnoringModifiers == "\r"
            || event.charactersIgnoringModifiers == "\n" || event.charactersIgnoringModifiers == "\u{0003}"
    }

    private func insertCentralTopicAndEdit(at point: CGPoint) {
        commitEditing()
        var topic = Topic(String(localized: "Central Topic"))
        if let shape = sheet.root.style?.shape { topic.style = TopicStyle(shape: shape) }
        let map = PositionedTopic(topic: topic, center: layoutPoint(from: point))
        performMutation(name: String(localized: "New Central Topic")) { sheet in
            sheet.additionalRoots.append(map)
        }
        beginEditing(topicID: topic.id)
    }

    func insertChildAndEdit() {
        insertChildTopic()
    }

    private func insertChildAndEdit(under parentID: UUID) {
        insertChildTopic(under: parentID)
    }

    func insertChildTopic(under parentID: UUID? = nil, beginEditing: Bool = true) {
        let parentID = parentID ?? primarySelectedTopicID ?? sheet.root.id
        let isUnderRoot = sheet.isCentralTopic(parentID)
        let title = isUnderRoot ? String(localized: "Topic") : String(localized: "Subtopic")
        let actionName = isUnderRoot ? String(localized: "New Topic") : String(localized: "New Subtopic")
        let newChild = Topic(title)
        let newID = newChild.id

        performMutation(name: actionName) { sheet in
            sheet.updateTopic(withID: parentID) { parent in
                parent.collapsed = false
            }
            try sheet.editTopicTree(containing: parentID) { try $0.insertingChild(newChild, under: parentID) }
        }

        guard sheet.topic(withID: newID) != nil else { return }
        selectedTopicIDs = [newID]
        if beginEditing { self.beginEditing(topicID: newID) }
    }

    func insertSiblingAndEdit() {
        insertSiblingTopic()
    }

    func insertSiblingTopic(beginEditing: Bool = true) {
        guard let selectedID = primarySelectedTopicID, !sheet.isCentralTopic(selectedID) else {
            insertChildTopic(beginEditing: beginEditing)
            return
        }

        let isRootChild = sheet.centralTopics.contains { $0.children.contains { $0.id == selectedID } }
        let title = isRootChild ? String(localized: "Topic") : String(localized: "Subtopic")
        let actionName = isRootChild ? String(localized: "New Topic") : String(localized: "New Subtopic")
        let newSibling = Topic(title)
        let newID = newSibling.id

        performMutation(name: actionName) { sheet in
            try sheet.editTopicTree(containing: selectedID) { try $0.insertingSibling(newSibling, adjacentTo: selectedID, after: true) }
        }

        guard sheet.topic(withID: newID) != nil else { return }
        selectedTopicIDs = [newID]
        if beginEditing { self.beginEditing(topicID: newID) }
    }

    func deleteSelected() {
        if let marker = selectedMarker {
            replaceMarker(marker, with: nil)
            return
        }
        if let relID = selectedRelationshipID {
            if relationshipLabelSelected {
                removeRelationshipLabel(id: relID)
            } else {
                deleteRelationship(id: relID)
            }
            return
        }

        let targets = selectedTopicIDs.filter { $0 != sheet.root.id }
        guard !targets.isEmpty else {
            NSSound.beep()
            return
        }

        let primaryID = (primarySelectedTopicID != nil && targets.contains(primarySelectedTopicID!))
            ? primarySelectedTopicID!
            : targets.first!
        let nextTopicToSelect = sheet.nextTopicToSelect(afterDeleting: Set(targets), primaryTarget: primaryID)
        let removedIDs = Set(targets.flatMap { sheet.topic(withID: $0)?.flattened.map(\.id) ?? [] })

        performMutation(name: String(localized: "Delete Topic")) { sheet in
            // Remove any summaries that contain deleted topic or where summary topic is deleted
            sheet.summaries.removeAll { removedIDs.contains($0.summaryTopic.id) }
            for i in sheet.summaries.indices {
                sheet.summaries[i].topicIDs.removeAll { removedIDs.contains($0) }
                for id in targets {
                    sheet.summaries[i].summaryTopic = (try? sheet.summaries[i].summaryTopic.deleting(topicID: id)) ?? sheet.summaries[i].summaryTopic
                }
            }
            sheet.summaries.removeAll { $0.topicIDs.isEmpty }

            // Remove relationships connected to deleted topics
            sheet.relationships.removeAll { removedIDs.contains($0.from) || removedIDs.contains($0.to) }

            sheet.additionalRoots.removeAll { removedIDs.contains($0.topic.id) }
            for id in targets {
                if sheet.topic(withID: id) != nil {
                    try sheet.editTopicTree(containing: id) { try $0.deleting(topicID: id) }
                }
            }
        }

        selectedTopicIDs = [sheet.topic(withID: nextTopicToSelect) == nil ? sheet.root.id : nextTopicToSelect]
        needsDisplay = true
    }

    // MARK: - Relationships & Summaries

    @objc func triggerRelationshipAction() {
        if selectedTopicIDs.count >= 2 {
            let sorted = Array(selectedTopicIDs)
            let fromID = sorted[0]
            let toID = sorted[1]
            if let fromFrame = layoutResult.frames[fromID], let toFrame = layoutResult.frames[toID] {
                let toSide = MindMapRenderer.nearestRelationshipSide(
                    for: toID, frame: toFrame, toward: CGPoint(x: fromFrame.midX, y: fromFrame.midY), in: layoutResult
                )
                let targetMid = MindMapRenderer.edgeMidpoint(of: toFrame, side: toSide)
                let fromSide = MindMapRenderer.nearestRelationshipSide(
                    for: fromID, frame: fromFrame, toward: targetMid, in: layoutResult
                )
                addRelationship(from: fromID, to: toID, fromSide: fromSide, toSide: toSide)
            } else {
                addRelationship(from: fromID, to: toID)
            }
        } else if let singleID = primarySelectedTopicID {
            startConnectingRelationship(from: singleID)
        } else {
            NSSound.beep()
        }
    }

    func addRelationship(from fromID: UUID, to toID: UUID, fromSide: RelationshipSide? = nil, toSide: RelationshipSide? = nil) {
        guard fromID != toID else { return }
        let newRel = Relationship(from: fromID, to: toID, fromSide: fromSide, toSide: toSide)
        performMutation(name: String(localized: "Add Relationship")) { sheet in
            sheet.relationships.append(newRel)
        }
        selectRelationship(newRel, label: false)
        beginEditingRelationshipLabel(id: newRel.id)
    }

    func startConnectingRelationship(from sourceID: UUID) {
        connectingRelationshipSourceID = sourceID
        if let frame = layoutResult.frames[sourceID] {
            connectingCurrentPoint = viewRect(for: frame).origin
        }
        window?.invalidateCursorRects(for: self)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    func relationship(at viewPoint: CGPoint) -> Relationship? {
        let point = layoutPoint(from: viewPoint)
        return sheet.relationships.reversed().first {
            MindMapRenderer.relationshipGeometry(for: $0, in: layoutResult)?.contains(point, tolerance: 9 / zoom) == true
        }
    }

    private func relationshipLabel(at viewPoint: CGPoint) -> Relationship? {
        let point = layoutPoint(from: viewPoint)
        return sheet.relationships.reversed().first { rel in
            guard rel.id != editingRelationshipID, let label = rel.label?.plain,
                  !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult) else { return false }
            return MindMapRenderer.relationshipLabelRect(for: label, geometry: geometry, fontName: sheet.theme.fontName).contains(point)
        }
    }

    private func selectRelationship(_ rel: Relationship, label: Bool) {
        clearMarkerSelection()
        selectedRelationshipID = rel.id
        relationshipLabelSelected = label
        selectedTopicIDs.removeAll()
        if label {
            hideRelationshipOptions()
        } else {
            showRelationshipOptions(for: rel)
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private var selectedRelationship: Relationship? {
        guard let id = selectedRelationshipID else { return nil }
        return sheet.relationships.first { $0.id == id }
    }

    private func relationshipHandleLocations() -> [(handle: RelationshipHandle, point: CGPoint)] {
        guard !relationshipLabelSelected, editingRelationshipID == nil,
              let rel = relationshipDragPreview ?? selectedRelationship,
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult) else { return [] }

        var locations: [(handle: RelationshipHandle, point: CGPoint)] = []
        for (handle, layoutPosition, side) in [
            (RelationshipHandle.sourceAnchor, geometry.start, geometry.fromSide),
            (.targetAnchor, geometry.end, geometry.toSide),
            (.sourceControl, geometry.control1, geometry.fromSide),
            (.targetControl, geometry.control2, geometry.toSide)
        ] {
            let direction = RelationshipGeometry.outwardDirection(for: side)
            var point = viewPoint(from: layoutPosition)
            // Leave a full hit area between handles even when the endpoints nearly overlap on screen.
            while locations.contains(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < 16 }) {
                point.x += 16 * direction.dx
                point.y += 16 * direction.dy
            }
            locations.append((handle, point))
        }
        return locations
    }

    private func drawRelationshipSelection(in ctx: CGContext) {
        guard let rel = relationshipDragPreview ?? selectedRelationship,
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult) else { return }
        let color = rel.colorHex.flatMap(HexColor.cgColor) ?? HexColor.cgColor(sheet.theme.selectionColorHex)
            ?? NSColor.controlAccentColor.cgColor
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.5)

        if relationshipLabelSelected, editingRelationshipID == nil, let label = rel.label?.plain {
            let rect = viewRect(for: MindMapRenderer.relationshipLabelRect(for: label, geometry: geometry, fontName: sheet.theme.fontName))
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.strokePath()
            return
        }

        if case .relationship(let drag) = dragMode, drag.handle.isAnchor, let preview = drag.preview,
           let frame = layoutResult.frames[drag.handle.isSource ? preview.from : preview.to] {
            ctx.addPath(CGPath(roundedRect: viewRect(for: frame).insetBy(dx: -2, dy: -2),
                               cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.strokePath()
        }

        let handles = relationshipHandleLocations()
        ctx.setStrokeColor(color.copy(alpha: 0.55) ?? color)
        ctx.setLineWidth(1)
        for handle in handles {
            let anchor = handle.handle.isSource ? geometry.start : geometry.end
            ctx.strokeLineSegments(between: [viewPoint(from: anchor), handle.point])
        }

        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.5)
        ctx.setFillColor(HexColor.cgColor(sheet.theme.backgroundHex) ?? NSColor.windowBackgroundColor.cgColor)
        for handle in handles {
            let radius: CGFloat = handle.handle.isAnchor ? 5 : 4
            let rect = CGRect(x: handle.point.x - radius, y: handle.point.y - radius, width: 2 * radius, height: 2 * radius)
            let shape = handle.handle.isAnchor ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
            ctx.addPath(shape)
            ctx.drawPath(using: .fillStroke)
        }
    }

    private func beginRelationshipDrag(at location: CGPoint) -> Bool {
        guard let rel = selectedRelationship,
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult),
              let hit = relationshipHandleLocations().first(where: { hypot($0.point.x - location.x, $0.point.y - location.y) <= 7 })
        else { return false }

        dragMode = .relationship(RelationshipDrag(original: rel, geometry: geometry, handle: hit.handle, origin: location))
        hideRelationshipOptions()
        window?.invalidateCursorRects(for: self)
        NSCursor.closedHand.set()
        needsDisplay = true
        return true
    }

    private func relationshipPreview(for drag: RelationshipDrag, at location: CGPoint) -> Relationship? {
        let dx = location.x - drag.origin.x
        let dy = location.y - drag.origin.y
        guard hypot(dx, dy) > 3, bounds.contains(location) else { return nil }
        var preview = drag.original
        if drag.handle.isAnchor {
            let point = layoutPoint(from: location)
            let edgeSlop = 0.5 / zoom
            guard let topicID = topicHits.frontmostTopic(at: point, padding: edgeSlop),
                  let frame = layoutResult.frames[topicID] else { return nil }

            if drag.handle.isSource {
                guard topicID != preview.to else { return nil }
                let attachment = RelationshipGeometry.attachment(nearest: point, in: frame, preferring: drag.geometry.fromSide)
                guard topicID != preview.from || attachment.side != drag.geometry.fromSide
                    || abs(attachment.fraction - (preview.fromEdgeFraction ?? 0.5)) > 0.0001 else { return nil }
                preview.from = topicID
                preview.fromSide = attachment.side
                preview.fromEdgeFraction = attachment.fraction
                preview.toSide = drag.geometry.toSide
            } else {
                guard topicID != preview.from else { return nil }
                let attachment = RelationshipGeometry.attachment(nearest: point, in: frame, preferring: drag.geometry.toSide)
                guard topicID != preview.to || attachment.side != drag.geometry.toSide
                    || abs(attachment.fraction - (preview.toEdgeFraction ?? 0.5)) > 0.0001 else { return nil }
                preview.to = topicID
                preview.toSide = attachment.side
                preview.toEdgeFraction = attachment.fraction
                preview.fromSide = drag.geometry.fromSide
            }
        } else {
            let offset = (drag.handle.isSource ? preview.fromControlOffset : preview.toControlOffset) ?? preview.controlOffset ?? .zero
            let updated = CGSize(width: offset.width + dx / zoom, height: offset.height + dy / zoom)
            if drag.handle.isSource {
                preview.fromControlOffset = updated
            } else {
                preview.toControlOffset = updated
            }
        }
        return preview
    }

    private func finishRelationshipDrag(_ drag: RelationshipDrag, at location: CGPoint) {
        let preview = relationshipPreview(for: drag, at: location)
        cancelRelationshipDrag()
        guard let preview, preview != drag.original, selectedRelationship == drag.original else { return }
        let name = drag.handle.isAnchor ? String(localized: "Move Relationship Anchor") : String(localized: "Adjust Relationship Curve")
        performMutation(name: name) { sheet in
            guard let index = sheet.relationships.firstIndex(where: { $0.id == preview.id }) else { return }
            sheet.relationships[index] = preview
        }
    }

    private func cancelRelationshipDrag() {
        dragMode = .none
        if let rel = selectedRelationship { showRelationshipOptions(for: rel) }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func updateRelationshipOptionsPosition() {
        guard !relationshipLabelSelected, editingRelationshipID == nil,
              let rel = selectedRelationship, let options = relationshipOptionsView, !options.isHidden,
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult) else {
            hideRelationshipOptions()
            return
        }

        let labelRect = viewRect(for: MindMapRenderer.relationshipLabelRect(for: rel.label?.plain, geometry: geometry, fontName: sheet.theme.fontName))
        let size = options.frame.size
        options.frame.origin = CGPoint(x: labelRect.midX - size.width / 2, y: labelRect.minY - size.height - 8)
    }

    func showRelationshipOptions(for rel: Relationship) {
        if relationshipOptionsView == nil {
            let view = RelationshipOptionsView()
            if let chrome { view.applyChrome(chrome) }
            addSubview(view)
            self.relationshipOptionsView = view
        }
        relationshipOptionsView?.update(relationship: rel, in: self)
        relationshipOptionsView?.isHidden = false
        updateRelationshipOptionsPosition()
    }

    func hideRelationshipOptions() {
        relationshipOptionsView?.isHidden = true
    }

    func editRelationshipLabel(id: UUID) {
        beginEditingRelationshipLabel(id: id)
    }

    func beginEditingRelationshipLabel(id: UUID) {
        clearMarkerSelection()
        if editingTopicID != nil {
            commitEditing()
        }
        if editingRelationshipID != nil {
            commitEditingRelationshipLabel()
        }

        guard let rel = sheet.relationships.first(where: { $0.id == id }),
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult) else { return }

        selectRelationship(rel, label: rel.label != nil)
        editingRelationshipID = id
        hideRelationshipOptions()
        let labelRect = MindMapRenderer.relationshipLabelRect(for: rel.label?.plain, geometry: geometry, fontName: sheet.theme.fontName)
        let container = RelationshipLabelContainerView(frame: .zero)
        let bgHex = sheet.theme.backgroundHex
        let borderHex = sheet.theme.selectionColorHex
        container.updateAppearance(backgroundHex: bgHex, borderHex: borderHex)
        addSubview(container)
        self.relationshipLabelContainer = container

        let fontSize: CGFloat = 11
        let font = sheet.theme.fontName.flatMap { NSFont(name: $0, size: fontSize) } ?? .systemFont(ofSize: fontSize)
        let textColor = HexColor.cgColor(sheet.theme.textHex).flatMap { NSColor(cgColor: $0) } ?? .textColor

        let tv = RelationshipEditorTextView(
            frame: NSRect(x: 0, y: 0, width: labelRect.width, height: labelRect.height),
            font: font,
            textColor: textColor
        )
        tv.string = rel.label?.plain ?? ""
        tv.canvasView = self
        container.addSubview(tv)
        self.relationshipLabelTextView = tv

        updateRelationshipLabelEditorPosition()

        tv.onTextChange = { [weak self] _ in
            self?.updateRelationshipLabelEditorPosition()
            self?.needsDisplay = true
        }

        tv.onCommit = { [weak self] in
            self?.commitEditingRelationshipLabel()
        }

        tv.onCancel = { [weak self] in
            self?.cancelEditingRelationshipLabel()
        }

        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    func updateRelationshipLabelEditorPosition() {
        guard let relID = editingRelationshipID,
              let rel = sheet.relationships.first(where: { $0.id == relID }),
              let geometry = MindMapRenderer.relationshipGeometry(for: rel, in: layoutResult),
              let container = relationshipLabelContainer,
              let tv = relationshipLabelTextView else { return }

        let labelRect = MindMapRenderer.relationshipLabelRect(for: tv.string, geometry: geometry, fontName: sheet.theme.fontName)
        container.frame = viewRect(for: labelRect)
        container.bounds = CGRect(origin: .zero, size: labelRect.size)
        tv.frame = container.bounds
        tv.textContainer?.containerSize = NSSize(width: max(1, labelRect.width - 2 * tv.textContainerInset.width),
                                                 height: CGFloat.greatestFiniteMagnitude)
    }

    func commitEditingRelationshipLabel() {
        guard let relID = editingRelationshipID else { return }
        let finalText = relationshipLabelTextView?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        endRelationshipLabelEditing()

        if let rel = sheet.relationships.first(where: { $0.id == relID }) {
            let previousText = rel.label?.plain ?? ""
            if finalText != previousText {
                performMutation(name: String(localized: "Edit Relationship Label")) { sheet in
                    guard let idx = sheet.relationships.firstIndex(where: { $0.id == relID }) else { return }
                    sheet.relationships[idx].label = finalText.isEmpty ? nil : RichText(finalText)
                }
            }
        }
        if let rel = selectedRelationship { selectRelationship(rel, label: rel.label != nil) }
    }

    func cancelEditingRelationshipLabel() {
        guard editingRelationshipID != nil else { return }
        endRelationshipLabelEditing()
        if let rel = selectedRelationship { selectRelationship(rel, label: rel.label != nil) }
    }

    private func removeRelationshipLabel(id: UUID) {
        selectedRelationshipID = nil
        hideRelationshipOptions()
        performMutation(name: String(localized: "Delete Label")) { sheet in
            guard let index = sheet.relationships.firstIndex(where: { $0.id == id }) else { return }
            sheet.relationships[index].label = nil
        }
    }

    private func endRelationshipLabelEditing() {
        editingRelationshipID = nil
        relationshipLabelTextView?.removeFromSuperview()
        relationshipLabelContainer?.removeFromSuperview()
        relationshipLabelTextView = nil
        relationshipLabelContainer = nil
        window?.makeFirstResponder(self)
    }

    func deleteRelationship(id: UUID) {
        if editingRelationshipID == id {
            endRelationshipLabelEditing()
        }
        performMutation(name: String(localized: "Delete Relationship")) { sheet in
            sheet.relationships.removeAll { $0.id == id }
        }
        selectedRelationshipID = nil
        hideRelationshipOptions()
        needsDisplay = true
    }

    @objc func addSummary() {
        guard let topicIDs = sheet.summaryTopicIDs(for: selectedTopicIDs) else {
            NSSound.beep()
            return
        }

        // If duplicate summary covering the exact same topicIDs already exists, focus and edit it
        if let existing = sheet.summaries.first(where: { $0.topicIDs == topicIDs }) {
            selectedTopicIDs = [existing.summaryTopic.id]
            selectedRelationshipID = nil
            hideRelationshipOptions()
            needsDisplay = true
            beginEditing(topicID: existing.summaryTopic.id)
            return
        }

        var summaryTopic = Topic(title: RichText(String(localized: "Summary")))
        if let shape = sheet.root.style?.shape {
            summaryTopic.style = TopicStyle(shape: shape)
        }
        let newSummary = Summary(topicIDs: topicIDs, summaryTopic: summaryTopic)

        performMutation(name: String(localized: "Add Summary")) { sheet in
            sheet.summaries.append(newSummary)
        }

        selectedTopicIDs = [summaryTopic.id]
        selectedRelationshipID = nil
        hideRelationshipOptions()
        needsDisplay = true
        beginEditing(topicID: summaryTopic.id)
    }

    func toggleCollapseSelected() {
        guard selectedTopicIDs.count == 1, let id = primarySelectedTopicID else { return }
        toggleTopicCollapse(for: id)
    }

    @objc private func contextToggleTopicCollapse(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        toggleTopicCollapse(for: id)
    }

    private func topicCollapseActionTitle(collapsing: Bool) -> String {
        collapsing ? String(localized: "Collapse Branch") : String(localized: "Expand Branch")
    }

    private func toggleTopicCollapse(for id: UUID) {
        commitEditing()
        guard let disclosure = layoutResult.topicDisclosure(for: id) else { return }
        let collapsed = disclosure.hiddenChildCount == 0
        let actionName = topicCollapseActionTitle(collapsing: collapsed)
        DiagnosticLogStore.shared.record(.action, actionName)
        selectedRelationshipID = nil
        hideRelationshipOptions()
        selectTopic(id: id)
        setTopicCollapsed(collapsed, for: id, actionName: actionName)
    }

    private func setTopicCollapsed(_ collapsed: Bool, for id: UUID, actionName: String) {
        guard let topic = sheet.topic(withID: id), !topic.children.isEmpty else { return }
        let previous = topic.collapsed
        let anchor = layoutResult.frame(of: id).map { viewPoint(from: $0.origin) }
        if previous != collapsed {
            registerSheetUndo(name: actionName) { target in
                target.setTopicCollapsed(previous, for: id, actionName: actionName)
            }
            sheet.updateTopic(withID: id) { $0.collapsed = collapsed }
        }
        // A search reveal can keep ancestors open until the user explicitly folds one.
        if collapsed, let revealedTopicID, revealedTopicID != id,
           makeUnfoldedSheet(for: revealedTopicID)?.topic(withID: id)?.collapsed == false {
            self.revealedTopicID = id
        }
        rebuildLayout()
        if let anchor, let frame = layoutResult.frame(of: id) {
            let origin = viewPoint(from: frame.origin)
            offset.x += anchor.x - origin.x
            offset.y += anchor.y - origin.y
        }
        let visibleSelection = selectedTopicIDs.filter { layoutResult.frame(of: $0) != nil }
        if visibleSelection != selectedTopicIDs {
            selectedTopicIDs = visibleSelection.isEmpty && layoutResult.frame(of: id) != nil ? [id] : visibleSelection
        }
        if previous != collapsed { onSheetModified?(sheet) }
        updateEditorPosition()
        updateRelationshipOptionsPosition()
        needsDisplay = true
    }

    func moveSelectedSibling(direction: SiblingMoveDirection) {
        guard let selectedID = primarySelectedTopicID, !sheet.isCentralTopic(selectedID) else { return }

        performMutation(name: String(localized: "Move Topic")) { sheet in
            try sheet.editTopicTree(containing: selectedID) { try $0.movingSibling(topicID: selectedID, direction: direction) }
        }
    }

    func indentSelected() {
        guard let selectedID = primarySelectedTopicID, !sheet.isCentralTopic(selectedID) else { return }

        performMutation(name: String(localized: "Indent Topic")) { sheet in
            try sheet.editTopicTree(containing: selectedID) { try $0.indenting(topicID: selectedID) }
        }
    }

    func outdentSelected() {
        guard let selectedID = primarySelectedTopicID, !sheet.isCentralTopic(selectedID) else { return }

        performMutation(name: String(localized: "Outdent Topic")) { sheet in
            try sheet.editTopicTree(containing: selectedID) { try $0.outdenting(topicID: selectedID) }
        }
    }

    @objc func moveTopicUp(_ sender: Any?) {
        moveSelectedSibling(direction: .up)
    }

    @objc func moveTopicDown(_ sender: Any?) {
        moveSelectedSibling(direction: .down)
    }

    @objc func indentTopic(_ sender: Any?) {
        indentSelected()
    }

    @objc func outdentTopic(_ sender: Any?) {
        outdentSelected()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(undo(_:)) {
            return undoManager?.canUndo == true
        }
        if menuItem.action == #selector(redo(_:)) {
            return undoManager?.canRedo == true
        }
        if menuItem.action == #selector(copySelectionAsPNG(_:)) {
            return !selectedTopicIDs.isEmpty
        }

        guard let selectedID = primarySelectedTopicID, let tree = sheet.topicTree(containing: selectedID), selectedID != tree.id else {
            if menuItem.action == #selector(moveTopicUp(_:)) ||
               menuItem.action == #selector(moveTopicDown(_:)) ||
               menuItem.action == #selector(indentTopic(_:)) ||
               menuItem.action == #selector(outdentTopic(_:)) {
                return false
            }
            return true
        }

        if menuItem.action == #selector(moveTopicUp(_:)) {
            return tree.canMoveSibling(topicID: selectedID, direction: .up)
        }
        if menuItem.action == #selector(moveTopicDown(_:)) {
            return tree.canMoveSibling(topicID: selectedID, direction: .down)
        }
        if menuItem.action == #selector(indentTopic(_:)) {
            return tree.canIndent(topicID: selectedID)
        }
        if menuItem.action == #selector(outdentTopic(_:)) {
            return tree.canOutdent(topicID: selectedID)
        }

        return true
    }

    // MARK: - Clipboard (Cut, Copy, Paste)

    private static let topicUTIPasteboardType = NSPasteboard.PasteboardType("com.maplet.topic")
    static let topicsPasteboardType = NSPasteboard.PasteboardType("com.maplet.topics")
    private static let markerIconsPasteboardType = NSPasteboard.PasteboardType("com.maplet.topic-marker-icons")
    private static let imageResourcesPasteboardType = NSPasteboard.PasteboardType("com.maplet.topic-image-resources")

    @objc func copy(_ sender: Any?) {
        _ = copySelectedTopics(to: .general)
    }

    private func copySelectedTopics(to pasteboard: NSPasteboard) -> Bool {
        let topics = sheet.selectedTopicSubtrees(from: selectedTopicIDs)
        guard let first = topics.first else { return false }

        let item = NSPasteboardItem()
        let encoder = JSONEncoder()
        let isSingleSelection = selectedTopicIDs.count == 1
        let type = isSingleSelection ? Self.topicUTIPasteboardType : Self.topicsPasteboardType
        let data = isSingleSelection ? try? encoder.encode(first) : try? encoder.encode(topics)
        guard let data, item.setData(data, forType: type) else { return false }

        if let icons = sheet.markerIcons {
            let used = Set(topics.lazy.flatMap(\.flattened).flatMap(\.markers).compactMap { marker -> UUID? in
                if case .custom(let id) = marker { return id }
                return nil
            })
            let assets = icons.filter { used.contains($0.key) }
            if !assets.isEmpty {
                guard let data = try? encoder.encode(assets),
                      item.setData(data, forType: Self.markerIconsPasteboardType) else { return false }
            }
        }

        let usedImages = Set(topics.lazy.flatMap(\.flattened).compactMap { $0.image?.resourceName })
        if !usedImages.isEmpty {
            let imageAssets = resources.filter { usedImages.contains($0.key) }
            if !imageAssets.isEmpty {
                guard let data = try? encoder.encode(imageAssets),
                      item.setData(data, forType: Self.imageResourcesPasteboardType) else { return false }
            }
        }

        let outline = topics.map { $0.plainTextOutline() }.joined(separator: "\n")
        guard item.setString(outline, forType: .string) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    @objc func cut(_ sender: Any?) {
        guard selectedMarker == nil,
              selectedRelationshipID != nil || copySelectedTopics(to: .general) else { return }
        deleteSelected()
    }

    @objc func copyAsMarkdownList(_ sender: Any?) {
        copyAsMarkdown(style: .list, selectedSeparator: "\n")
    }

    @objc func copyAsMarkdownOutline(_ sender: Any?) {
        copyAsMarkdown(style: .headings, selectedSeparator: "\n\n")
    }

    @objc func copySelectionAsPNG(_ sender: Any?) {
        let targetIDs = selectedTopicIDs
        guard !targetIDs.isEmpty else { return }
        let scale: CGFloat = 2
        guard let pngData = PNGExporter.selectionData(
            sheet: sheet,
            layout: layoutResult,
            selectedTopicIDs: targetIDs,
            scale: scale,
            padding: 10,
            cornerRadius: 12,
            watermarkText: AppWatermarkSettings.activeText,
            resources: resources
        ) else { return }

        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        if let rep = NSBitmapImageRep(data: pngData) {
            rep.size = NSSize(
                width: CGFloat(rep.pixelsWide) / scale,
                height: CGFloat(rep.pixelsHigh) / scale
            )
            if let tiffData = rep.tiffRepresentation {
                item.setData(tiffData, forType: .tiff)
            }
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        NSSound(named: "Tink")?.play()
    }

    private func copyAsMarkdown(style: MarkdownFormat.Style, selectedSeparator: String) {
        let selectedTopics = selectedTopicIDs.compactMap { sheet.topic(withID: $0) }
        let md: String
        if !selectedTopics.isEmpty {
            md = selectedTopics.map { MarkdownFormat.export(topic: $0, style: style) }.joined(separator: selectedSeparator)
        } else {
            md = sheet.centralTopics.map { MarkdownFormat.export(topic: $0, style: style) }.joined(separator: "\n\n")
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(md, forType: .string)

        if selectedTopics.count == 1, let topic = selectedTopics.first {
            if let data = try? JSONEncoder().encode(topic) {
                pasteboard.setData(data, forType: Self.topicUTIPasteboardType)
            }
        } else if selectedTopics.isEmpty, sheet.additionalRoots.isEmpty {
            if let data = try? JSONEncoder().encode(sheet.root) {
                pasteboard.setData(data, forType: Self.topicUTIPasteboardType)
            }
        }
        NSSound(named: "Tink")?.play()
    }

    @objc func duplicateSelected(_ sender: Any?) {
        guard let currentID = primarySelectedTopicID, let topic = sheet.topic(withID: currentID) else { return }
        if let map = sheet.additionalRoots.first(where: { $0.topic.id == currentID }) {
            let cloned = assignFreshIDs(topic)
            let center = CGPoint(x: map.center.x + 40, y: map.center.y + 40)
            performMutation(name: String(localized: "Duplicate Topic")) { sheet in
                sheet.additionalRoots.append(PositionedTopic(topic: cloned, center: center))
            }
            selectTopic(id: cloned.id)
            return
        }
        guard let (parent, index) = sheet.topicTree(containing: currentID)?.findParentAndIndex(of: currentID) else { return }

        let cloned = assignFreshIDs(topic)
        let newID = cloned.id

        performMutation(name: String(localized: "Duplicate Topic")) { sheet in
            try sheet.editTopicTree(containing: parent.id) { try $0.insertingChild(cloned, under: parent.id, at: index + 1) }
        }

        selectedTopicIDs = [newID]
        needsDisplay = true
    }

    @objc func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general

        // Priority 1: Image on pasteboard -> attach image resource to topic
        if let (imageData, originalSize) = readImageFromPasteboard(pasteboard) {
            pasteImage(data: imageData, originalSize: originalSize)
            return
        }

        let targetParentID = primarySelectedTopicID ?? sheet.root.id

        // Attempt 2: Internal custom UTI
        let decoder = JSONDecoder()
        let copiedTopics = pasteboard.data(forType: Self.topicsPasteboardType).flatMap {
            try? decoder.decode([Topic].self, from: $0)
        } ?? pasteboard.data(forType: Self.topicUTIPasteboardType).flatMap {
            try? [decoder.decode(Topic.self, from: $0)]
        } ?? []
        if !copiedTopics.isEmpty {
            guard sheet.topic(withID: targetParentID) != nil else { return }
            let pastedTopics = copiedTopics.map(assignFreshIDs)
            let assets = pasteboard.data(forType: Self.markerIconsPasteboardType).flatMap {
                try? decoder.decode([UUID: ImportedMarkerIcon].self, from: $0)
            } ?? [:]
            let imageAssets = pasteboard.data(forType: Self.imageResourcesPasteboardType).flatMap {
                try? decoder.decode([String: Data].self, from: $0)
            } ?? [:]
            var imageNameRemap: [String: String] = [:]
            for (name, data) in imageAssets {
                if let existing = resources[name] {
                    if existing != data {
                        let ext = (name as NSString).pathExtension
                        let uniqueName = ext.isEmpty
                            ? "image-\(UUID().uuidString.prefix(8))"
                            : "image-\(UUID().uuidString.prefix(8)).\(ext)"
                        resources[uniqueName] = data
                        onResourceAdded?(uniqueName, data)
                        imageNameRemap[name] = uniqueName
                    }
                } else {
                    resources[name] = data
                    onResourceAdded?(name, data)
                }
            }
            if !imageAssets.isEmpty {
                renderer.resources = resources
            }
            let actionName = pastedTopics.count == 1 ? String(localized: "Paste Topic") : String(localized: "Paste List")
            performMutation(name: actionName) { sheet in
                let replacements = assets.mapValues { sheet.embedMarkerIcon($0) }
                var topics = replacements.isEmpty ? pastedTopics : pastedTopics.map { remapMarkerIcons(in: $0, using: replacements) }
                if !imageNameRemap.isEmpty {
                    topics = topics.map { remapImageResources(in: $0, using: imageNameRemap) }
                }
                sheet.updateTopic(withID: targetParentID) { parent in
                    parent.collapsed = false
                    parent.children.append(contentsOf: topics)
                }
            }
            selectedTopicIDs = Set(pastedTopics.map(\.id))
            return
        }

        // Attempt 3: List / Outline text from another app or text selection
        if let string = pasteboard.string(forType: .string) {
            let parsedTopics = Topic.parseListHierarchy(string).map { assignFreshIDs($0) }
            guard !parsedTopics.isEmpty else { return }

            let isDefaultRoot = (targetParentID == sheet.root.id &&
                                 sheet.root.children.isEmpty &&
                                 (sheet.root.title.plain == "Central Topic" || sheet.root.title.plain == String(localized: "Central Topic")))

            performMutation(name: String(localized: "Paste List")) { sheet in
                if isDefaultRoot {
                    if parsedTopics.count == 1 && !parsedTopics[0].children.isEmpty {
                        // Single root topic with children: replace default central topic
                        sheet.root.title = parsedTopics[0].title
                        sheet.root.children = parsedTopics[0].children
                        sheet.root.note = parsedTopics[0].note
                        sheet.root.markers = parsedTopics[0].markers
                        sheet.root.style = parsedTopics[0].style
                        selectedTopicIDs = [sheet.root.id]
                        return
                    } else {
                        // Multiple topics: insert as children of Central Topic
                        sheet.root.collapsed = false
                        for topic in parsedTopics {
                            sheet.root.children.append(topic)
                        }
                    }
                } else {
                    // Regular paste: insert parsed topics under selected topic
                    sheet.updateTopic(withID: targetParentID) { parent in
                        parent.collapsed = false
                    }
                    try sheet.editTopicTree(containing: targetParentID) { root in
                        try parsedTopics.reduce(root) { try $0.insertingChild($1, under: targetParentID) }
                    }
                }
            }
            if !isDefaultRoot || parsedTopics.count > 1 || parsedTopics[0].children.isEmpty {
                selectedTopicIDs = Set(parsedTopics.map(\.id))
            }
            needsDisplay = true
        }
    }

    func pasteImage(data: Data, originalSize: CGSize) {
        let resourceName = "image-\(UUID().uuidString.prefix(8)).png"
        resources[resourceName] = data
        renderer.resources = resources
        onResourceAdded?(resourceName, data)

        let aspectRatio = (originalSize.height > 0) ? (originalSize.width / originalSize.height) : (4.0 / 3.0)
        let defaultWidth = min(240.0, max(80.0, originalSize.width > 0 ? min(240.0, originalSize.width) : 200.0))
        let defaultHeight = max(30.0, round(defaultWidth / aspectRatio))

        let targetID = primarySelectedTopicID ?? sheet.root.id

        performMutation(name: String(localized: "Paste Image")) { sheet in
            sheet.updateTopic(withID: targetID) { topic in
                topic.image = TopicImage(
                    resourceName: resourceName,
                    width: Double(defaultWidth),
                    height: Double(defaultHeight)
                )
            }
        }

        selectedTopicIDs = [targetID]
        needsDisplay = true
    }

    private func remapMarkerIcons(in topic: Topic, using replacements: [UUID: Marker]) -> Topic {
        var topic = topic
        topic.markers = topic.markers.map { marker in
            if case .custom(let id) = marker { return replacements[id] ?? marker }
            return marker
        }
        topic.children = topic.children.map { remapMarkerIcons(in: $0, using: replacements) }
        return topic
    }

    private func remapImageResources(in topic: Topic, using replacements: [String: String]) -> Topic {
        var topic = topic
        if let image = topic.image, let replacement = replacements[image.resourceName] {
            topic.image = TopicImage(resourceName: replacement, width: image.width, height: image.height)
        }
        topic.children = topic.children.map { remapImageResources(in: $0, using: replacements) }
        return topic
    }

    private static let supportedImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "tiff", "tif", "bmp", "webp", "heic"]

    func canPasteImage(from pasteboard: NSPasteboard) -> Bool {
        if pasteboard.availableType(from: [.png, .tiff]) != nil {
            return true
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           urls.contains(where: { Self.supportedImageExtensions.contains($0.pathExtension.lowercased()) }) {
            return true
        }
        return NSImage.canInit(with: pasteboard)
    }

    private func readImageFromPasteboard(_ pasteboard: NSPasteboard) -> (data: Data, size: CGSize)? {
        if let pngData = pasteboard.data(forType: .png),
           let rep = NSBitmapImageRep(data: pngData) {
            return (pngData, CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        }

        if let tiffData = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:]) {
            return (pngData, CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            for url in urls where Self.supportedImageExtensions.contains(url.pathExtension.lowercased()) {
                if let fileData = try? Data(contentsOf: url),
                   let rep = NSBitmapImageRep(data: fileData),
                   let pngData = rep.representation(using: .png, properties: [:]) {
                    return (pngData, CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
                }
            }
        }

        if let image = NSImage(pasteboard: pasteboard),
           let tiffData = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:]) {
            return (pngData, CGSize(width: rep.pixelsWide > 0 ? CGFloat(rep.pixelsWide) : image.size.width,
                                  height: rep.pixelsHigh > 0 ? CGFloat(rep.pixelsHigh) : image.size.height))
        }

        return nil
    }

    @objc override func selectAll(_ sender: Any?) {
        selectedTopicIDs = Set(sheet.centralTopics.flatMap { $0.flattened.map(\.id) })
        needsDisplay = true
    }

    private func assignFreshIDs(_ topic: Topic) -> Topic {
        var copy = topic
        copy.id = UUID()
        copy.createdAt = Date()
        copy.children = copy.children.map { assignFreshIDs($0) }
        return copy
    }

    // MARK: - Inline Editing

    private final class FlippedEditorContainerView: NSView {
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
            let local = convert(point, from: superview)
            for subview in subviews.reversed() where !subview.isHidden && subview.frame.insetBy(dx: -2, dy: -2).contains(local) {
                if let hit = subview.hitTest(local) {
                    return hit
                }
            }
            return nil
        }
    }

    func beginEditing(topicID: UUID) {
        clearMarkerSelection()
        if editingTopicID != nil {
            commitEditing()
        }

        guard let topic = sheet.topic(withID: topicID),
              let nodeFrame = layoutResult.frames[topicID], let drawingSnapshot,
              let geometry = renderer.titleDrawingGeometry(for: topicID, in: drawingSnapshot) else { return }
        DiagnosticLogStore.shared.record(.action, "Edit Topic")

        let depth = layoutResult.depths[topicID] ?? 0
        let fontSize = CGFloat(sheet.theme.effectiveFontSize(for: topic, at: depth))
        let textRect = editorTitleRect(geometry.rect, in: nodeFrame)
        editingTopicID = topicID
        selectedTopicIDs = [topicID]

        let textColor = editorTextColor(for: topic)
        let font = editorFont(for: topic, size: fontSize)

        let container = FlippedEditorContainerView()
        container.clipsToBounds = true
        addSubview(container)
        self.editorContainer = container

        let tv = NodeEditorTextView(frame: textRect, font: font, textColor: textColor)
        let alignment: NSTextAlignment = switch topic.textAlignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        tv.alignment = alignment
        let defaultTitle = defaultTitleIfUnmodified(for: topic)
        if let defaultTitle {
            tv.placeholderString = defaultTitle
            tv.placeholderColor = textColor.withAlphaComponent(0.45)
            tv.string = ""
        } else {
            tv.placeholderString = ""
            tv.string = topic.title.plain
        }
        tv.canvasView = self
        container.addSubview(tv)
        self.editorTextView = tv

        if topic.image != nil && topic.title.plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rebuildLayout()
        }
        updateEditorPosition()

        tv.onTextChange = { [weak self] _ in
            self?.handleLiveTextChange()
        }

        tv.onCommit = { [weak self] in
            self?.commitEditing()
        }

        tv.onCommitChild = { [weak self] in
            self?.commitEditing(createChild: true)
        }

        tv.onCancel = { [weak self] in
            self?.cancelEditing()
        }

        tv.onNavigate = { [weak self] direction in
            self?.navigateSelection(direction: direction)
        }

        window?.makeFirstResponder(tv)
        if defaultTitle != nil {
            tv.setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            tv.selectAll(nil)
        }
        needsDisplay = true
    }

    private func defaultTitleIfUnmodified(for topic: Topic) -> String? {
        let english: String
        let localized: String
        if sheet.isCentralTopic(topic.id) {
            english = "Central Topic"
            localized = String(localized: "Central Topic")
        } else if sheet.summaries.contains(where: { $0.summaryTopic.id == topic.id }) {
            english = "Summary"
            localized = String(localized: "Summary")
        } else if sheet.centralTopics.contains(where: { $0.children.contains { $0.id == topic.id } }) {
            english = "Topic"
            localized = String(localized: "Topic")
        } else {
            english = "Subtopic"
            localized = String(localized: "Subtopic")
        }
        let plain = topic.title.plain
        return (plain == english || plain == localized) ? localized : nil
    }

    private func handleLiveTextChange() {
        rebuildLayout()
        updateEditorPosition()
        needsDisplay = true
    }

    private func updateEditorPosition() {
        updateRelationshipLabelEditorPosition()
        updateRelationshipOptionsPosition()
        guard let topicID = editingTopicID,
              let nodeFrame = layoutResult.frames[topicID],
              let container = editorContainer,
              let tv = editorTextView,
              let topic = sheet.topic(withID: topicID), let drawingSnapshot,
              let geometry = renderer.titleDrawingGeometry(for: topicID, in: drawingSnapshot) else { return }

        // A native view transform keeps rendering, hit testing, and IME coordinates in agreement.
        container.frame = viewRect(for: nodeFrame)
        container.bounds = CGRect(origin: .zero, size: nodeFrame.size)

        let textRect = editorTitleRect(geometry.rect, in: nodeFrame)
        let alignment: NSTextAlignment = switch topic.textAlignment {
        case .left: .left
        case .center: .center
        case .right: .right
        case .justified: .justified
        }
        if tv.alignment != alignment { tv.alignment = alignment }
        let hasNote = topic.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let badge = hasNote ? layoutResult.noteBadgeRect(for: topicID, config: config) : nil
        let maxX = badge.map { max(textRect.maxX, $0.minX - nodeFrame.minX - 1) } ?? nodeFrame.width - config.nodePaddingX
        let minX = geometry.markerEndX.map { min(textRect.minX, $0 - nodeFrame.minX + 2) } ?? config.nodePaddingX / 2
        tv.positionTitle(in: textRect, baseline: geometry.baseline.map { $0 - nodeFrame.minY },
                         lineCount: geometry.lineCount, minX: minX, maxX: maxX)
    }

    private func editorTitleRect(_ title: CGRect, in frame: CGRect) -> CGRect {
        // Empty titles, including image-only topics, still need a visible insertion line.
        return CGRect(
            x: title.minX - frame.minX, y: title.minY - frame.minY,
            width: max(16, title.width), height: max(16, title.height)
        )
    }

    private func editorFont(for topic: Topic, size: CGFloat) -> NSFont {
        let runs = topic.styledTitle.runs
        let bold = topic.style?.bold ?? (!runs.isEmpty && runs.allSatisfy(\.bold))
        let italic = topic.style?.italic ?? (!runs.isEmpty && runs.allSatisfy(\.italic))
        let ctFont = AttributedText.makeFont(size: size, bold: bold, italic: italic, name: sheet.theme.fontName)
        return (ctFont as AnyObject) as! NSFont
    }

    private func editorTextColor(for topic: Topic) -> NSColor {
        let isSummary = sheet.summaries.contains { $0.summaryTopic.id == topic.id }
        return NSColor(cgColor: sheet.theme.readableTextColor(for: topic, isSummary: isSummary)) ?? .textColor
    }

    func commitEditing(createChild: Bool = false) {
        guard let topicID = editingTopicID else { return }
        let finalText = editorTextView?.string ?? ""
        endInlineEditing()

        if let title = sheet.topic(withID: topicID)?.title,
           finalText != title.plain,
           !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setTitle(RichText(finalText), for: topicID)
        } else {
            rebuildLayout()
            needsDisplay = true
        }

        if createChild {
            selectedTopicIDs = [topicID]
            insertChildAndEdit()
        }
    }

    func commitPendingEdits() {
        commitEditing()
        commitEditingRelationshipLabel()
        notePopover?.close()
    }

    private func setTitle(_ title: RichText, for topicID: UUID) {
        guard let previousTitle = sheet.topic(withID: topicID)?.title,
              previousTitle != title else { return }
        DiagnosticLogStore.shared.record(.action, "Commit Topic Edit")

        registerSheetUndo(name: String(localized: "Edit Topic Title")) { target in
            target.setTitle(previousTitle, for: topicID)
        }
        sheet.updateTopic(withID: topicID) { $0.title = title }
        rebuildLayout()
        onSheetModified?(sheet)
        updateEditorPosition()
        needsDisplay = true
    }

    func cancelEditing() {
        guard editingTopicID != nil else { return }
        endInlineEditing()
        rebuildLayout()
        needsDisplay = true
    }

    private func endInlineEditing() {
        editingTopicID = nil
        editorTextView?.removeFromSuperview()
        editorContainer?.removeFromSuperview()
        editorTextView = nil
        editorContainer = nil
        window?.makeFirstResponder(self)
    }
}

// MARK: - NSViewToolTipOwner

extension MindrrCanvasView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        if let id = topicDisclosureID(at: point), let disclosure = layoutResult.topicDisclosure(for: id) {
            return topicCollapseActionTitle(collapsing: disclosure.hiddenChildCount == 0)
        }
        if let id = noteDisclosureTopicID(at: point) { return noteDisclosureTitle(for: id) }
        // Priority 1: Note badge hover
        if let topicID = noteBadgeTopicID(at: point), let topic = sheet.topic(withID: topicID),
           let note = topic.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if layoutResult.hasNoteDisclosure(for: topicID) {
                return String(localized: "Edit Note")
            }
            return "📝 \(topic.title.plain)\n\n\(note)"
        }

        // Priority 2: Topic node hover
        if let hitID = topicID(at: point),
           let topic = sheet.topic(withID: hitID) {
            if !layoutResult.hasNoteDisclosure(for: hitID),
               let note = topic.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "📝 \(topic.title.plain)\n\n\(note)"
            } else if let link = topic.link {
                return "🔗 \(link.absoluteString)"
            }
        }

        return ""
    }
}
