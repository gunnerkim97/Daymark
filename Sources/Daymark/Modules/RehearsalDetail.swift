import SwiftUI
import DaymarkCore

struct RehearsalDetail: View {
    @EnvironmentObject private var model: Workspace
    let row: RehearsalIndex.Row
    let back: () -> Void
    let edit: (RehearsalCard) -> Void
    let remove: () -> Void
    let study: () -> Void
    @State private var revealed = false
    @State private var expanded = false

    var body: some View {
        let card = row.card
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Button("Cards", systemImage: "chevron.left", action: back).keyboardShortcut(.cancelAction)
                Spacer()
                Menu("Actions") {
                    if !card.pending {
                        Button(card.paused ? "Resume card" : "Pause card",
                               systemImage: card.paused ? "play.circle" : "pause.circle", action: pause)
                    }
                    Button("Delete card…", systemImage: "trash", role: .destructive, action: remove)
                }.fixedSize()
                Button(row.source.needsCheck ? "Check source…" : card.pending ? "Review proposal…" : "Edit card…",
                       systemImage: row.source.needsCheck ? "link" : "pencil") { edit(card) }
                if row.scope == .due {
                    Button("Study this card", systemImage: "play.fill", action: study)
                        .buttonStyle(RehearsalPrimary()).keyboardShortcut(.return, modifiers: .command)
                }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 8) {
                            InfoTag(row.scope == .proposals ? "Proposal" : row.scope.label, symbol: row.scope.symbol, color: row.scope.tint)
                            if card.pending && row.scope != .proposals { InfoTag("Proposal", color: .iris) }
                            Spacer(minLength: 0)
                            if !card.pending && !row.source.needsCheck {
                                Text(card.due.formatted(date: .abbreviated, time: .omitted))
                                    .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            }
                        }
                        RehearsalQuestion(prompt: card.prompt).font(.system(size: 22, weight: .semibold))
                            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                        if row.source.needsCheck {
                            Label(row.source == .missing ?
                                  (card.pending ? "The note is missing. Choose a new passage to approve this card." :
                                   "The note is missing. Choose a new passage or make a standalone card.") :
                                  "The source changed. Check the saved passage before studying.",
                                  systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                        } else {
                            if card.pending {
                                Text("A tool suggested this card. Confirm the wording and evidence before adding it to your deck.")
                                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            }
                            if revealed {
                                RehearsalAnswer(prompt: card.prompt)
                                InfoTag(card.prompt.deck, symbol: ModuleID.rehearsal.symbol, color: .mutedInk)
                            }
                            Button(revealed ? "Hide answer" : "Reveal answer",
                                   systemImage: revealed ? "eye.slash" : "eye") { revealed.toggle() }
                                .keyboardShortcut(.defaultAction)
                        }
                    }.panel(padding: 22)
                    if !card.pending { history(card) }
                }.padding(.bottom, 4)
            }
        }
        .onChange(of: card.revision, initial: true) { revealed = false; expanded = false }
    }

    private func history(_ card: RehearsalCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review history").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(card.reviews.count == 1 ? "1 rating" : "\(card.reviews.count) ratings")
                    .monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
            }
            if card.reviews.isEmpty {
                Text("Your first rating will set the next review date.")
                    .foregroundStyle(.mutedInk)
            }
            ForEach(card.reviews.reversed().prefix(expanded ? card.reviews.count : 6)) { event in
                Divider()
                HStack(spacing: 8) {
                    Text(event.at.formatted(date: .abbreviated, time: .shortened)).monospacedDigit().font(.callout)
                    InfoTag(event.rating.label, color: event.rating.tint, dense: true)
                    if event.retry { InfoTag("Retry", color: .mutedInk, dense: true) }
                    Spacer(minLength: 2)
                    Label(event.due.formatted(date: .abbreviated, time: .omitted), systemImage: "arrow.right")
                        .font(.callout).foregroundStyle(.mutedInk)
                }.accessibilityElement(children: .combine)
            }
            if card.reviews.count > 6 {
                Button(expanded ? "Show fewer" : "Show all ratings") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
            Divider()
            Text("Reviews move through 1, 3, 7, 14 and 30 days. Got it advances one step. Easy advances two. Again restarts tomorrow.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func pause() {
        do {
            _ = try model.editRehearsal({ try $0.setPaused(!row.card.paused, for: row.card) },
                                        message: row.card.paused ? "Card resumed" : "Card paused")
        } catch { model.reload(); model.report(error) }
    }
}

struct RehearsalAnswer: View {
    let prompt: RehearsalPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Answer").font(.system(size: 12, weight: .semibold)).foregroundStyle(.good)
                Text(verbatim: prompt.answer).font(.system(size: 18, weight: .medium)).lineSpacing(3)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let passage = prompt.passage {
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        RehearsalPassageLabel(source: passage)
                        Spacer(minLength: 0)
                        RehearsalSourceButton(passage: passage)
                    }
                    quote(passage).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .padding(.leading, 11).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) { Capsule().fill(Color.rehearsal.opacity(0.56)).frame(width: 3) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quote(_ passage: RehearsalPassage) -> Text {
        guard let blank = prompt.blank, let range = Range(blank.nsRange, in: passage.quote) else {
            return Text(verbatim: passage.quote)
        }
        return Text(verbatim: String(passage.quote[..<range.lowerBound])) +
            Text(verbatim: String(passage.quote[range])).bold().foregroundColor(.rehearsal) +
            Text(verbatim: String(passage.quote[range.upperBound...]))
    }
}

struct RehearsalSourceButton: View {
    @EnvironmentObject private var model: Workspace
    let passage: RehearsalPassage
    @State private var showing = false

    var body: some View {
        if model.enabled(.library) {
            Button("Read source", systemImage: "text.magnifyingglass") { showing = true }
                .fixedSize().help("Open the exact passage in its local source")
                .sheet(isPresented: $showing) { RehearsalSourceReader(passage: passage) }
        }
    }
}

struct RehearsalSourceReader: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let passage: RehearsalPassage
    @State private var selected = NSRange(location: 0, length: 0)
    @State private var note: Note?
    @State private var checkedRevision: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RehearsalPassageLabel(source: passage)
            if checkedRevision != model.revision {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let note, model.enabled(.library) {
                ResearchText(text: passage.field == .title ? note.title : note.body, highlights: [],
                             selected: $selected, focus: passage.range.nsRange)
                    .padding(7).background(.paper, in: RoundedRectangle(cornerRadius: 10))
            } else {
                EmptyPanel("Check source", symbol: "link",
                           message: "This source changed or is unavailable. Check the card in Rehearsal.")
            }
            HStack {
                if note != nil && model.enabled(.library) {
                    Label("Matches saved note", systemImage: "checkmark.circle")
                        .font(.callout).foregroundStyle(.good)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 538, height: 472)
            .task(id: model.revision) {
                let db = model.db
                let result = await Task.detached(priority: .userInitiated) { () -> Note? in
                    guard let current = try? db.get(Note.self, id: passage.noteID), passage.matches(current) else { return nil }
                    return current
                }.value
                guard !Task.isCancelled else { return }
                note = result
                checkedRevision = model.revision
            }
    }
}
