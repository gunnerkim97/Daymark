import SwiftUI
import DaymarkCore

struct ResearchDesk: View {
    @EnvironmentObject private var model: Workspace
    let question: ResearchQuestion
    let notes: [UUID: Note]
    let edit: () -> Void
    let delete: () -> Void
    @State private var collecting = false
    @State private var writing = false
    @State private var composing = false
    @State private var removeSource: UUID?
    @State private var reading: Note?
    @State private var answerDraft = ""
    @State private var expanded = false
    private var answer: Note? { question.synthesisID.flatMap { notes[$0] } }
    private var available: [Note] { question.sourceIDs.compactMap { notes[$0] } }
    private var related: [AgentRun] {
        guard model.enabled(.agents) else { return [] }
        let included = Set(question.sourceIDs)
        return model.items(AgentRun.self).filter {
            $0.role == .researcher && !$0.noteIDs.isEmpty && !included.isDisjoint(with: $0.noteIDs)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                header
                if let answer { answerPanel(answer) }
                sources
                if !question.highlights.isEmpty { highlights }
                if !related.isEmpty { results }
            }.frame(maxWidth: 790, alignment: .leading).frame(maxWidth: .infinity).padding(20)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 0)
            .sheet(isPresented: $collecting) { ResearchImport(question: question) }
            .sheet(isPresented: $writing) { ResearchAnswer(question: question, text: answerDraft) }
            .sheet(item: $reading) { note in
                ResearchReader(questionID: question.id, source: note, isSource: question.sourceIDs.contains(note.id))
            }
            .sheet(isPresented: $composing) {
                let valid = question.taskID.flatMap { model.item(WorkItem.self, id: $0) } != nil
                AgentComposer(draft: question.request(in: notes, includeTask: valid && model.enabled(.tasks)))
            }
            .confirmationDialog("Remove this source and its highlights?",
                                isPresented: Binding(get: { removeSource != nil }, set: { if !$0 { removeSource = nil } }),
                                titleVisibility: .visible, presenting: removeSource) { id in
                Button("Remove from question", role: .destructive) {
                    model.write { try ResearchService(database: $0).detach(id, from: question) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("The original note and saved answers will stay in your Library.") }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(question.title).font(.system(size: 21, weight: .semibold)).tracking(-0.35)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Menu {
                    Button("Edit question…", systemImage: "pencil", action: edit)
                    Button("Delete question…", systemImage: "trash", role: .destructive, action: delete)
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 26,height: 26) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Question actions")
            }
            if model.enabled(.tasks), let id = question.taskID, let item = model.item(WorkItem.self, id: id) {
                Button(item.title, systemImage: "checklist") { model.editTask(item) }
                    .lineLimit(1).buttonStyle(.plain).foregroundStyle(.brand)
            }
            if !available.isEmpty {
                HStack(spacing: 8) {
                    Button(answer == nil ? "Write answer" : "New revision", systemImage: "square.and.pencil") {
                        answerDraft = answer?.body.components(separatedBy: "\n\n## Sources\n\n").first?
                            .components(separatedBy: "\n\n## Highlights\n\n").first ?? ""
                        writing = true
                    }.buttonStyle(.borderedProminent)
                    if model.enabled(.agents) && model.enabled(.library) {
                        Button("Ask an agent", systemImage: "bubble.left") { composing = true }
                            .help("Review the question and up to six sources before sending")
                    }
                }
            }
        }
    }

    private func openAnswer(_ note: Note) {
        if model.enabled(.library) { model.go(.library, id: note.id) }
        else { reading = note }
    }

    private func answerPanel(_ note: Note) -> some View {
        Button { openAnswer(note) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Saved answer", systemImage: "checkmark.circle.fill").foregroundStyle(.good).fontWeight(.medium)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                }
                Text(note.body).lineLimit(3).multilineTextAlignment(.leading).lineSpacing(2)
            }.padding(13).background(.good.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).help("Read the saved answer and its references")
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Sources").font(.system(size: 15, weight: .semibold))
                if !question.sourceIDs.isEmpty {
                    Text("\(question.reviewedCount(in: notes)) of \(question.sourceIDs.count) read")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                Spacer()
                Button("Add source", systemImage: "plus") { collecting = true }
                    .buttonStyle(.plain).foregroundStyle(.brand).fontWeight(.medium).frame(minHeight: 26)
            }
            if question.sourceIDs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Bring in a web article, a PDF, a paper from Crossref or something you’ve already written.")
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk).lineSpacing(2)
                    Button("Choose a source…") { collecting = true }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(.wash.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            } else {
                ForEach(question.sourceIDs, id: \.self) { id in
                    Divider()
                    if let note = notes[id] { source(note) }
                    else {
                        HStack {
                            Label("Source removed from Library", systemImage: "doc.badge.ellipsis").foregroundStyle(.mutedInk)
                            Spacer()
                            Button("Unlink") { removeSource = id }
                        }
                    }
                }
            }
        }
    }

    private func source(_ note: Note) -> some View {
        let read = question.reviewedIDs.contains(note.id)
        let count = question.highlights.filter { $0.sourceID == note.id }.count
        return HStack(spacing: 9) {
            Button {
                model.write { try ResearchService(database: $0).review(note.id, in: question, reviewed: !read) }
            } label: {
                Image(systemName: read ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(read ? Color.good : .mutedInk.opacity(0.75))
                    .frame(width: 25, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help(read ? "Mark unread" : "Mark read")
                .accessibilityLabel((read ? "Mark unread " : "Mark read ") + note.title)
            Button { reading = note } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.title).font(.system(size: 14, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                    TagFlow {
                        InfoTag(note.origin, symbol: note.sourceURL == nil ? "doc.text" : "globe", color: .tide, dense: true)
                        if let host = LibraryDocuments.website(note.sourceURL)?.host {
                            InfoTag(host, symbol: "link", color: .mutedInk, dense: true)
                        }
                        if count > 0 {
                            InfoTag("\(count) " + (count == 1 ? "highlight" : "highlights"), symbol: "highlighter", color: .amber, dense: true)
                        }
                    }
                }.frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Read and highlight " + note.title)
            Menu {
                Button("Read and highlight…") { reading = note }
                if model.enabled(.library) { Button("Open in Library") { model.go(.library, id: note.id) } }
                if let url = LibraryDocuments.website(note.sourceURL) { Link("Open website", destination: url) }
                Divider()
                Button("Remove from question…", role: .destructive) { removeSource = note.id }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14)).foregroundStyle(.mutedInk).frame(width: 25, height: 28)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions for " + note.title)
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Highlights").font(.system(size: 15, weight: .semibold))
            ForEach(question.highlights.reversed().prefix(expanded ? 300 : 4)) { mark in
                HStack(alignment: .top, spacing: 10) {
                    Capsule().fill(.amber.opacity(0.64)).frame(width: 3)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(mark.quote).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        if !mark.comment.isEmpty { Text(mark.comment).foregroundStyle(.mutedInk).textSelection(.enabled) }
                        HStack(spacing: 7) {
                            if let source = notes[mark.sourceID] {
                                Button(mark.sourceTitle, systemImage: "doc.text") { reading = source }
                                    .buttonStyle(.plain).foregroundStyle(.brand).lineLimit(2)
                            } else {
                                Text(mark.sourceTitle).lineLimit(1).foregroundStyle(.mutedInk)
                                InfoTag("Removed", color: .mutedInk, dense: true)
                            }
                            if let page = mark.page { InfoTag("Page \(page)", color: .amber, dense: true) }
                        }.font(.system(size: 12)).padding(.top, 3)
                    }
                    Spacer(minLength: 0)
                    IconButton("Remove highlight", "xmark") {
                        if model.write({ try ResearchService(database: $0).removeHighlight(mark.id, from: question) }) {
                            model.toast("Highlight removed") { [weak model] in
                                model?.write { db in
                                    guard var current = try db.get(ResearchQuestion.self, id: question.id),
                                          current.sourceIDs.contains(mark.sourceID),
                                          !current.highlights.contains(where: { $0.id == mark.id }) else { return }
                                    current.highlights.append(mark)
                                    current.updatedAt = Date()
                                    try db.save(current)
                                }
                            }
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true).padding(12)
                    .background(Color.amber.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
            if question.highlights.count > 4 {
                Button(expanded ? "Show fewer" : "Show all \(question.highlights.count) highlights") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Runs using these sources").font(.system(size: 15, weight: .semibold))
            ForEach(related.prefix(5)) { run in
                HStack {
                    Button { model.go(.agents, id: run.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(run.summary).lineLimit(2).multilineTextAlignment(.leading)
                            HStack(spacing: 7) {
                                AgentActivityLabel(status: run.status)
                                Text(run.agent).font(.caption).foregroundStyle(.mutedInk)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if run.status == .completed && !run.output.isEmpty {
                        Button("Use draft") {
                            answerDraft = run.output + "\n\nDrafted with " + run.agent + (run.model.isEmpty ? "" : " using " + run.model)
                            writing = true
                        }
                    }
                }
            }
        }
    }
}

struct ResearchAnswer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let question: ResearchQuestion
    @State var text: String
    @State private var include = true
    @State private var problem: String?
    @State private var discard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Write an answer").font(.title2.bold())
            Text(question.title).lineLimit(2).fontWeight(.medium)
            TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden)
                .frame(height: 150).padding(9).background(.paper, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("Your answer")
            if !question.highlights.isEmpty { Toggle("Append highlights with source numbers", isOn: $include) }
            Text("A new Library note will include these references and links. Earlier versions stay in your Library.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(question.sourceIDs.enumerated()), id: \.element) { index, id in
                        let note = model.item(Note.self, id: id)
                        HStack {
                            Text("[\(index + 1)]").monospacedDigit().foregroundStyle(.mutedInk)
                            Text(note?.title ?? "Source removed").lineLimit(1)
                            Spacer()
                            Button("Cite") { text += " [\(index + 1)]" }.buttonStyle(.plain).foregroundStyle(.brand).disabled(note == nil)
                        }
                    }
                }
            }.frame(maxHeight: 90)
            if let problem { Text(problem).foregroundStyle(.coral).lineLimit(3) }
            HStack {
                Spacer()
                Button("Cancel") {
                    if text.isEmpty { dismiss() } else { discard = true }
                }.keyboardShortcut(.cancelAction)
                Button("Save answer") {
                    do {
                        try ResearchService(database: model.db).synthesize(text, for: question, includeHighlights: include)
                        model.reload()
                        dismiss()
                        model.toast("Answer saved to Library")
                    } catch { problem = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 530)
            .confirmationDialog("Discard this answer?", isPresented: $discard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep writing", role: .cancel) {}
            }
    }
}
