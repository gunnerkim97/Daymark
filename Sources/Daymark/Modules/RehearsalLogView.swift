import SwiftUI
import DaymarkCore

/// History stays tied to the day on which the person rated each card.
/// Multiple turns for a missed card remain separate entries.
struct RehearsalLogView: View {
    @EnvironmentObject private var model: Workspace
    let index: RehearsalIndex
    @Binding var deck: String?
    let close: () -> Void
    @State private var rating: RehearsalCard.Rating?
    let end: Date?
    private var selected: Date? { model.location.date }

    var body: some View {
        let ending = end ?? index.today
        let log = RehearsalLog(cards: index.rows.map(\.card), ending: ending, deck: deck)
        let day = log.days.first { $0.date == selected } ?? log.days.last
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Button("Cards", systemImage: "chevron.left", action: close).keyboardShortcut(.cancelAction)
                Menu {
                    Picker("Deck", selection: $deck) {
                        Text("All decks").tag(nil as String?)
                        ForEach(index.decks, id: \.self) { item in Text(item).tag(Optional(item)) }
                    }.pickerStyle(.inline)
                } label: {
                    Label(deck ?? "All decks", systemImage: ModuleID.rehearsal.symbol).lineLimit(1)
                }.frame(maxWidth: 190, alignment: .leading)
                Spacer(minLength: 0)
                IconButton("Previous seven days", "chevron.left") { move(-7) }
                Button("Today") { go(end: nil, day: index.today) }
                IconButton("Next seven days", "chevron.right") { move(7) }.disabled(ending >= index.today)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Ratings by day").font(.system(size: 15, weight: .semibold))
                            Spacer()
                            if let first = log.days.first {
                                Text("\(first.date.formatted(.dateTime.month().day())) – \(ending.formatted(.dateTime.month().day()))")
                                    .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                            }
                        }
                        RehearsalBars(days: log.days.map { ($0.date, $0.entries.count) }, selected: day?.date,
                                      unit: "rating", open: select).frame(height: 108)
                    }.panel()
                    if let day { entries(day) }
                }.padding(.bottom, 4)
            }
        }
    }

    private func entries(_ day: RehearsalLog.Day) -> some View {
        let events = day.ratings(rating)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text(day.date.formatted(date: .complete, time: .omitted)).font(.headline)
                Spacer()
                Picker("Rating", selection: $rating) {
                    Text("All ratings").tag(nil as RehearsalCard.Rating?)
                    ForEach(RehearsalCard.Rating.allCases, id: \.self) { mark in Text(mark.label).tag(Optional(mark)) }
                }.labelsHidden().frame(width: 130)
            }
            Divider()
            if events.isEmpty {
                VStack(spacing: 12) {
                    Text(rating == nil ? "No ratings on this day" : "No ratings match this filter").font(.headline)
                    Button(rating == nil ? "Back to cards" : "Show all ratings") {
                        if rating == nil { close() } else { rating = nil }
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 26)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(events) { event in
                        if event.id != events.first?.id { Divider() }
                        Button { model.go(.rehearsal, id: event.card.id) } label: {
                            HStack(spacing: 12) {
                                Text(event.review.at.formatted(date: .omitted, time: .shortened))
                                    .monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                                    .frame(width: 65, alignment: .leading)
                                VStack(alignment: .leading, spacing: 5) {
                                    RehearsalQuestion(prompt: event.card.prompt)
                                        .font(.system(size: 14, weight: .medium))
                                        .multilineTextAlignment(.leading).lineLimit(2)
                                    HStack(spacing: 8) {
                                        InfoTag(event.review.rating.label, color: event.review.rating.tint, dense: true)
                                        if event.review.retry { InfoTag("Retry", color: .mutedInk, dense: true) }
                                        Text(event.card.prompt.deck).font(.callout).lineLimit(1).foregroundStyle(.mutedInk)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text("Scheduled").font(.caption).foregroundStyle(.mutedInk)
                                    Text(event.review.due.formatted(.dateTime.month().day())).monospacedDigit()
                                }.fixedSize()
                                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk)
                            }.padding(.vertical, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open this card and its full review history")
                    }
                }
            }
        }.panel()
    }

    private func select(_ day: Date) { go(end: end, day: day) }

    private func go(end: Date?, day: Date) {
        rating = nil
        model.location = Location(page: .rehearsal, date: day, section: .rehearsalLog(end))
    }

    private func move(_ days: Int) {
        let next = min(index.today, Planner().addingDays(days, to: end ?? index.today))
        go(end: next, day: next)
    }
}
