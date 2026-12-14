import SwiftUI
import DaymarkCore

struct RehearsalPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var deck: String?
    @State private var query = ""
    @State private var draft: RehearsalDraft?
    @State private var session: RehearsalSession?
    @State private var deleting: RehearsalCard?
    @FocusState private var finding: Bool

    private var scope: RehearsalIndex.Scope {
        if case .rehearsalScope(let value) = model.location.section { return value }
        return .all
    }

    var body: some View {
        Group {
            if let session {
                RehearsalStudy(session: session, done: finish)
            } else {
                RehearsalSnapshot { index in
                    if model.location.section == .rehearsalStart {
                        Color.clear.onAppear { begin(index) }
                    } else if case .rehearsalLog(let end) = model.location.section {
                        RehearsalLogView(index: index, deck: $deck, close: showCards, end: end)
                    } else if let id = model.selection {
                        if let row = index.byID[id] {
                            RehearsalDetail(row: row, back: returnToList, edit: edit,
                                            remove: { deleting = row.card }, study: { start([row]) })
                        } else {
                            VStack(spacing: 14) {
                                EmptyPanel("Card unavailable", symbol: "rectangle.slash",
                                           message: "This card may have been deleted.")
                                    .frame(height: 110)
                                Button("All cards", action: showCards)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                        }
                    } else if index.rows.isEmpty {
                        welcome
                    } else {
                        overview(index)
                    }
                }
            }
        }
        .onChange(of: model.location, initial: true) { _, location in
            guard location.page == .rehearsal else { return }
            if location.section != .rehearsalStart { session = nil }
            if location.section == .rehearsalNew {
                model.location = Location(page: .rehearsal)
                create()
            }
        }
        .sheet(item: $draft) { initial in
            RehearsalEditor(initial) { card in
                deck = initial.original == nil ? nil : deck
                if initial.original == nil {
                    query = ""
                    model.location = Location(page: .rehearsal, id: card.id)
                }
            }
        }
        .confirmationDialog("Delete this card and its rating history?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { card in
            Button("Delete card", role: .destructive) {
                do {
                    _ = try model.editRehearsal({ try $0.remove(card) }, message: "Card deleted")
                    showCards()
                } catch { model.reload(); model.report(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The original note and any Research highlights will stay in place.") }
    }

    private var welcome: some View {
        VStack(spacing: 17) {
            EmptyPanel("What do you want to remember?", symbol: ModuleID.rehearsal.symbol,
                       message: "Start with one question. Reveal the answer when you’re ready, then choose when to see it again.")
                .frame(height: 118)
            HStack(spacing: 10) {
                if model.enabled(.library) {
                    Button("From a note…", systemImage: "books.vertical") {
                        draft = RehearsalDraft(chooseSource: true)
                    }
                }
                Button("New card", systemImage: "plus", action: create)
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .buttonStyle(RehearsalPrimary())
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private func overview(_ index: RehearsalIndex) -> some View {
        let rows = index.cards(.all, deck: deck, query: query)
        let due = rows.filter { $0.scope == .due }
        let day = model.selectedDate
        let matches = rows.filter { (scope == .all || $0.scope == scope) && (day == nil || day == $0.card.due) }
        return VStack(alignment: .leading, spacing: 13) {
            toolbar(index)
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 22) {
                        practice(due, cards: rows)
                        Divider()
                        RehearsalForecast(rows: rows, today: index.today, selected: day) { target in
                            select(.upcoming, on: target)
                        }
                    }.frame(height: 132).panel()
                    VStack(alignment: .leading, spacing: 12) {
                        filters(rows)
                        if let day {
                            HStack {
                                Label(day.formatted(date: .complete, time: .omitted), systemImage: "calendar")
                                    .font(.headline).monospacedDigit()
                                Spacer()
                                Button("All upcoming", systemImage: "xmark.circle") { select(.upcoming) }
                                    .buttonStyle(.plain).foregroundStyle(.brand)
                            }
                        }
                        Divider()
                        if matches.isEmpty {
                            VStack(spacing: 11) {
                                Text(day == nil ? "No matching cards" : "No cards scheduled for this day")
                                    .font(.headline)
                                Button("Show all cards") { deck = nil; query = ""; select(.all) }
                            }.frame(maxWidth: .infinity).padding(.vertical, 32)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(matches) { row in
                                    if row.id != matches.first?.id { Divider().padding(.leading, 41) }
                                    RehearsalListRow(row: row, today: index.today,
                                                     open: { model.go(.rehearsal, id: row.id) },
                                                     edit: { edit(row.card) })
                                }
                            }
                        }
                    }.panel()
                }.padding(.bottom, 4)
            }
        }
        .onChange(of: index.decks) { _, decks in
            if let deck, !decks.contains(deck) { self.deck = nil }
        }
    }

    private func toolbar(_ index: RehearsalIndex) -> some View {
        ModuleToolbar {
            Menu {
                Picker("Deck", selection: $deck) {
                    Text("All decks").tag(nil as String?)
                    ForEach(index.decks, id: \.self) { name in Text(name).tag(Optional(name)) }
                }.pickerStyle(.inline)
            } label: {
                Label(deck ?? "All decks", systemImage: ModuleID.rehearsal.symbol)
                    .lineLimit(1).truncationMode(.middle)
            }.frame(minWidth: 116, maxWidth: 180, alignment: .leading).help("Choose a study deck")
            Spacer(minLength: 0)
            Button("Study log", systemImage: "clock.arrow.circlepath") {
                model.location = Location(page: .rehearsal, section: .rehearsalLog(nil))
            }.fixedSize().help("Inspect past self-ratings by date")
            TextField("Search cards", text: $query)
                .textFieldStyle(.roundedBorder).focused($finding).frame(maxWidth: 232)
                .overlay(alignment: .trailing) {
                    if !query.isEmpty {
                        IconButton("Clear card search", "xmark.circle.fill") { query = "" }
                    }
                }
                .background {
                    Button("Find a card") { finding = true }
                        .keyboardShortcut("f", modifiers: .command).hidden()
                }
            Button("New card", systemImage: "plus", action: create)
                .keyboardShortcut("n", modifiers: [.command, .option]).fixedSize()
        }
    }

    private func practice(_ due: [RehearsalIndex.Row], cards: [RehearsalIndex.Row]) -> some View {
        let count = due.count
        let limit = model.rehearsalCount(in: deck)
        let size = min(count, limit)
        let paused = cards.filter { $0.scope == .paused }.count
        let problems = cards.filter { $0.scope == .checkSource }.count
        let proposals = cards.filter { $0.scope == .proposals }.count
        return VStack(alignment: .leading, spacing: 10) {
            Button { select(.due) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(count.formatted()).font(.system(size: 33, weight: .semibold)).monospacedDigit()
                    Text(count == 1 ? "card due" : "cards due")
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(.mutedInk)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Show due cards")
            HStack(spacing: 6) {
                Text("Session size").foregroundStyle(.mutedInk)
                Picker("Session size", selection: Binding(get: { limit }, set: { model.saveRehearsalLimit($0, in: deck) })) {
                    ForEach([1, 3, 5, 10, 20, 30, 50], id: \.self) { number in
                        Text(number == 1 ? "1 card" : "\(number) cards").tag(number)
                    }
                }.labelsHidden().frame(width: 102).help("Maximum cards for this deck, plus one retry for a miss when space allows")
            }
            Spacer(minLength: 0)
            if !due.isEmpty {
                Button(size == 1 ? "Study 1 card" : "Study \(size) cards", systemImage: "play.fill") { start(due) }
                    .buttonStyle(RehearsalPrimary())
                    .keyboardShortcut(.return, modifiers: .command)
            } else if problems > 0 {
                Button("Check sources", systemImage: "link") { select(.checkSource) }
            } else if proposals > 0 {
                Button("Review proposals", systemImage: "tray") { select(.proposals) }
            } else if paused > 0 && paused == cards.count {
                Button("Show paused cards", systemImage: "pause.circle") { select(.paused) }
            } else {
                Label(cards.isEmpty ? "No cards found" : "All caught up", systemImage: cards.isEmpty ? "magnifyingglass" : "checkmark.circle")
                    .font(.headline).foregroundStyle(cards.isEmpty ? Color.mutedInk : .good).frame(height: 29)
            }
        }.frame(minWidth: 188, maxWidth: 300, alignment: .leading)
    }

    private func filters(_ rows: [RehearsalIndex.Row]) -> some View {
        let counts = Dictionary(grouping: rows, by: \.scope).mapValues(\.count)
        let choices = RehearsalIndex.Scope.allCases.filter {
            [.all, .due, .upcoming, scope].contains($0) || counts[$0, default: 0] > 0
        }
        return TagFlow(gap: 6) {
            ForEach(choices, id: \.self) { choice in
                let active = scope == choice
                let count = choice == .all ? rows.count : counts[choice, default: 0]
                Button { select(choice) } label: {
                    HStack(spacing: 6) {
                        if choice == .checkSource { Image(systemName: choice.symbol).imageScale(.small) }
                        Text(choice.label)
                        Text(count.formatted()).monospacedDigit().foregroundStyle(active ? Color.brand : .mutedInk)
                    }.font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .padding(.horizontal, 7).frame(height: 29)
                    .foregroundStyle(active ? Color.brand : choice == .all ? .ink : choice.tint)
                    .background(active ? Color.brand.opacity(0.10) : Color.canvas, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func create() { draft = RehearsalDraft(deck: deck ?? "General") }
    private func edit(_ card: RehearsalCard) { draft = RehearsalDraft(original: card) }
    private func returnToList() {
        if let previous = model.history.last, previous.page == .rehearsal, previous.id == nil, previous.section != .rehearsalStart {
            model.back()
        } else { showCards() }
    }
    private func showCards() { select(.all) }
    private func select(_ scope: RehearsalIndex.Scope, on day: Date? = nil) {
        model.location = Location(page: .rehearsal, date: day, section: .rehearsalScope(scope))
    }

    private func begin(_ index: RehearsalIndex) {
        deck = nil
        query = ""
        var rows = index.cards(.due)
        if let id = model.selection {
            guard let position = rows.firstIndex(where: { $0.id == id }) else {
                model.toast("That card is no longer due.")
                model.location = Location(page: .rehearsal, id: id)
                return
            }
            let first = rows.remove(at: position)
            rows.insert(first, at: 0)
        }
        if rows.isEmpty {
            model.toast("No cards due today.")
            showCards()
        } else { start(rows) }
    }

    private func start(_ rows: [RehearsalIndex.Row]) {
        session = RehearsalSession(rows, limit: model.rehearsalCount(in: deck))
        model.location = Location(page: .rehearsal, section: .rehearsalStart)
    }

    private func finish() {
        session = nil
        model.location = Location(page: .rehearsal)
    }
}

private struct RehearsalListRow: View {
    let row: RehearsalIndex.Row
    let today: Date
    let open: () -> Void
    let edit: () -> Void

    var body: some View {
        let card = row.card
        let prompt = card.prompt
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 11) {
                    Image(systemName: prompt.blank == nil ? "questionmark" : "textformat.abc")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.rehearsal)
                        .frame(width: 30, height: 33)
                        .background(Color.rehearsal.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        RehearsalQuestion(prompt: prompt)
                            .font(.system(size: 14, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            Text(prompt.deck).lineLimit(1).foregroundStyle(.mutedInk).font(.callout)
                            if row.source == .verified { Image(systemName: "link").foregroundStyle(.tide).accessibilityLabel("Verified source") }
                            if card.pending && row.scope != .proposals { InfoTag("Proposal", color: .iris, dense: true) }
                        }
                    }
                    Spacer(minLength: 4)
                    if row.scope == .upcoming {
                        Text(card.due.formatted(.dateTime.month().day())).font(.system(size: 13, weight: .medium))
                            .monospacedDigit().foregroundStyle(.tide).fixedSize()
                    } else {
                        let title = row.scope == .due && card.due < today ? "Overdue" : row.scope == .proposals ? "Proposal" : row.scope.label
                        InfoTag(title, symbol: row.scope.symbol, color: row.scope.tint, dense: true).fixedSize()
                    }
                }.padding(.vertical, 11).frame(minHeight: 62).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open card").accessibilityElement(children: .combine)
            IconButton(row.scope == .checkSource ? "Check source" : card.pending ? "Review proposal" : "Edit card",
                       row.scope == .checkSource ? "link" : card.pending ? "doc.text.magnifyingglass" : "pencil", action: edit)
        }
    }
}
