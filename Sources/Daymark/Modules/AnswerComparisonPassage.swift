import AppKit
import SwiftUI
import DaymarkCore

struct AnswerPassageEditor: View {
    @Environment(\.dismiss) private var dismiss
    let answer: AnswerComparison.Answer
    let apply: (AnswerComparison.Selection) -> Void
    @State private var selected: NSRange
    @State private var resetID = UUID()

    init(answer: AnswerComparison.Answer, apply: @escaping (AnswerComparison.Selection) -> Void) {
        self.answer = answer
        self.apply = apply
        let text = answer.run.output
        let start = text.index(text.startIndex, offsetBy: answer.reference.start)
        let end = text.index(start, offsetBy: answer.reference.count)
        _selected = State(initialValue: NSRange(start..<end, in: text))
    }

    private var passage: AnswerComparison.Selection? {
        let text = answer.run.output
        guard let range = Range(selected, in: text) else { return nil }
        let count = text[range].count
        guard (1...AnswerComparison.passageLimit).contains(count),
              !text[range].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        return .init(answer.id, start: offset, count: count)
    }

    var body: some View {
        let text = answer.run.output
        let range = Range(selected, in: text)
        let count = range.map { text[$0].count } ?? 0
        let limit = AnswerComparison.passageLimit
        let valid = passage != nil
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                AnswerLetter(label: answer.reference.label)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Choose passage").font(.title2.bold())
                    Text(answer.run.teamMemberName ?? answer.run.agent).lineLimit(1).foregroundStyle(.mutedInk)
                }
                Spacer()
                InfoTag("\(count.formatted()) / \(limit.formatted())", color: valid ? .tide : .coral)
                    .monospacedDigit().accessibilityLabel("\(count) of \(limit) characters")
            }
            Text("Drag across the text or hold Shift and use the arrow keys. Only your selection will appear in the comparison.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            PassageText(text: text, selected: $selected).id(resetID).frame(height: 262).panel(padding: 10)
            HStack(spacing: 8) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(text.count > limit ? "First \(limit.formatted())" : "Full answer") {
                    selected = NSRange(location: 0, length: text.prefix(limit).utf16.count)
                    resetID = UUID()
                }
                Button("Use passage") {
                    // A registered keyboard shortcut can outlive its original
                    // render pass. Resolve the live range again on commit.
                    guard let passage else { return }
                    apply(passage)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(22).frame(width: 530)
    }
}

/// A native read-only field allows precise selection and Shift-arrow editing
/// on macOS 14. Disjoint or incomplete Unicode ranges cannot enter a request.
private struct PassageText: NSViewRepresentable {
    let text: String
    @Binding var selected: NSRange

    final class Coordinator: NSObject, NSTextViewDelegate {
        let selection: Binding<NSRange>
        init(_ selection: Binding<NSRange>) { self.selection = selection }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let range = view.selectedRanges.count == 1 ? view.selectedRange() : NSRange(location: 0, length: 0)
            if selection.wrappedValue != range { selection.wrappedValue = range }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($selected) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.drawsBackground = false
        view.isEditable = false
        view.isRichText = false
        view.isSelectable = true
        view.isAutomaticLinkDetectionEnabled = false
        view.usesFindBar = true
        view.textContainerInset = NSSize(width: 5, height: 5)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: style
        ]))
        view.setAccessibilityLabel("Select text from the original answer")
        view.setSelectedRange(selected)
        view.delegate = context.coordinator
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.scrollRangeToVisible(NSRange(location: view.selectedRange().location, length: 0))
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
