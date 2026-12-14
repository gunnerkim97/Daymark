import SwiftUI
import DaymarkCore

private enum DiaryPanel: Identifiable {
    case find, suggestions, links, compare(DiaryEntry?)
    var id: String {
        switch self {
        case .find: return "find"
        case .suggestions: return "suggest"
        case .links: return "links"
        case .compare: return "compare"
        }
    }
}

struct DiaryPage: View {
    @EnvironmentObject private var model: Workspace
    var body: some View { DiaryPageContent(book: model.diaryNotebook) }
}

private struct DiaryPageContent: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var book: DiaryNotebook
    @State private var panel: DiaryPanel?
    @State private var moments = false
    @State private var calendar = false
    @State private var removing: DiaryEntry?
    @State private var discarding = false

    var body: some View {
        let timeline = book.timeline(in: model)
        GeometryReader { area in
            let narrow = area.size.width < 790
            let compact = area.size.height < 525
            VStack(alignment: .leading, spacing: compact ? 9 : 13) {
                toolbar(narrow: narrow)
                if !compact {
                    DiaryWeek(selected: book.day, open: jump)
                }
                if narrow {
                    Picker("Diary view", selection: $moments) {
                        Text("Entry").tag(false)
                        Text("Moments").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                if narrow && moments {
                    DiaryMomentsPane(book: book, timeline: timeline) { panel = .suggestions }
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        DiaryPaper(book: book, timeline: timeline,
                                   showSourceList: { panel = .links },
                                   compare: { panel = .compare(book.saved(in: model)) },
                                   delete: { removing = $0 },
                                   discard: { discarding = true })
                        if !narrow {
                            DiaryMomentsPane(book: book, timeline: timeline) { panel = .suggestions }
                                .frame(width: min(410, max(315, area.size.width * 0.365)))
                        }
                    }
                }
            }
        }
        .onChange(of: model.location, initial: true) { _, route in
            guard route.page == .diary else { return }
            book.open(route.date ?? model.now, id: route.id, in: model)
            if route.section == .diaryFind { panel = .find }
            if route.section == .diarySuggestions { panel = .suggestions }
        }
        .onChange(of: model.prefs.disabled) {
            book.selected.removeAll { !model.enabled($0.link.module) }
        }
        .onChange(of: model.revision) {
            if !book.editing && book.conflicting(in: model) {
                book.open(book.day, id: book.saved(in: model)?.id, in: model)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            book.checkpoint(in: model)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            if book.needsCheckpoint { book.checkpoint(in: model) }
        }
        .onDisappear {
            book.checkpoint(in: model)
            book.selected = []
        }
        .sheet(item: $panel, onDismiss: {
            guard model.location.page == .diary,
                  model.location.section == .diaryFind || model.location.section == .diarySuggestions else { return }
            model.location = Location(page: .diary, date: book.day)
        }) { active in
            Group {
                switch active {
                case .find: DiaryFindSheet { date, id in
                    moments = false
                    if model.location.id == id { book.open(date, id: id, in: model) }
                    else { model.go(.diary, id: id, date: date) }
                }
                case .suggestions:
                    DiaryCompanionSheet(book: book, timeline: timeline) { moments = false }
                case .links:
                    DiaryLinkSheet(book: book)
                case .compare(let other):
                    DiaryComparison(book: book, other: other)
                }
            }.environmentObject(model).tint(.brand)
        }
        .confirmationDialog("Discard this draft?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { book.discard(in: model) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes your draft. Any saved entry for this day stays in Diary.") }
        .confirmationDialog("Delete the saved diary entry?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { entry in
            Button("Delete entry", role: .destructive) { book.delete(entry, in: model) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in Text("Removes the saved entry for \(entry.dayKey). Drafts and earlier backup files are separate.") }
    }

    private func jump(_ date: Date) {
        guard book.checkpoint(in: model) else { return }
        model.go(.diary, date: Calendar.current.startOfDay(for: date))
    }

    private func move(_ count: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: count, to: book.day) else { return }
        jump(date)
    }

    private func toolbar(narrow: Bool) -> some View {
        ModuleToolbar {
            IconButton("Previous day", "chevron.left") { move(-1) }
            Button { calendar = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").foregroundStyle(Color.diaryInk)
                    Text(book.day, format: .dateTime.month(.abbreviated).day().year())
                        .font(.system(size: 14, weight: .medium)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption).foregroundStyle(.mutedInk)
                }
            }.buttonStyle(.plain).help("Jump to a date")
                .popover(isPresented: $calendar) {
                    DatePicker("Entry date", selection: Binding(get: { book.day }, set: {
                        calendar = false
                        jump($0)
                    }), displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden().padding(14)
                }
            IconButton("Next day", "chevron.right") { move(1) }
            Button("Today") { jump(model.now) }
            Spacer(minLength: 0)
            IconButton("Find entries and drafts  ⌘F", "magnifyingglass") { panel = .find }
                .background { Button("Find diary entries") { panel = .find }.keyboardShortcut("f").hidden() }
            Button(narrow ? "Suggestions" : "Writing suggestions", systemImage: "text.bubble") {
                panel = .suggestions
            }.fixedSize().help("Try a prompt on this Mac or review a request to a model")
        }
    }
}
