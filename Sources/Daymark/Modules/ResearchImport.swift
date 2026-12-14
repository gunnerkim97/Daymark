import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import DaymarkCore

private enum ResearchImportMode: String, CaseIterable, Identifiable {
    case library = "Library", paste = "Text", article = "Web", pdf = "PDF", papers = "Papers"
    var id: String { rawValue }
}

struct ResearchImport: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let question: ResearchQuestion
    @State private var mode: ResearchImportMode = .library
    @State private var search = ""
    @State private var picked = Set<UUID>()
    @State private var title = ""
    @State private var text = ""
    @State private var source = ""
    @State private var address = ""
    @State private var keywords = ""
    @State private var papers: [ResearchPaper]?
    @State private var pdf: ResearchPDF?
    @State private var first = "1"
    @State private var last = ""
    @State private var preview: Note?
    @State private var problem: String?
    @State private var discard = false
    @State private var job: Task<Void, Never>?
    private var choices: [ResearchImportMode] { ResearchImportMode.allCases.filter { $0 != .library || model.enabled(.library) } }
    private var canSave: Bool {
        if job != nil { return false }
        if preview != nil { return true }
        if mode == .library { return !picked.isEmpty }
        if mode == .paste { return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !text.isEmpty }
        return false
    }
    private var notes: [Note] {
        let used = Set(question.sourceIDs)
        return model.items(Note.self).filter { note in
            !used.contains(note.id) && note.id != question.synthesisID &&
                (search.isEmpty || note.title.localizedStandardContains(search) || note.tags.contains { $0.localizedStandardContains(search) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a source").font(.title2.bold())
            Text(question.title).foregroundStyle(.mutedInk).lineLimit(1)
            Picker("Source", selection: $mode) {
                ForEach(choices) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().disabled(job != nil)
            Group {
                if let preview {
                    previewView(preview)
                } else {
                    switch mode {
                    case .library: local
                    case .paste: paste
                    case .article: article
                    case .pdf: document
                    case .papers: catalog
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 250, maxHeight: 250, alignment: .topLeading)
            HStack(alignment: .center, spacing: 8) {
                if let problem {
                    Text(problem).font(.system(size: 12)).foregroundStyle(.coral).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                } else if job != nil {
                    ProgressView().controlSize(.small)
                    Text("Reading source…").foregroundStyle(.mutedInk)
                } else {
                    Text(mode == .library ? "The original notes will stay in your Library." : "Saves a new Library note with this source.")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
            }.frame(minHeight: 20)
            HStack {
                if preview != nil {
                    Button("Back", systemImage: "chevron.left") { preview = nil; problem = nil }
                }
                Spacer()
                Button("Cancel") {
                    if !title.isEmpty || !text.isEmpty { discard = true }
                    else { job?.cancel(); dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button(mode == .library && picked.count > 1 ? "Link \(picked.count) notes" : "Add source", action: commit)
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }.padding(24).frame(width: 532)
            .onAppear { if !model.enabled(.library) || notes.isEmpty { mode = .paste } }
            .onChange(of: mode) { preview = nil; problem = nil }
            .onDisappear { job?.cancel() }
            .confirmationDialog("Discard this text?", isPresented: $discard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep writing", role: .cancel) {}
            }
    }

    private var local: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Find a note by title or tag", text: $search).textFieldStyle(.roundedBorder)
            let matches = notes
            if matches.isEmpty {
                EmptyPanel("No matching notes", symbol: "books.vertical",
                           message: "Try a different title or add a source from another tab.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(matches) { note in
                            Toggle(isOn: Binding(get: { picked.contains(note.id) }, set: { on in
                                if on { picked.insert(note.id) } else { picked.remove(note.id) }
                            })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.title).lineLimit(1).fontWeight(.medium)
                                    InfoTag(note.origin, color: .tide, dense: true)
                                }.frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
                            }
                        }
                    }.padding(4)
                }
            }
        }
    }

    private var paste: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextField("HTTPS source link (optional)", text: $source).textFieldStyle(.roundedBorder)
            Text("Source text").fontWeight(.medium)
            TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden)
                .padding(8).background(.paper, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("Source text")
        }
    }

    private var article: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Public article").font(.headline)
            TextField("https://…", text: $address).disabled(job != nil).textFieldStyle(.roundedBorder)
                .onSubmit(loadArticle)
            Text("Loads plain text from the address you enter. Sign-in pages and sites that require scripts may need a pasted excerpt.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            Button("Load preview", systemImage: "arrow.down.doc", action: loadArticle)
                .disabled(address.isEmpty || job != nil)
        }
    }

    private var document: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button("Choose PDF…", systemImage: "doc.text", action: choosePDF)
            if let pdf {
                Text(pdf.filename).fontWeight(.medium).lineLimit(2)
                HStack(spacing: 8) {
                    Text("Pages")
                    TextField("First", text: $first).frame(width: 54)
                    Text("to")
                    TextField("Last", text: $last).frame(width: 54)
                    Text("of \(pdf.count)").foregroundStyle(.mutedInk)
                }
                Button("Extract text") { extract(pdf) }
                    .disabled(Int(first) == nil || Int(last) == nil)
            }
            Text("Choose up to 80 pages from a text PDF of 32 MB or less. Only text, page numbers and the file name go into the note.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
        }.disabled(job != nil)
    }

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                TextField("Paper title, author or topic", text: $keywords).textFieldStyle(.roundedBorder).onSubmit(runSearch)
                Button("Search Crossref", action: runSearch).disabled(keywords.isEmpty)
            }.disabled(job != nil)
            Text("Sends these keywords to Crossref. Results contain citations, without full text.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let papers {
                if papers.isEmpty {
                    EmptyPanel("No papers found", symbol: "magnifyingglass", message: "Try fewer keywords or an author’s last name.")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(papers) { paper in
                                Button { preview = paper.source } label: {
                                    HStack(spacing: 9) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(paper.title).fontWeight(.medium).lineLimit(2)
                                            if !paper.authors.isEmpty {
                                                Text(paper.authors).lineLimit(1).foregroundStyle(.mutedInk).font(.system(size: 12))
                                            }
                                            HStack(spacing: 6) {
                                                if let year = paper.year { InfoTag(String(year), color: .tide, dense: true) }
                                                Text(paper.journal.isEmpty ? paper.doi : paper.journal)
                                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).lineLimit(1)
                                            }
                                        }.multilineTextAlignment(.leading)
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                                    }.frame(minHeight: 37).contentShape(Rectangle())
                                }.buttonStyle(.plain).help(paper.title)
                                Divider()
                            }
                        }.padding(.trailing, 4)
                    }
                }
            }
        }
    }

    private func previewView(_ source: Note) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(source.title).font(.headline).lineLimit(2)
            if let url = LibraryDocuments.website(source.sourceURL) {
                Link(url.absoluteString, destination: url).lineLimit(1).truncationMode(.middle)
            }
            ScrollView {
                Text(verbatim: source.body).frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).lineSpacing(3).padding(10)
            }.background(.paper, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func perform<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T, then: @escaping (T) -> Void) {
        guard job == nil else { return }
        problem = nil
        job = Task { @MainActor in
            defer { job = nil }
            do {
                let value = try await operation()
                try Task.checkCancellation()
                then(value)
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    private func loadArticle() {
        let value = address
        perform({ try await ResearchSources.fetchArticle(value) }) { preview = $0 }
    }

    private func runSearch() {
        let value = keywords
        papers = nil
        perform({ try await ResearchCatalog.shared.search(value) }) { papers = $0 }
    }

    private func choosePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform({ try await ResearchPDF.inspect(url) }) { value in
            pdf = value
            first = "1"
            last = String(min(80, value.count))
        }
    }

    private func extract(_ pdf: ResearchPDF) {
        guard let lower = Int(first), let upper = Int(last) else { return }
        perform({ try await pdf.extract(first: lower, last: upper) }) { preview = $0 }
    }

    private func commit() {
        guard canSave else { return }
        do {
            let service = ResearchService(database: model.db)
            if mode == .library {
                try service.attach(notesForSelection, to: question)
            } else if let preview {
                try service.addSource(preview, to: question)
            } else if mode == .paste {
                let source = try ResearchSources.paste(title: title, body: text, source: source)
                try service.addSource(source, to: question)
            } else { return }
            model.reload()
            dismiss()
            model.toast(mode == .library && picked.count > 1 ? "Sources linked" : "Source added")
        } catch { problem = error.localizedDescription }
    }

    private var notesForSelection: [UUID] { picked.sorted { $0.uuidString < $1.uuidString } }
}

/// The entire file stays in memory only while the import sheet is open. Text
/// extraction never invokes a browser or saves a path to the source document.
struct ResearchPDF: Sendable {
    let filename: String
    let count: Int
    private let bytes: Data

    static func inspect(_ url: URL) async throws -> ResearchPDF {
        guard url.isFileURL else { throw DaymarkError("Choose a local PDF.") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 32 * 1024 * 1024
        let bytes = try file.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw DaymarkError("Choose a PDF of 32 MB or less.") }
        guard let doc = PDFDocument(data: bytes), !doc.isLocked, doc.allowsCopying, doc.pageCount > 0 else {
            throw DaymarkError("Choose an unlocked PDF that allows text copying.")
        }
        return ResearchPDF(filename: url.lastPathComponent, count: doc.pageCount, bytes: bytes)
    }

    func extract(first: Int, last: Int) async throws -> Note {
        guard first >= 1, last >= first, last <= count, last - first < 80 else {
            throw DaymarkError("Choose 1 to 80 pages within the document.")
        }
        guard let doc = PDFDocument(data: bytes) else { throw DaymarkError("Choose the PDF again.") }
        let title = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? ""
        var pages: [(number: Int, text: String)] = []
        var bytesRead = 0
        for number in first...last {
            try Task.checkCancellation()
            let text = autoreleasepool { doc.page(at: number - 1)?.string ?? "" }
            bytesRead += text.utf8.count
            guard bytesRead <= ResearchSources.maxTextBytes else { throw DaymarkError("Choose fewer pages to fit 512 KB of text.") }
            pages.append((number, text))
        }
        return try ResearchSources.pages(title: title, filename: filename, pages: pages, pageCount: count)
    }
}
