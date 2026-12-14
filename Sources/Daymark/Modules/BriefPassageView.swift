import AppKit
import SwiftUI
import DaymarkCore

/// Read the range directly from AppKit. No pasteboard round trip or search
/// for the selected words, which may occur more than once in this draft.
struct BriefPassageView: NSViewRepresentable {
    let text: String
    let highlights: [NSRange]
    let current: NSRange?
    @Binding var selection: NSRange?
    var focus: UUID?

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var state: Binding<NSRange?>
        var highlights = [NSRange]()
        var current: NSRange?
        var updating = false
        var focus: UUID?
        init(state: Binding<NSRange?>) { self.state = state }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !updating else { return }
            let range = view.selectedRange()
            // Treat a discontiguous selection as ineligible. AppKit's first
            // range alone would silently ignore the rest of the selection.
            state.wrappedValue = view.selectedRanges.count == 1 && range.length > 0 ? range : nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(state: $selection) }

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
        let view = NSTextView(frame: .zero, textContainer: container)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 10, height: 12)
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.setAccessibilityLabel("Current draft")
        view.setAccessibilityIdentifier("briefReview.passage")
        view.setAccessibilityHelp("Select a passage with Shift and the arrow keys, then press Command Return to link it.")
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, let layout = view.layoutManager else { return }
        let coordinator = context.coordinator
        coordinator.state = $selection
        coordinator.updating = true
        defer { coordinator.updating = false }
        let changed = !view.string.utf8.elementsEqual(text.utf8)
        if changed {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 5
            style.paragraphSpacing = 5
            let system = NSFont.systemFont(ofSize: 16)
            let descriptor = system.fontDescriptor.withDesign(.serif) ?? system.fontDescriptor
            let font = NSFont(descriptor: descriptor, size: 16) ?? system
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style
            ]))
        }
        if changed || coordinator.highlights != highlights || coordinator.current != current {
            let bounds = NSRange(text.startIndex..., in: text)
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: bounds)
            layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: bounds)
            for range in highlights where Range(range, in: text) != nil {
                layout.addTemporaryAttribute(.backgroundColor, value: NSColor(Color.tide).withAlphaComponent(0.12),
                                             forCharacterRange: range)
            }
            if let current, Range(current, in: text) != nil {
                layout.addTemporaryAttributes([.backgroundColor: NSColor(Color.writingInk).withAlphaComponent(0.15),
                                               .underlineStyle: NSUnderlineStyle.single.rawValue],
                                              forCharacterRange: current)
            }
            coordinator.highlights = highlights
            coordinator.current = current
        }
        if let focus, focus != coordinator.focus {
            coordinator.focus = focus
            _ = view.window?.makeFirstResponder(view)
            view.scrollRangeToVisible(view.selectedRange())
        }
        if let selection, Range(selection, in: text) != nil, selection != view.selectedRange() {
            view.setSelectedRange(selection)
            DispatchQueue.main.async { [weak view] in
                guard let view, view.selectedRange() == selection else { return }
                view.scrollRangeToVisible(selection)
            }
        }
    }
}
