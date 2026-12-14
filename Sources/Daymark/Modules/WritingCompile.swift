import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct WritingReader: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let book: Manuscript

    var body: some View {
        let proof = room.proof(of: book)
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 21) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: book.draft.title).font(.system(size: 28, weight: .semibold, design: .serif))
                    Spacer()
                    InfoTag(room.wordLabel(book.draft), color: .writingInk)
                }
                if !proof.issues.isEmpty {
                    Button { room.show(.compile) } label: {
                        Label("Check unresolved markers before compiling", systemImage: "exclamationmark.triangle")
                    }.foregroundStyle(.amber)
                }
                ForEach(book.draft.sections) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Divider()
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Text(verbatim: section.title).font(.system(size: 20, weight: .semibold, design: .serif))
                            Spacer()
                            if section.finished { InfoTag("Ready", symbol: "checkmark", color: .good, dense: true) }
                            Button("Edit", systemImage: "pencil") { room.select(section.id) }
                                .controlSize(.small).accessibilityLabel("Edit " + section.title)
                        }
                        if section.body.isEmpty {
                            Text("Empty section").foregroundStyle(.mutedInk)
                        } else {
                            Text(verbatim: proof.readingText[section.id] ?? section.body)
                                .font(.system(size: 17, design: .serif)).lineSpacing(5).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !proof.references.isEmpty {
                    Divider()
                    Text("Bibliography").font(.system(size: 20, weight: .semibold, design: .serif))
                    ForEach(proof.references) { reference in
                        let anchor = reference.source.passage
                        HStack {
                            Text("[\(reference.number)]").monospacedDigit().foregroundStyle(.writingInk)
                            Text(verbatim: anchor.title)
                            Spacer()
                            InfoTag(anchor.position, color: .tide)
                            if model.enabled(.library) {
                                IconButton("Inspect passage", "arrow.up.right") { room.showSource(reference.id) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 730, alignment: .leading).frame(maxWidth: .infinity)
            .panel(padding: 24)
        }
    }
}

struct WritingCompile: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let book: Manuscript
    let width: CGFloat
    @State private var bibliography = false
    @State private var includeURLs = false
    @State private var reviewed: WritingProof?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let proof = reviewed ?? room.proof(of: book)
            if !proof.issues.isEmpty {
                issues(proof)
            } else {
                HStack(spacing: 10) {
                    Text("Compile").font(.title3.bold())
                    Spacer()
                    Picker("Preview", selection: $bibliography) {
                        Text("Markdown").tag(false)
                        Text("Sources (\(proof.references.count))").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 226)
                    Button("Save as…", systemImage: "arrow.down.doc") { export(proof) }
                        .buttonStyle(.borderedProminent).fixedSize()
                        .disabled(bibliography || proof.markdown == nil)
                        .help(bibliography ? "Check the Markdown first" : "Choose where to save the reviewed Markdown")
                }
                HStack(spacing: 9) {
                    let quotes = proof.references.reduce(0) { $0 + $1.quotations }
                    InfoTag(book.draft.sections.count == 1 ? "1 section" : "\(book.draft.sections.count) sections", symbol: "list.number", color: .writingInk, dense: true)
                    Button { bibliography = true } label: {
                        InfoTag(quotes == 1 ? "1 quotation" : "\(quotes) quotations", symbol: "text.quote", color: .tide, dense: true)
                    }.buttonStyle(.plain).help("See exactly which quotations travel")
                    Spacer()
                    Toggle("Include source URLs", isOn: $includeURLs)
                        .toggleStyle(.checkbox).font(.callout).disabled(proof.references.isEmpty)
                        .help("Adds full saved web addresses, including any query parameters")
                }
                if bibliography {
                    sources(proof)
                } else if let markdown = proof.markdown {
                    ScrollView {
                        Text(verbatim: markdown).font(.system(size: 13, design: .monospaced))
                            .lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(13)
                    }.background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("Exact Markdown file").id(includeURLs)
                }
                Text(includeURLs
                     ? "Check full addresses for private query parameters. Your typed text and linked quotes also travel."
                     : "Includes your text and linked quotations. Unused passages, versions and review requests stay local.")
                    .font(.callout).foregroundStyle(includeURLs ? Color.amber : .mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: width < 700 ? 14 : 19)
            .onChange(of: includeURLs, initial: true) { _, _ in refresh() }
    }

    private func refresh() {
        reviewed = WritingProof(book, notes: model.enabled(.library) ? model.items(Note.self) : nil, includeURLs: includeURLs)
    }

    @ViewBuilder
    private func issues(_ proof: WritingProof) -> some View {
        HStack {
            Label("Check citations", systemImage: "exclamationmark.triangle").font(.title3.bold())
            Spacer()
            Button("Check again", systemImage: "arrow.clockwise") { model.reload(); refresh() }
        }
        Text("Resolve these markers to preview and save the manuscript.")
            .foregroundStyle(.mutedInk)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(proof.issues) { issue in
                    VStack(alignment: .leading, spacing: 10) {
                        if let section = book.draft.section(issue.sectionID) {
                            Text(verbatim: section.title).font(.headline).lineLimit(2)
                        }
                        if let id = issue.sourceID, let source = book.draft.sources.first(where: { $0.id == id }) {
                            TagFlow(gap: 8) {
                                InfoTag(issue.message, symbol: "exclamationmark.triangle", color: .coral)
                                Text(verbatim: source.passage.title).lineLimit(2).help(source.passage.title)
                            }
                        } else {
                            Text(verbatim: issue.message).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack {
                            Button("Edit marker", systemImage: "pencil") {
                                room.select(issue.sectionID, range: issue.range)
                            }
                            if let source = issue.sourceID {
                                if model.enabled(.library) {
                                    Button("Inspect source", systemImage: "text.quote") { room.showSource(source) }
                                } else {
                                    Button("Open Settings") { model.go(.settings, section: .modules) }
                                }
                            }
                        }
                    }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.wash, in: RoundedRectangle(cornerRadius: 11))
                }
            }
        }
    }

    @ViewBuilder
    private func sources(_ proof: WritingProof) -> some View {
        if proof.references.isEmpty {
            EmptyPanel("No linked sources", symbol: "text.quote",
                       message: "Only sources cited in the manuscript appear in its bibliography.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(proof.references) { reference in
                        let passage = reference.source.passage
                        VStack(alignment: .leading, spacing: 8) {
                            Text("[\(reference.number)]  \(passage.title)").font(.headline)
                            TagFlow(gap: 6) {
                                InfoTag(passage.position, color: .writingInk)
                                InfoTag(reference.uses == 1 ? "1 reference" : "\(reference.uses) references", color: .brand)
                                InfoTag(reference.quotations == 0 ? "No passage text" : reference.quotations == 1 ? "1 quotation" : "\(reference.quotations) quotations",
                                        symbol: "text.quote", color: .tide)
                            }
                            if reference.quotations > 0 {
                                Text(verbatim: passage.quote).font(.system(size: 15, design: .serif)).lineSpacing(4).textSelection(.enabled)
                            }
                            if let url = reference.url {
                                Text(verbatim: url).font(.caption).foregroundStyle(.mutedInk).textSelection(.enabled)
                            }
                            Divider()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func export(_ proof: WritingProof) {
        guard !model.isPreview, !bibliography, proof.markdown != nil else { return }
        let panel = NSSavePanel()
        panel.title = "Save manuscript"
        let name = book.draft.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = String(name.prefix(72)) + ".md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard url.pathExtension.lowercased() == "md" else { throw DaymarkError("Choose a Markdown file ending in .md.") }
            let bytes = try room.service.checkedMarkdown(proof)
            try bytes.write(to: url, options: .atomic)
            model.toast("Saved “\(url.lastPathComponent)”")
        } catch { model.report(error) }
    }
}
