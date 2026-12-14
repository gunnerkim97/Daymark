import SwiftUI
import DaymarkCore

/// Native editing and precise text selection down to macOS 14. This field
/// opts out of text checking, replacements and system writing assistance.
/// Its undo stack belongs to this field alone and is cleared on teardown.
struct PrivateDraftEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    var editable = true
    var masks: [NSRange] = []
    var selection: Binding<NSRange>?
    var focus = false

    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: PrivateDraftEditor
        var drawing = false
        var drawnMasks: [NSRange] = []
        let history = UndoManager()
        init(_ owner: PrivateDraftEditor) { self.owner = owner }

        func undoManager(for view: NSTextView) -> UndoManager? { history }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, owner.editable, !drawing else { return }
            if !owner.text.utf8.elementsEqual(editor.string.utf8) { owner.text = editor.string }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !drawing, let editor = notification.object as? NSTextView, let selection = owner.selection else { return }
            let range = editor.selectedRanges.count == 1 ? editor.selectedRange() : NSRange(location: 0, length: 0)
            if selection.wrappedValue != range { selection.wrappedValue = range }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.drawsBackground = false
        editor.isEditable = editable
        editor.isSelectable = true
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = editable
        editor.usesFindBar = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.inlinePredictionType = .no
        if #available(macOS 15.0, *) { editor.writingToolsBehavior = .none }
        editor.setAccessibilityLabel(label)
        editor.textContainerInset = NSSize(width: 1, height: 5)
        editor.font = .systemFont(ofSize: 15)
        editor.textColor = NSColor(Color.ink)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        editor.defaultParagraphStyle = paragraph
        editor.delegate = context.coordinator
        if focus {
            DispatchQueue.main.async { [weak editor] in
                guard let editor, let window = editor.window, window.attachedSheet == nil else { return }
                window.makeFirstResponder(editor)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.owner = self
        coordinator.drawing = true
        defer { coordinator.drawing = false }
        if !editor.string.utf8.elementsEqual(text.utf8), !editor.hasMarkedText() {
            editor.string = text
            coordinator.history.removeAllActions()
            coordinator.drawnMasks = []
        }
        if !editable, coordinator.drawnMasks != masks {
            let storage = editor.textStorage
            let full = NSRange(location: 0, length: text.utf16.count)
            storage?.beginEditing()
            storage?.removeAttribute(.backgroundColor, range: full)
            storage?.addAttribute(.foregroundColor, value: NSColor(Color.ink), range: full)
            for range in masks where NSMaxRange(range) <= full.length {
                storage?.addAttributes([.backgroundColor: NSColor(Color.tide.opacity(0.17)),
                                        .foregroundColor: NSColor(Color.tide)], range: range)
            }
            storage?.endEditing()
            coordinator.drawnMasks = masks
        }
        if let requested = selection?.wrappedValue, requested != editor.selectedRange(), requested.location >= 0,
           requested.location <= text.utf16.count, requested.length <= text.utf16.count - requested.location {
            editor.setSelectedRange(requested)
            editor.scrollRangeToVisible(requested)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        if let editor = scroll.documentView as? NSTextView {
            editor.delegate = nil
            editor.allowsUndo = false
            editor.string = ""
        }
        coordinator.history.removeAllActions()
    }
}
