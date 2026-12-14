import AppKit
import SwiftUI
import DaymarkCore

/// Each section owns its own undo stack. Writing undo must never replay a
/// command against a different chapter or a newly restored snapshot.
final class WritingTextView: NSTextView {
    private let edits = UndoManager()
    override var undoManager: UndoManager? { edits }
    var section = UUID()
    var selectionToken: UUID?
    var reveal: ((WritingMarker) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if let marker = marker(at: index) {
                setSelectedRange(marker.range)
                reveal?(marker)
                return
            }
        }
        super.mouseDown(with: event)
    }

    func marker(at point: Int) -> WritingMarker? {
        WritingMarker.scan(string).first { NSLocationInRange(point, $0.range) || point == NSMaxRange($0.range) }
    }

    func insertMarker(_ marker: String) {
        let end = NSMaxRange(selectedRange())
        guard end <= string.utf16.count else { return }
        breakUndoCoalescing()
        insertText(marker, replacementRange: NSRange(location: end, length: 0))
        breakUndoCoalescing()
        scrollRangeToVisible(selectedRange())
    }

    func tintMarkers() {
        guard let layoutManager, !hasMarkedText() else { return }
        let range = NSRange(location: 0, length: string.utf16.count)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        for marker in WritingMarker.scan(string) {
            let color = NSColor(marker.quotes ? Color.writingInk : Color.tide)
            layoutManager.addTemporaryAttributes([.foregroundColor: color, .backgroundColor: color.withAlphaComponent(0.11)],
                                                 forCharacterRange: marker.range)
        }
    }
}

struct WritingEditor: NSViewRepresentable {
    let session: WritingSession
    let section: ManuscriptSection
    let selection: WritingSession.Selection?

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var session: WritingSession?
        var updating = false
        init(session: WritingSession) { self.session = session }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? WritingTextView, !updating, !text.hasMarkedText() else { return }
            text.tintMarkers()
            session?.edit(text.string, section: text.section)
        }
        func textDidEndEditing(_ notification: Notification) {
            guard let text = notification.object as? WritingTextView, !updating, let session, session.editor === text,
                  session.sectionID == text.section else { return }
            if !text.string.utf8.elementsEqual((session.section?.body ?? "").utf8) {
                session.edit(text.string, section: text.section)
            }
            session.flush()
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let text = notification.object as? WritingTextView, !updating else { return }
            session?.lastCursor[text.section] = NSMaxRange(text.selectedRange())
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            guard let replacementString, !updating, let session else { return true }
            let length = textView.string.utf16.count - affectedCharRange.length + replacementString.utf16.count
            if length > ManuscriptDraft.sectionLimit || replacementString.contains("\0") {
                session.model.toast("Use up to 120,000 UTF-16 units per section and remove null characters.")
                return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let container = NSTextContainer(containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        let layout = NSLayoutManager()
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        let view = WritingTextView(frame: .zero, textContainer: container)
        view.section = section.id
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 0, height: 6)
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.usesFindBar = true
        let system = NSFont.systemFont(ofSize: 17)
        let descriptor = system.fontDescriptor.withDesign(.serif) ?? system.fontDescriptor
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 6
        let font = NSFont(descriptor: descriptor, size: 17) ?? system
        view.defaultParagraphStyle = style
        view.font = font
        view.textColor = .labelColor
        view.typingAttributes = [.font: font, .paragraphStyle: style, .foregroundColor: NSColor.labelColor]
        view.setAccessibilityLabel("Draft of " + section.title)
        view.setAccessibilityIdentifier("writing.editor")
        view.setAccessibilityHelp("Command-click a marker or use Option-Command-G to inspect the passage.")
        view.reveal = { [weak session] marker in session?.reveal(marker) }
        scroll.documentView = view
        session.editor = view
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? WritingTextView, !view.hasMarkedText() else { return }
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        session.editor = view
        if !view.string.utf8.elementsEqual(section.body.utf8) {
            view.string = section.body
            view.undoManager?.removeAllActions()
            view.tintMarkers()
            let position = min(view.string.utf16.count, session.lastCursor[section.id] ?? 0)
            let range = NSRange(location: position, length: 0)
            if Range(range, in: view.string) != nil { view.setSelectedRange(range) }
        }
        if let selection, selection.section == section.id, view.selectionToken != selection.id,
           Range(selection.range, in: view.string) != nil {
            view.selectionToken = selection.id
            view.setSelectedRange(selection.range)
            DispatchQueue.main.async { [weak view] in
                view?.scrollRangeToVisible(selection.range)
            }
        }
    }
}
