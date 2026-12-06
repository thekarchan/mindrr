import AppKit
import MindKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let canvas: MindrrCanvasView
    private let presentation = OnboardingPresentation()
    private let onFinish: @MainActor @Sendable () -> Void
    private var step: OnboardingStep? = .child
    private var feedback: Task<Void, Never>?

    init(onFinish: @escaping @MainActor @Sendable () -> Void) {
        self.onFinish = onFinish
        let sheet = AppDefaultStyle.createDefaultSheet()
        canvas = MindrrCanvasView(sheet: sheet, showsZoomIndicator: false)
        canvas.selectTopic(id: sheet.root.id)

        let window = OnboardingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 380),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Welcome to Mindrr")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed

        super.init(window: window)
        window.delegate = self
        window.handleLessonKey = { [weak self] event in self?.handleLessonKey(event) == true }
        window.contentView = NSHostingView(rootView: OnboardingView(
            canvas: canvas, presentation: presentation, skip: { [weak self] in self?.close() }
        ))
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) {
        feedback?.cancel()
        // Let AppKit finish closing the welcome window before making a document key.
        DispatchQueue.main.async(execute: onFinish)
    }

    private func handleLessonKey(_ event: NSEvent) -> Bool {
        guard let step, step.matches(event) else { return false }
        guard !event.isARepeat else { return true }

        feedback?.cancel()
        presentation.step = step
        presentation.pressed = true
        presentation.saveFailed = false

        if perform(step) {
            self.step = step.next
            presentation.saved = self.step == nil
        }

        feedback = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled, let self else { return }
            self.presentation.pressed = false
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }

            if let step = self.step {
                self.presentation.step = step
                if let window = self.window, window.isKeyWindow {
                    NSAccessibility.post(
                        element: window, notification: .announcementRequested,
                        userInfo: [.announcement: self.presentation.saveFailed
                            ? String(localized: "Couldn’t save the practice map. Press ⌘S to try again.")
                            : step.instruction]
                    )
                }
            } else {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self.close()
            }
        }
        return true
    }

    private func perform(_ step: OnboardingStep) -> Bool {
        let childCount = canvas.sheet.root.children.count
        switch step {
        case .child:
            canvas.insertChildTopic(beginEditing: false)
        case .sibling:
            canvas.insertSiblingTopic(beginEditing: false)
        case .save:
            do {
                try savePracticeMap()
                return true
            } catch {
                DiagnosticLogStore.shared.record(.failure, "Save Practice Map", error: error)
                presentation.saveFailed = true
                return false
            }
        }
        canvas.fitToWindow(userInitiated: false)
        return canvas.sheet.root.children.count == childCount + 1
    }

    private func savePracticeMap() throws {
        // Use the native archive writer without registering a document or updating recent files.
        let document = MindrrDocument()
        document.mindDocument = MindMapDocument(sheets: [canvas.sheet])
        let data = try document.data(ofType: MindrrDocument.nativeFileType)
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Practice").appendingPathExtension(MindrrDocument.preferredFileExtension)
        try data.write(to: url, options: .atomic)
    }
}

private final class OnboardingWindow: NSWindow {
    var handleLessonKey: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        (isKeyWindow && handleLessonKey?(event) == true) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow && event.type == .keyDown {
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
                performClose(nil)
                return
            }
            if handleLessonKey?(event) == true { return }
        }
        super.sendEvent(event)
    }
}

enum OnboardingStep: Int {
    case child, sibling, save

    var next: Self? { Self(rawValue: rawValue + 1) }

    var heading: String {
        switch self {
        case .child: String(localized: "Add Subtopic")
        case .sibling: String(localized: "Add Sibling Topic")
        case .save: String(localized: "Save")
        }
    }

    var instruction: String {
        switch self {
        case .child: String(localized: "Press Tab on your keyboard.")
        case .sibling: String(localized: "Press Return on your keyboard.")
        case .save: String(localized: "Press ⌘S to save the practice map.")
        }
    }

    @MainActor func matches(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch self {
        case .child: return modifiers.isEmpty && MindrrCanvasView.isChildTopicKey(event)
        case .sibling: return modifiers.isEmpty && MindrrCanvasView.isSiblingTopicKey(event)
        case .save: return modifiers == .command && event.charactersIgnoringModifiers?.lowercased() == MindrrDocument.saveKeyEquivalent
        }
    }
}

@MainActor
private final class OnboardingPresentation: ObservableObject {
    @Published var step = OnboardingStep.child
    @Published var pressed = false
    @Published var saved = false
    @Published var saveFailed = false
}

private struct OnboardingView: View {
    let canvas: MindrrCanvasView
    @ObservedObject var presentation: OnboardingPresentation
    let skip: () -> Void

    var body: some View {
        VStack(spacing: PageLayout.spacing) {
            VStack(spacing: 4) {
                Text(verbatim: "Mindrr")
                    .font(.system(size: 32, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: "Type it. Save it. It’s yours.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: PageLayout.spacing) {
                lesson
                    .frame(width: 236)

                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text(presentation.saved ? String(localized: "Practice Map Saved") : String(localized: "Practice Map"))
                    } icon: {
                        if presentation.saved { Image(systemName: "checkmark.circle.fill") }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                    OnboardingCanvas(canvas: canvas)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                }
                .frame(height: 212)
            }

            HStack {
                HStack(spacing: 4) {
                    ForEach(0..<3) { index in
                        Capsule()
                            .fill(.primary.opacity(index <= presentation.step.rawValue ? 0.8 : 0.16))
                            .frame(width: 13, height: 3)
                    }
                }
                .accessibilityLabel(String(localized: "Step \(presentation.step.rawValue + 1) of 3"))
                Spacer()
                Button(String(localized: "Skip"), action: skip)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
        .padding(.bottom, 18)
        .frame(width: 620, height: 380)
    }

    private var lesson: some View {
        VStack(spacing: 7) {
            Text(presentation.step.heading)
                .font(.system(size: 18, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            OnboardingKeyboardView(step: presentation.step, pressed: presentation.pressed)
                .frame(height: 132)

            Label {
                Text(presentation.saveFailed
                     ? String(localized: "Couldn’t save the practice map. Press ⌘S to try again.")
                     : presentation.step.instruction)
                    .multilineTextAlignment(.center)
            } icon: {
                Image(systemName: "hand.point.up.left")
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(minHeight: 34)
        }
    }
}

private struct OnboardingCanvas: NSViewRepresentable {
    let canvas: MindrrCanvasView
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> MindrrCanvasView { canvas }

    func updateNSView(_ canvas: MindrrCanvasView, context: Context) {
        var sheet = canvas.sheet
        sheet.theme = colorScheme == .dark ? .dark : .light
        canvas.update(sheet: sheet)
    }
}
