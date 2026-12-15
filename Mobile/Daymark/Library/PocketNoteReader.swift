import SwiftUI

/// Render the shared, bounded Markdown model. Only links validated by the
/// parser or resolved locally from written titles become interactive.
struct PocketNoteReader: View {
    let note: Note
    let catalog: PocketCatalog?
    @Binding var destination: UUID?
    @State private var document: ReadingDocument?

    var body: some View {
        Group {
            if let document {
                if document.requiresSource {
                    PocketNoteSource(bodyText: note.body)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(document.blocks.indices, id: \.self) { index in
                            block(document.blocks[index], in: document)
                        }
                    }
                    .lineSpacing(3).padding(.vertical, 6).textSelection(.enabled)
                    .environment(\.openURL, OpenURLAction { url in
                        if case let .record(.note, target) = try? DaymarkLink(url: url),
                           catalog?.index.note(target) != nil {
                            destination = target
                            return .handled
                        }
                        guard LibraryDocuments.website(url.absoluteString) != nil else { return .discarded }
                        return .systemAction
                    })
                }
            } else {
                ProgressView("Opening note")
            }
        }
        .task(id: note.body) {
            document = nil
            let current = await Self.parse(note.body)
            if !Task.isCancelled { document = current }
        }
    }

    nonisolated private static func parse(_ text: String) async -> ReadingDocument {
        ReadingDocument(text: text)
    }

    private func inline(_ text: String, _ document: ReadingDocument) -> Text {
        var result = AttributedString()
        for span in document.spans(for: text) {
            var part = AttributedString(span.text)
            part.inlinePresentationIntent = span.intent
            if span.highlighted { part.backgroundColor = Color.yellow.opacity(0.28) }
            switch span.destination {
            case .website(let url):
                part.link = url
            case .note(let title):
                if let target = catalog?.index.resolve(title: title, from: note.id) {
                    part.link = URL(string: DaymarkLink.record(.note, target).address)
                }
            case .none: break
            }
            result.append(part)
        }
        return Text(result)
    }

    @ViewBuilder private func block(_ block: ReadingDocument.Block, in document: ReadingDocument) -> some View {
        switch block {
        case .paragraph(let text):
            inline(text, document)
        case let .heading(level, text):
            inline(text, document).font(level <= 2 ? .title3.weight(.semibold) : .headline)
                .accessibilityAddTraits(.isHeader)
        case let .item(marker, text, depth):
            HStack(alignment: .firstTextBaseline) {
                switch marker {
                case .list: Image(systemName: "minus").font(.caption).accessibilityHidden(true)
                case .number(let number): Text(number + ".").monospacedDigit().foregroundStyle(.secondary)
                case .check(let checked):
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .accessibilityLabel(checked ? "Checked" : "Unchecked")
                case .reference(let reference): Text(reference).foregroundStyle(.secondary)
                }
                inline(text, document)
            }
            .padding(.leading, CGFloat(min(4, max(0, depth))) * 12)
        case .quote(let text):
            inline(text, document).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 3) }
        case let .citation(number, title, website):
            Link(destination: website) {
                Label(number + " " + title, systemImage: "arrow.up.right.square").font(.subheadline)
            }.buttonStyle(.borderless)
        case let .code(language, body):
            VStack(alignment: .leading, spacing: 6) {
                if let language { Text(language).font(.caption).foregroundStyle(.secondary) }
                ScrollView(.horizontal) {
                    Text(verbatim: body).font(.system(.footnote, design: .monospaced)).fixedSize()
                }
            }
            .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
        case let .table(header, rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        ForEach(header.indices, id: \.self) { inline(header[$0], document).bold() }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { column in
                                inline(rows[row][column], document).frame(maxWidth: 210, alignment: .leading)
                            }
                        }
                    }
                }
                .font(.subheadline)
            }
        case .divider: Divider()
        }
    }
}

/// The desktop reader already splits large Markdown sources on whole
/// graphemes. Keep a single page in the iOS text layout at a time.
struct PocketNoteSource: View {
    let bodyText: String
    @State private var pages: [Substring] = []
    @State private var page = 0

    var body: some View {
        Group {
            if pages.indices.contains(page) {
                VStack(alignment: .leading, spacing: 10) {
                    if pages.count > 1 {
                        HStack {
                            Button("Previous page", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                            Spacer()
                            Text("Page \(page + 1) of \(pages.count)").monospacedDigit()
                            Spacer()
                            Button("Next page", systemImage: "chevron.right") { page += 1 }.disabled(page + 1 == pages.count)
                        }
                        .buttonStyle(.borderless).labelStyle(.iconOnly).font(.subheadline)
                    }
                    Text(verbatim: String(pages[page]))
                        .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
            } else { ProgressView("Opening Markdown") }
        }
        .task(id: bodyText) {
            let next = await Self.split(bodyText)
            guard !Task.isCancelled else { return }
            page = 0
            pages = next
        }
    }

    nonisolated private static func split(_ text: String) async -> [Substring] {
        var result = [Substring]()
        var rest = text[...]
        while !rest.isEmpty, !Task.isCancelled {
            let slice = ReadingDocument.sourcePage(rest)
            result.append(slice)
            rest = rest[slice.endIndex...]
        }
        return result
    }
}
