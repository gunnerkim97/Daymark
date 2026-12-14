import SwiftUI
import DaymarkCore

struct ResearchReader: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let questionID: UUID
    let source: Note
    let isSource: Bool
    @State private var selected = NSRange(location: 0, length: 0)
    @State private var comment = ""
    @State private var issue: String?
    @State private var message: String?
    @State private var discard = false
    @State private var rehearsal: RehearsalDraft?

    private var question: ResearchQuestion? { model.item(ResearchQuestion.self, id: questionID) }
    private var highlights: [ResearchHighlight] { question?.highlights.filter { $0.sourceID == source.id } ?? [] }
    private var quote: String {
        guard let range = Range(selected, in: source.body) else { return "" }
        return source.body[range].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                InfoTag(source.origin, symbol: source.sourceURL == nil ? "doc.text" : "globe", color: .tide)
                if let url = LibraryDocuments.website(source.sourceURL) {
                    Link(destination: url) { Label(url.host ?? "Website", systemImage: "arrow.up.right") }
                        .lineLimit(1).help(url.absoluteString)
                }
                Spacer()
                if isSource, let question {
                    let read = question.reviewedIDs.contains(source.id)
                    Button(read ? "Mark unread" : "Mark read", systemImage: read ? "checkmark.circle.fill" : "circle") {
                        do {
                            try ResearchService(database: model.db).review(source.id, in: question, reviewed: !read)
                            issue = nil
                            model.reload()
                        } catch { issue = error.localizedDescription }
                    }
                }
            }
            Text(source.title).font(.system(size: 19, weight: .semibold)).lineLimit(2)
            ListeningSourceLink(note: source) { dismiss() }
            ResearchText(text: source.body, highlights: highlights, selected: $selected)
                .frame(height: isSource ? 248 : 331).padding(9)
                .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            if isSource {
                HStack {
                    Text(quote.isEmpty ? "Select a passage to highlight it." : "\(quote.count.formatted()) of 1,200 characters")
                        .foregroundStyle(quote.count > 1200 ? Color.coral : .mutedInk)
                    Spacer()
                    Text("\(highlights.count) saved").foregroundStyle(.mutedInk)
                }.font(.system(size: 12))
                HStack(spacing: 10) {
                    TextField("Why does this matter? (optional)", text: $comment).textFieldStyle(.roundedBorder)
                    if model.enabled(.rehearsal) {
                        Button("Study card…", systemImage: ModuleID.rehearsal.symbol) {
                            do { rehearsal = RehearsalDraft(passage: try RehearsalPassage(source, range: selected)) }
                            catch { issue = error.localizedDescription }
                        }.disabled(quote.isEmpty || quote.count > 1200)
                    }
                    Button("Highlight", systemImage: "highlighter", action: save)
                        .disabled(quote.isEmpty || quote.count > 1200 || question == nil)
                        .keyboardShortcut("h", modifiers: [.command,.shift])
                }
            }
            HStack {
                if let issue { Text(issue).foregroundStyle(.coral).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                else if let message { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.good) }
                Spacer()
                Button("Done") {
                    if comment.isEmpty { dismiss() } else { discard = true }
                }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 552)
            .sheet(item: $rehearsal) { RehearsalEditor($0) }
            .onChange(of: selected) { message = nil }
            .confirmationDialog("Discard your unsaved comment?", isPresented: $discard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep reading", role: .cancel) {}
            }
    }

    private func save() {
        guard let question else { return }
        do {
            try ResearchService(database: model.db).highlight(source, in: question, range: selected, comment: comment)
            model.reload()
            issue = nil
            comment = ""
            message = "Highlight saved"
        } catch { issue = error.localizedDescription }
    }
}

/// macOS 14's SwiftUI Text has no selection binding. Use a read-only native text
/// view so the quoted range is exact, including composed characters and emoji.
struct ResearchText: NSViewRepresentable {
    let text: String
    let highlights: [ResearchHighlight]
    @Binding var selected: NSRange
    var focus: NSRange? = nil
    @Environment(\.colorScheme) private var scheme

    final class Coordinator: NSObject, NSTextViewDelegate {
        var selection: Binding<NSRange>
        var previous: [UUID]?
        var scheme: ColorScheme?
        var drawing = false
        init(selection: Binding<NSRange>) { self.selection = selection }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let text = notification.object as? NSTextView, !drawing else { return }
            let range = text.selectedRange()
            if range != selection.wrappedValue { selection.wrappedValue = range }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selected) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.usesFindBar = true
        view.isAutomaticLinkDetectionEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 5)
        view.setAccessibilityLabel("Source text")
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        let ids = highlights.map(\.id)
        let redraw = coordinator.previous != ids || coordinator.scheme != scheme
        guard redraw || view.selectedRange() != selected else { return }
        coordinator.drawing = true
        defer { coordinator.drawing = false }
        if !redraw {
            if selected.location != NSNotFound, Range(selected, in: text) != nil {
                view.setSelectedRange(selected)
                view.scrollRangeToVisible(selected)
            }
            return
        }
        coordinator.previous = ids
        coordinator.scheme = scheme
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let body = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ])
        for mark in highlights {
            let start = min(body.length, max(0, mark.location))
            let range = (text as NSString).range(of: mark.quote, options: .literal,
                                                  range: NSRange(location: start, length: body.length - start))
            guard range.location != NSNotFound, range.location - start < 80 else { continue }
            body.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(scheme == .dark ? 0.26 : 0.36), range: range)
        }
        if let focus, Range(focus, in: text) != nil {
            body.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(scheme == .dark ? 0.26 : 0.36), range: focus)
        }
        let visible = scroll.contentView.bounds.origin
        view.textStorage?.setAttributedString(body)
        if selected.location != NSNotFound && NSMaxRange(selected) <= body.length { view.setSelectedRange(selected) }
        let target = focus ?? selected
        if target.length > 0, Range(target, in: text) != nil {
            DispatchQueue.main.async { [weak view] in view?.scrollRangeToVisible(target) }
        } else { scroll.contentView.scroll(to: visible) }
    }
}
