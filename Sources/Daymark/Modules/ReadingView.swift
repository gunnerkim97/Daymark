import AppKit
import SwiftUI
import DaymarkCore

/// Insert inside the page's existing vertical scroll view. Passing the Library
/// callbacks enables local [[title]] navigation only for resolved references.
struct ReadingView: View {
    let text: String
    var resolve: (String) -> UUID? = { _ in nil }
    var select: (UUID) -> Void = { _ in }

    var body: some View {
        ReadingBody(text: text, resolve: resolve, select: select).id(text)
    }
}

private struct ReadingBody: View {
    let text: String
    let resolve: (String) -> UUID?
    let select: (UUID) -> Void
    @State private var document: ReadingDocument?
    @State private var showSource = false
    @State private var site: ReadingSite?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let document {
                if showSource || document.requiresSource {
                    if document.requiresSource {
                        Label("Large document shown as plain text", systemImage: "doc.plaintext")
                            .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    } else { sourceToggle }
                    ReadingSource(text: text)
                } else {
                    let inline = ReadingLabels(document: document, resolve: resolve, select: select, visit: { site = ReadingSite(url: $0) })
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(document.blocks.indices, id: \.self) { index in
                            let block = document.blocks[index]
                            element(block, labels: inline)
                                .padding(.top, gap(block, after: index > 0 ? document.blocks[index - 1] : nil))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if hasFormatting(document) { sourceToggle }
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Formatting text")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            let input = text
            let job = Task.detached(priority: .userInitiated) { ReadingDocument(text: input) }
            let parsed = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            if !Task.isCancelled { document = parsed }
        }
        .sheet(item: $site) { ReadingLinkReview(site: $0) }
    }

    private func hasFormatting(_ document: ReadingDocument) -> Bool {
        guard document.blocks.count == 1, case .paragraph(let body) = document.blocks.first, body == text else { return true }
        let spans = document.spans(for: body)
        return spans.count != 1 || spans[0].text != text || spans[0].destination != nil || !spans[0].intent.isEmpty
    }

    private var sourceToggle: some View {
        Button(showSource ? "Show formatted text" : "Show source", systemImage: showSource ? "text.alignleft" : "chevron.left.forwardslash.chevron.right") {
            showSource.toggle()
        }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).buttonStyle(.plain)
        .frame(minHeight: 24)
    }

    private func gap(_ block: ReadingDocument.Block, after previous: ReadingDocument.Block?) -> CGFloat {
        guard let previous else { return 0 }
        if case .heading = block { return 19 }
        if case .heading = previous { return 9 }
        if case .item = block, case .item = previous { return 7 }
        return 13
    }

    @ViewBuilder private func element(_ block: ReadingDocument.Block, labels: ReadingLabels) -> some View {
        switch block {
        case .paragraph(let text):
            labels.label(text).font(.system(size: 14)).lineSpacing(4)
        case .heading(let level, let text):
            labels.label(text).font(.system(size: level == 1 ? 19 : level == 2 ? 16 : 14, weight: .semibold))
                .tracking(level <= 2 ? -0.3 : 0).accessibilityAddTraits(.isHeader)
        case .item(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                ReadingMarker(marker: marker)
                labels.label(text).font(.system(size: 14)).lineSpacing(3)
            }.padding(.leading, CGFloat(depth * 15))
        case .citation(let number, let title, let url):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                ReadingMarker(marker: .reference(number))
                VStack(alignment: .leading, spacing: 4) {
                    labels.label(title).font(.system(size: 14)).lineSpacing(3)
                    Button { site = ReadingSite(url: url) } label: {
                        Label(url.host ?? url.absoluteString, systemImage: "arrow.up.right")
                            .font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.plain).foregroundStyle(.brand).help(url.absoluteString)
                }
            }
        case .quote(let text):
            labels.label(text).font(.system(size: 14)).lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(.amber.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
                .overlay(alignment: .leading) { Capsule().fill(.amber.opacity(0.75)).frame(width: 3).padding(.vertical, 5) }
                .accessibilityHint("Quotation")
        case .code(let language, let body):
            ReadingCode(language: language, code: body)
        case .table(let header, let rows):
            ReadingTable(labels: labels, header: header, rows: rows)
        case .divider:
            Divider()
        }
    }
}

private struct ReadingMarker: View {
    let marker: ReadingDocument.Marker
    var body: some View {
        switch marker {
        case .number(let number):
            Text(verbatim: number).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.brand).padding(.horizontal, 4).frame(minWidth: 21, minHeight: 21)
                .background(.brand.opacity(0.10), in: Capsule()).fixedSize()
        case .list:
            Image(systemName: "minus").font(.system(size: 11, weight: .semibold)).frame(width: 20)
                .foregroundStyle(.mutedInk).accessibilityHidden(true)
        case .check(let done):
            Image(systemName: done ? "checkmark.square.fill" : "square").font(.system(size: 15))
                .foregroundStyle(done ? Color.good : .mutedInk).frame(width: 20)
                .accessibilityLabel(done ? "Checked" : "Unchecked")
        case .reference(let citation):
            InfoTag(citation, color: .tide, dense: true).fixedSize().accessibilityLabel("Reference \(citation)")
        }
    }
}

/// Each text control handles only its own synthetic link IDs. Arbitrary schemes
/// from Markdown are never handed to the operating system by the text view.
struct ReadingLabels {
    let document: ReadingDocument
    let resolve: (String) -> UUID?
    let select: (UUID) -> Void
    let visit: (URL) -> Void

    func label(_ value: String) -> some View {
        var formatted = AttributedString()
        var actions: [URL: () -> Void] = [:]
        for span in document.spans(for: value) {
            var part = AttributedString(span.text)
            var action: (() -> Void)?
            switch span.destination {
            case .note(let title):
                if let id = resolve(title) {
                    part = AttributedString(title)
                    action = { select(id) }
                }
            case .website(let url):
                action = { visit(url) }
            case nil: break
            }
            if let action, let local = URL(string: "daymark-reading://entry/\(actions.count)") {
                actions[local] = action
                part.link = local
            }
            part.inlinePresentationIntent = span.intent
            if span.highlighted { part.backgroundColor = Color.amber.opacity(0.21) }
            if span.intent.contains(.code) {
                part.foregroundColor = .iris
                part.backgroundColor = Color.iris.opacity(0.08)
            }
            formatted.append(part)
        }
        let permitted = actions
        return Text(formatted).foregroundStyle(.ink).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                guard let action = permitted[url] else { return .discarded }
                action()
                return .handled
            })
    }
}

private struct ReadingSite: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ReadingLinkReview: View {
    @Environment(\.dismiss) private var dismiss
    let site: ReadingSite
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open this website?").font(.title2.weight(.semibold))
            HStack(spacing: 8) {
                let secure = site.url.scheme?.lowercased() == "https"
                InfoTag(secure ? "HTTPS" : "HTTP", symbol: "globe", color: secure ? .tide : .amber)
                Text(verbatim: site.url.host ?? "").font(.headline).textSelection(.enabled).lineLimit(2)
            }
            ScrollView {
                Text(verbatim: site.url.absoluteString).font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 112).padding(12).background(.paper, in: RoundedRectangle(cornerRadius: 9))
            if failed { Text("The browser couldn’t open this address.").foregroundStyle(.coral) }
            HStack {
                ReadingCopyButton(title: "Copy address", value: site.url.absoluteString)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open in browser", systemImage: "arrow.up.right") {
                    guard let url = LibraryDocuments.website(site.url.absoluteString), NSWorkspace.shared.open(url) else {
                        failed = true
                        return
                    }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 438, height: 300)
    }
}
