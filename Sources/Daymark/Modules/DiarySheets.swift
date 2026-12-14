import SwiftUI
import DaymarkCore

struct DiaryFindSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var scope = 0
    @FocusState private var typing: Bool
    let open: (Date, UUID) -> Void

    struct Row: Identifiable {
        let id: UUID
        let entry: DiaryEntry
        var saved: Bool { id == entry.id }
        var date: Date? { DiaryDay.date(entry.dayKey) }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        if scope != 2 { rows = model.items(DiaryEntry.self).map { Row(id: $0.id, entry: $0) } }
        if scope != 1 { rows += model.items(DiaryDraft.self).map { Row(id: $0.id, entry: $0.entry) } }
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            rows = rows.filter {
                $0.entry.dayKey.contains(typed) || $0.entry.title.localizedCaseInsensitiveContains(typed)
                    || $0.entry.text.localizedCaseInsensitiveContains(typed)
            }
        }
        return rows.sorted { $0.entry.dayKey > $1.entry.dayKey }
    }

    var body: some View {
        let result = rows
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Find in Diary").font(.title2.bold())
                Spacer()
                Picker("Filter", selection: $scope) {
                    Text("All").tag(0)
                    Text("Saved").tag(1)
                    Text("Drafts").tag(2)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            TextField("Search words or YYYY-MM-DD", text: $query).textFieldStyle(.roundedBorder).focused($typing)
                .onSubmit { if let first = result.first { choose(first) } }
            if result.isEmpty {
                EmptyPanel("No entries here", symbol: "book",
                           message: "Try another search or choose a date in Diary to start writing.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(result) { row in
                            Button { choose(row) } label: {
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 9) {
                                            Text(row.entry.dayKey).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                                            InfoTag(row.saved ? "Saved" : "Draft", color: row.saved ? .good : .amber, dense: true)
                                        }
                                        Text(verbatim: row.entry.heading).font(.system(size: 15, weight: .medium, design: .serif))
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                                }
                                .frame(maxWidth: .infinity).contentShape(Rectangle()).panel(padding: 12)
                            }.buttonStyle(.plain).disabled(row.date == nil)
                        }
                    }.padding(2)
                }
            }
            HStack {
                Text("Only this diary is searched.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 536, height: 462).onAppear { typing = true }
    }

    private func choose(_ row: Row) {
        guard let date = row.date else { return }
        dismiss()
        open(date, row.id)
    }
}

struct DiaryLinkSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var book: DiaryNotebook

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Linked sources").font(.title2.bold())
            Text("These links follow your current records. Changes leave your writing untouched.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(book.draft.entry.links) { link in
                        HStack(alignment: .top, spacing: 12) {
                            if let moment = link.current(in: model) {
                                VStack(alignment: .leading, spacing: 7) {
                                    if moment.link != link {
                                        InfoTag("Changed since insertion", symbol: "clock.arrow.circlepath", color: .amber)
                                    }
                                    DiarySourceLabel(value: moment, showDate: true, full: true)
                                }
                                Spacer()
                                IconButton("Open source", "arrow.up.right") {
                                    guard book.checkpoint(in: model) else { return }
                                    dismiss()
                                    moment.link.open(in: model)
                                }
                            } else {
                                Text(model.enabled(link.module) ? "Source unavailable" : "\(link.module.title) is off")
                                    .foregroundStyle(.mutedInk)
                                Spacer()
                            }
                            IconButton("Remove link from this draft", "minus.circle") {
                                book.unlink(link.id, in: model)
                                if book.draft.entry.links.isEmpty { dismiss() }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    }
                }.padding(1)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 536, height: 462)
    }
}

struct DiaryComparison: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var book: DiaryNotebook
    let other: DiaryEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Compare this day").font(.title2.bold())
            Text(other == nil ? "The saved entry was removed. You can save the draft as a new entry." :
                    "Keep both appends your draft below the saved text. Replace uses only your draft.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            HStack(alignment: .top) {
                if let other { column("Saved", other) }
                column("Your draft", book.draft.entry)
            }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(other == nil ? "Save as new" : "Replace saved entry") { act(combine: false) }
                    .disabled(!book.draft.entry.hasWords)
                if other != nil {
                    Button("Keep both") { act(combine: true) }.buttonStyle(.borderedProminent)
                        .disabled(!book.draft.entry.hasWords)
                }
            }
        }.padding(20).frame(width: 550, height: 460)
    }

    private func column(_ heading: String, _ entry: DiaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: entry.title).fontWeight(.medium)
                    Text(verbatim: entry.text).lineSpacing(3)
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity).panel(padding: 12)
    }

    private func act(combine: Bool) {
        defer { dismiss() }
        do {
            let chosen = try book.draft.resolving(against: other, combine: combine)
            book.save(in: model, resolving: chosen)
        } catch { model.report(error) }
    }
}
