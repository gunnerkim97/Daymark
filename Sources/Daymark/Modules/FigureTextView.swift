import AppKit
import DaymarkCore
import SwiftUI

/// Use AppKit's live UTF-16 selection. Repeated matches never use a
/// global search, and replacing one occurrence preserves surrounding text.
struct FigureTextView: NSViewRepresentable {
    let label: String
    let identifier: String
    @Binding var text: String
    var editable = false
    var highlights = [NSRange]()
    var current: NSRange?
    var selection: Binding<NSRange?>?
    var focus: UUID?

    @MainActor final class Delegate: NSObject, NSTextViewDelegate {
        var owner: FigureTextView
        var focus: UUID?
        var replacing = false

        init(owner: FigureTextView) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard !replacing, let view = notification.object as? NSTextView, owner.editable else { return }
            owner.text = view.string
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !replacing, let view = notification.object as? NSTextView, let binding = owner.selection else { return }
            let selected = view.selectedRange()
            binding.wrappedValue = view.selectedRanges.count == 1 ? selected : nil
        }
    }

    func makeCoordinator() -> Delegate { Delegate(owner: self) }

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
        let field = NSTextView(frame: .zero, textContainer: container)
        field.minSize = .zero
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.autoresizingMask = [.width]
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.isEditable = editable
        field.isSelectable = true
        field.isRichText = false
        field.allowsUndo = editable
        field.importsGraphics = false
        field.drawsBackground = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isAutomaticTextCompletionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.isAutomaticDataDetectionEnabled = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isGrammarCheckingEnabled = false
        field.textContainerInset = NSSize(width: 7, height: 9)
        field.font = .systemFont(ofSize: 14)
        field.textColor = .labelColor
        field.delegate = context.coordinator
        scroll.documentView = field
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Delegate) {
        guard let field = scroll.documentView as? NSTextView else { return }
        field.delegate = nil
        field.undoManager?.removeAllActions(withTarget: field)
        field.allowsUndo = false
        field.string = ""
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let field = scroll.documentView as? NSTextView, let layout = field.layoutManager else { return }
        let delegate = context.coordinator
        let changed = !field.string.utf8.elementsEqual(text.utf8)
        let marks = delegate.owner.highlights != highlights || delegate.owner.current != current
        delegate.owner = self
        delegate.replacing = true
        defer { delegate.replacing = false }
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier("figures." + identifier)
        let hint = identifier == "note" ? "Command Return records your note." :
            "Enter your own text. Command Return compares both passages."
        field.setAccessibilityHelp(editable ? hint : "Select a clause with Shift and the arrow keys.")
        if changed {
            field.string = text
            field.setSelectedRange(NSRange(location: 0, length: 0))
        }
        if changed || marks {
            let bounds = NSRange(location: 0, length: field.string.utf16.count)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: bounds)
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: bounds)
            for span in highlights where Range(span, in: text) != nil {
                layout.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: span)
            }
            if let current, Range(current, in: text) != nil {
                layout.addTemporaryAttribute(.backgroundColor, value: NSColor(Color.tide).withAlphaComponent(0.17),
                                             forCharacterRange: current)
                if field.selectedRange() != selection?.wrappedValue { field.setSelectedRange(current) }
                field.scrollRangeToVisible(current)
            }
        }
        if let focus, focus != delegate.focus {
            delegate.focus = focus
            field.window?.makeFirstResponder(field)
        }
    }
}

struct FigureTextSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.background(.paper, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
    }
}
