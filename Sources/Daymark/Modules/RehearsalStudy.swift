import SwiftUI
import DaymarkCore

struct RehearsalStudy: View {
    @EnvironmentObject private var model: Workspace
    @State private var session: RehearsalSession
    @State private var revealed = false
    @State private var attempt = ""
    @State private var issue: String?
    @FocusState private var typing: Bool
    let done: () -> Void

    init(session: RehearsalSession, done: @escaping () -> Void) {
        _session = State(initialValue: session)
        self.done = done
    }

    private struct Stamp: Equatable {
        let revision: Int
        let turnID: UUID
    }

    @State private var checked: Stamp?
    @State private var valid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Button(session.current == nil ? "All cards" : "End session", systemImage: "chevron.left", action: end)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if session.canUndo {
                    Button("Undo rating", systemImage: "arrow.uturn.backward", action: undo)
                        .keyboardShortcut("z", modifiers: [.command, .option])
                        .help("Restore the last card and its previous due date")
                }
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let turn = session.current {
                let stamp = Stamp(revision: model.revision, turnID: turn.id)
                Group {
                    if checked != stamp {
                        ProgressView("Checking card…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if valid {
                        question(turn)
                    } else {
                        unavailable
                    }
                }.task(id: stamp) { await check(turn, stamp: stamp) }
            } else {
                summary
            }
        }
    }

    /// Check every new turn and every external change. Never reveal an
    /// out-of-date answer after the user edits or removes the source.
    private func check(_ turn: RehearsalSession.Turn, stamp: Stamp) async {
        let db = model.db
        let fresh = await Task.detached(priority: .userInitiated) {
            guard let card = try? db.get(RehearsalCard.self, id: turn.card.id), card == turn.card else { return false }
            guard let source = card.prompt.passage else { return true }
            guard let note = try? db.get(Note.self, id: source.noteID) else { return false }
            return source.matches(note)
        }.value
        guard !Task.isCancelled, session.current?.id == turn.id, model.revision == stamp.revision else { return }
        valid = fresh
        checked = stamp
    }

    private func question(_ turn: RehearsalSession.Turn) -> some View {
        GeometryReader { size in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        face(turn, compact: size.size.height < 440 || size.size.width < 620)
                        if revealed { ratingBar(turn) }
                    }
                    .frame(maxWidth: 730)
                    .frame(minHeight: size.size.height, alignment: .center)
                    .frame(width: size.size.width, alignment: .center)
                }.onChange(of: revealed) { _, show in
                    if show { proxy.scrollTo("answer", anchor: .top) }
                }
            }
        }.id(turn.id)
    }

    private func face(_ turn: RehearsalSession.Turn, compact: Bool) -> some View {
        let prompt = turn.card.prompt
        let total = session.ratings + session.remaining
        return VStack(alignment: .leading, spacing: compact ? 15 : 23) {
            HStack(spacing: 12) {
                InfoTag(turn.retry ? "Retry" : prompt.blank == nil ? "Question" : "Fill the blank",
                        symbol: turn.retry ? "arrow.clockwise" : ModuleID.rehearsal.symbol, color: .rehearsal)
                ProgressView(value: Double(session.ratings), total: Double(total))
                    .tint(Color.rehearsal).accessibilityLabel("Questions rated")
                Text("\(session.ratings + 1) of \(total)").monospacedDigit().foregroundStyle(.mutedInk)
            }
            RehearsalQuestion(prompt: prompt)
                .font(.system(size: compact ? 21 : 25, weight: .semibold)).tracking(-0.24).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if revealed {
                if !attempt.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Your answer").font(.callout).foregroundStyle(.mutedInk)
                        Text(verbatim: attempt).font(.system(size: 15)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                RehearsalAnswer(prompt: prompt).id("answer")
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    TextField("Try an answer here (optional)", text: $attempt)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                        .autocorrectionDisabled().focused($typing)
                        .onSubmit { reveal(turn) }
                    Label("Your attempt disappears when you move on.", systemImage: "lock")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Skip for now", action: skip).keyboardShortcut("k", modifiers: [.command, .option])
                        .buttonStyle(.plain).foregroundStyle(.brand)
                    Spacer()
                    Button("Reveal answer", systemImage: "return") { reveal(turn) }
                        .buttonStyle(RehearsalPrimary()).keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(padding: compact ? 20 : 30)
        .background(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 13).fill(Color.rehearsal.opacity(0.15))
                .frame(height: 22).padding(.horizontal, 15).offset(y: 6)
                .accessibilityHidden(true)
        }.padding(.bottom, 7)
    }

    private func ratingBar(_ turn: RehearsalSession.Turn) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text("Next review").font(.headline)
                Spacer()
                if session.canRetry {
                    Text("Again also retries after two cards.").font(.callout).foregroundStyle(.mutedInk)
                } else if turn.retry {
                    Text("After a retry, this card returns tomorrow.").font(.callout).foregroundStyle(.mutedInk)
                }
            }
            HStack(spacing: 10) {
                ForEach(Array(RehearsalCard.Rating.allCases.enumerated()), id: \.offset) { i, rating in
                    let plan = turn.card.plan(rating, retry: turn.retry, now: model.now)
                    let date = plan.due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    Button { rate(plan, turn: turn) } label: {
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .frame(width: 21, height: 22)
                                .background(.paper, in: RoundedRectangle(cornerRadius: 6))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rating.label).font(.system(size: 14, weight: .semibold)).foregroundStyle(rating.tint)
                                Text(date).font(.system(size: 12)).foregroundStyle(.mutedInk).monospacedDigit()
                            }
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 13).frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                            .background(rating.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(rating.tint.opacity(0.21)))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                        .accessibilityLabel("\(rating.label), review \(date)")
                        .help("\(rating.label) schedules this card for \(plan.due.formatted(date: .complete, time: .omitted))")
                }
            }
        }
    }

    private var unavailable: some View {
        VStack(spacing: 15) {
            EmptyPanel("This card changed", symbol: "exclamationmark.triangle",
                       message: "Its card or source changed during practice. Skip it and check your deck after the session.")
                .frame(height: 132)
            Button("Skip this card", action: skip).keyboardShortcut(.defaultAction)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private var summary: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.good)
                    Text("Session complete").font(.system(size: 22, weight: .semibold))
                    Spacer()
                    Button("Done", action: end).keyboardShortcut(.defaultAction)
                }
                HStack(spacing: 16) {
                    Fact(label: "Cards reviewed", value: session.reviewed.formatted(), symbol: ModuleID.rehearsal.symbol)
                    Fact(label: "Marked Again", value: session.missed.count.formatted(), symbol: "arrow.clockwise", color: .coral)
                    Fact(label: "Skipped turns", value: session.skipped.formatted(), symbol: "forward")
                }.panel()
                if !session.missed.isEmpty {
                    VStack(alignment: .leading, spacing: 13) {
                        Text("Worth another look").font(.system(size: 15, weight: .semibold))
                        ForEach(session.missed) { card in
                            Divider()
                            HStack(spacing: 14) {
                                RehearsalQuestion(prompt: card.prompt)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                                if let passage = card.prompt.passage {
                                    RehearsalSourceButton(passage: passage)
                                }
                                Button("Open card") { model.go(.rehearsal, id: card.id) }
                            }
                        }
                    }.panel()
                }
            }
        }
    }

    private func reveal(_ turn: RehearsalSession.Turn) {
        guard !revealed, session.current?.id == turn.id, valid, model.enabled(.rehearsal) else { return }
        model.tick()
        // If tick found another writer, the stamp gate will recheck the card
        // before showing any answer. Unrelated preference writes need no second Return.
        typing = false
        revealed = true
    }

    private func rate(_ plan: RehearsalCard.Plan, turn: RehearsalSession.Turn) {
        guard revealed, valid, model.enabled(.rehearsal) else { return }
        do {
            try session.rate(plan, turn: turn, using: RehearsalService(database: model.db))
            reset()
            model.reload()
        } catch { issue = error.localizedDescription; model.tick(); model.reload() }
    }

    private func undo() {
        guard model.enabled(.rehearsal) else { return }
        do {
            try session.undo(using: RehearsalService(database: model.db))
            reset()
            model.reload()
        } catch { issue = error.localizedDescription; model.reload() }
    }

    private func skip() { session.skip(); reset() }
    private func end() { reset(); done() }
    private func reset() {
        typing = false
        revealed = false
        attempt = ""
        checked = nil
        issue = nil
    }
}
