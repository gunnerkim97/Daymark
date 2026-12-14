import SwiftUI
import DaymarkCore

struct WritingSourcePicker: View {
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var room: WritingSession
    let replacing: ManuscriptSource?
    @State private var useHighlights = false
    @State private var query = ""
    @State private var note: Note?
    @State private var selected = NSRange(location: 0, length: 0)
    @State private var selectedHighlight: UUID?
    @State private var displayID = UUID()
    @State private var originalVisible = false

    private var notes: [Note] { model.enabled(.library) ? model.items(Note.self) : [] }
    private var highlights: [ResearchHighlight] {
        guard model.enabled(.library), model.enabled(.research) else { return [] }
        return model.items(ResearchQuestion.self).flatMap(\.highlights)
    }
    private var count: Int {
        guard let note, let range = Range(selected, in: note.body) else { return 0 }
        return note.body[range].count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(replacing == nil ? "Pin a passage" : "Replace passage").font(.title2.bold())
                Spacer()
                if let replacing {
                    Button("Original") { originalVisible = true }.popover(isPresented: $originalVisible) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(replacing.passage.title).font(.headline)
                            InfoTag(replacing.passage.position, color: .writingInk)
                            ScrollView { Text(verbatim: replacing.passage.quote).textSelection(.enabled) }.frame(maxHeight: 160)
                        }.padding(16).frame(width: 310)
                    }
                }
                if model.enabled(.research) {
                    Picker("Sources", selection: $useHighlights) {
                        Text("Library").tag(false)
                        Text("Highlights").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 175)
                }
            }
            if notes.isEmpty {
                EmptyPanel("No Library text", symbol: "books.vertical",
                           message: "Save a note in Library first, then select the exact passage here.")
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Find source", text: $query).textFieldStyle(.roundedBorder).accessibilityLabel("Find source")
                        ScrollView {
                            LazyVStack(spacing: 5) {
                                if useHighlights { highlightList } else { noteList }
                            }
                        }
                    }.frame(width: 168)
                    if let note {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(verbatim: note.title).font(.headline).lineLimit(1).help(note.title)
                                Spacer()
                                if model.item(Note.self, id: note.id) != note {
                                    InfoTag("Changed", color: .coral, dense: true)
                                }
                            }
                            ResearchText(text: note.body, highlights: [], selected: $selected)
                                .id(displayID).panel(padding: 7)
                            HStack {
                                Text("\(count.formatted()) / 1,200 characters")
                                    .monospacedDigit().foregroundStyle(count > 1200 ? Color.coral : .mutedInk)
                                Spacer()
                                if !note.body.isEmpty {
                                    Button(note.body.count > 1200 ? "First 1,200" : "Select all") {
                                        selected = NSRange(location: 0, length: note.body.prefix(1200).utf16.count)
                                    }.controlSize(.small)
                                }
                            }.font(.caption)
                        }
                    } else {
                        EmptyPanel("Choose a source", symbol: "highlighter",
                                   message: "Select a note or an exact Research highlight.")
                    }
                }
            }
            if let message = room.formError {
                Text(message).font(.callout).foregroundStyle(.coral).lineLimit(3)
            } else if replacing != nil {
                Text("Review the selected text. Replacing updates every use and saves the prior version.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Select text with the mouse or Shift and the arrow keys. The exact passage stays with this manuscript.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(replacing == nil ? "Pin passage" : "Replace all uses", action: save)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!(1...1200).contains(count) || !model.enabled(.library))
            }
        }.padding(20).frame(width: 557, height: 448).onAppear {
            if let replacing, let current = notes.first(where: { $0.id == replacing.passage.noteID }) {
                choose(current)
                if let moved = replacing.passage.relocated(in: current) {
                    selected = moved.range.nsRange
                } else if replacing.passage.matches(current) {
                    selected = replacing.passage.range.nsRange
                }
            } else if let first = notes.first { choose(first) }
        }
    }

    private var noteList: some View {
        let found = notes.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        return Group {
            ForEach(found) { item in
                choice(title: item.title, detail: item.origin, active: item.id == note?.id) { choose(item) }
            }
            if found.isEmpty { Text("No matching notes").foregroundStyle(.mutedInk) }
        }
    }

    private var highlightList: some View {
        let found = highlights.filter { query.isEmpty || $0.sourceTitle.localizedStandardContains(query) || $0.quote.localizedStandardContains(query) }
        return Group {
            ForEach(found) { mark in
                choice(title: mark.sourceTitle, detail: mark.quote, active: mark.id == selectedHighlight) {
                    guard let note = notes.first(where: { $0.id == mark.sourceID }) else {
                        self.note = nil
                        room.formError = "The Library note for this highlight is missing."
                        return
                    }
                    choose(note)
                    selectedHighlight = mark.id
                    do { selected = try RehearsalPassage(mark, in: note).range.nsRange }
                    catch { room.formError = error.localizedDescription }
                }
            }
            if found.isEmpty { Text("No matching highlights").foregroundStyle(.mutedInk) }
        }
    }

    private func choice(title: String, detail: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(2)
                Text(verbatim: detail).font(.caption).foregroundStyle(.mutedInk).lineLimit(2)
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .padding(8).background(active ? Color.writingInk.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : []).help(title)
    }

    private func choose(_ value: Note) {
        note = value
        selected = NSRange(location: 0, length: 0)
        selectedHighlight = nil
        displayID = UUID()
        room.formError = nil
    }

    private func save() {
        guard let note, model.enabled(.library) else { return }
        do {
            let passage = try RehearsalPassage(note, range: selected)
            if room.pin(passage, replacing: replacing) { dismiss() }
        } catch { room.formError = error.localizedDescription }
    }
}
