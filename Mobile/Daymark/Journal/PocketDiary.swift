import SwiftUI

struct PocketDiary: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: Date?
    @State private var search = ""
    @State private var drafts = [DiaryDraft]()
    @State private var editor: DiaryDraft?

    private var day: Date { selection ?? store.now }
    private var key: String { DiaryDay.key(day) }
    private var saved: DiaryEntry? { store.journal.first { $0.dayKey == key } }
    private var local: DiaryDraft? { drafts.first { $0.entry.dayKey == key } }

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftMatches = drafts.filter { matches($0.entry, query: query) }
        let entries = store.journal.filter { matches($0, query: query) }
        List {
            if query.isEmpty {
                Section {
                    calendar
                    featured
                }
            }
            if !draftMatches.isEmpty {
                Section("Drafts on this device") {
                    ForEach(draftMatches) { draft in
                        diaryRow(draft.entry, draft: true) { open(draft) }
                    }
                }
            }
            if !entries.isEmpty {
                Section("Saved entries") {
                    ForEach(entries) { entry in
                        diaryRow(entry, draft: false) { open(DiaryDraft(entry)) }
                    }
                }
            } else if !query.isEmpty && draftMatches.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .navigationTitle("Diary")
        .searchable(text: $search, prompt: "Diary dates, titles and text")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") { search = ""; selection = nil }
                    .disabled(search.isEmpty && selection == nil)
            }
        }
        .onAppear(perform: loadDrafts)
        .sheet(item: $editor, onDismiss: loadDrafts) { draft in
            PocketDiaryEditor(draft: draft)
        }
        .privacySensitive()
    }

    private var calendar: some View {
        VStack(spacing: 8) {
            HStack {
                Button { move(-7) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Previous week")
                Spacer()
                DatePicker("Diary date", selection: Binding(get: { day }, set: { selection = $0 }), displayedComponents: .date)
                    .labelsHidden().tint(.purple).environment(\.calendar, DiaryDay.calendar())
                Spacer()
                Button { move(7) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Next week")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).tint(.purple)
            if typeSize.isAccessibilitySize {
                ScrollView(.horizontal) { week }
            } else { week }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 9, bottom: 12, trailing: 9))
    }

    private var week: some View {
        let strip = DiaryStrip(around: day, entries: store.journal, drafts: drafts)
        return HStack(spacing: 2) {
            ForEach(strip.days) { mark in
                let selected = mark.id == key
                Button { selection = mark.day } label: {
                    VStack(spacing: 5) {
                        Text(mark.day.formatted(.dateTime.weekday(.narrow))).font(.caption)
                        Text(mark.day.formatted(.dateTime.day())).font(.headline).monospacedDigit()
                        HStack(spacing: 2) {
                            Circle().fill().frame(width: 5, height: 5).opacity(mark.saved ? 1 : 0)
                            Circle().stroke(lineWidth: 1.2).frame(width: 5, height: 5).opacity(mark.drafted ? 1 : 0)
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(minWidth: typeSize.isAccessibilitySize ? 64 : 0, maxWidth: .infinity)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(selected ? Color.purple : Color.clear, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mark.day.formatted(date: .complete, time: .omitted))
                .accessibilityValue(mark.drafted ? (mark.saved ? "Saved entry and draft" : "Draft") : (mark.saved ? "Saved entry" : "Empty"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var featured: some View {
        let entry = local?.entry ?? saved
        return VStack(alignment: .leading, spacing: 12) {
            if let entry {
                Label(local == nil ? "Saved entry" : "Draft on this device",
                      systemImage: local == nil ? "book.closed.fill" : "square.and.pencil")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.purple)
                if !entry.title.isEmpty { Text(entry.title).font(.title3.weight(.semibold)).lineLimit(3) }
                if !entry.text.isEmpty { Text(entry.text).lineLimit(5) }
            } else {
                Label("A page for \(day.formatted(.dateTime.month(.wide).day()))", systemImage: "book.pages")
                    .font(.headline).foregroundStyle(.purple)
                Text("Write a few words or choose a prompt from your plans, completed work and past entries.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button {
                open(local ?? DiaryDraft(saved ?? DiaryEntry(day: day)))
            } label: {
                Label(local != nil ? "Continue draft" : saved != nil ? "Edit entry" : "Write entry",
                      systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity).fontWeight(.medium)
            }
            .controlSize(.large).buttonStyle(.borderedProminent).tint(.purple)
        }
        .padding(.vertical, 8)
    }

    private func diaryRow(_ entry: DiaryEntry, draft: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: draft ? "pencil" : "book.closed")
                    .foregroundStyle(.purple).frame(width: 24)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.hasWords ? entry.heading : "Empty draft").font(.headline).lineLimit(2)
                    if let date = DiaryDay.date(entry.dayKey) {
                        Text(date.formatted(date: .long, time: .omitted)).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(entry.dayKey).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 48).contentShape(Rectangle()).multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
    }

    private func matches(_ entry: DiaryEntry, query: String) -> Bool {
        query.isEmpty || entry.dayKey.contains(query) || entry.title.localizedCaseInsensitiveContains(query) ||
            entry.text.localizedCaseInsensitiveContains(query)
    }

    private func loadDrafts() {
        store.attempt {
            drafts = try store.database.all(DiaryDraft.self).sorted {
                if $0.entry.dayKey != $1.entry.dayKey { return $0.entry.dayKey > $1.entry.dayKey }
                return $0.id.uuidString < $1.id.uuidString
            }
        }
    }

    private func open(_ draft: DiaryDraft) {
        selection = DiaryDay.date(draft.entry.dayKey)
        editor = draft
    }

    private func move(_ distance: Int) {
        selection = DiaryDay.calendar().date(byAdding: .day, value: distance, to: day)
    }
}
