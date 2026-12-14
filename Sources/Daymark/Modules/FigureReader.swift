import DaymarkCore
import SwiftUI

struct FigureReader: View {
    @EnvironmentObject private var desk: FigureDesk
    @Environment(\.narrowPage) private var narrow
    let value: FigureComparison
    let row: FigureRow
    let shown: [FigureRow]
    @State private var discardNote = false

    private var index: Int { shown.firstIndex { $0.id == row.id } ?? 0 }
    private var label: String {
        if row.checked { return "Reopen" }
        if !row.hasPair { return "Keep unpaired…" }
        if row.result.isDifferent { return "Keep difference…" }
        return row.needsNote ? "Check by hand…" : "Confirm pair"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Button { move(by: -1) } label: { Image(systemName: "chevron.left") }
                    .disabled(index == 0).help("Previous figure").accessibilityLabel("Previous figure")
                    .keyboardShortcut(.upArrow, modifiers: [.option, .command])
                Text("\(index + 1) of \(shown.count)").fontWeight(.medium).monospacedDigit()
                    .accessibilityLabel("Figure \(index + 1) of \(shown.count)")
                Button { move(by: 1) } label: { Image(systemName: "chevron.right") }
                    .disabled(index + 1 >= shown.count).help("Next figure").accessibilityLabel("Next figure")
                    .keyboardShortcut(.downArrow, modifiers: [.option, .command])
                Spacer(minLength: 0)
                if !row.checked {
                    Menu("Pairing") {
                        if !row.explicit || !row.hasPair {
                            Button("Match occurrences…") { desk.open(.pair(row.id), using: value) }
                        }
                        if row.hasPair {
                            Button("Separate both figures") { separate() }
                        }
                        if row.explicit {
                            Button("Return to reading order") { release() }
                        }
                    }.fixedSize()
                }
                Button(label) {
                    if row.checked && !row.note.isEmpty { discardNote = true }
                    else { verify() }
                }
                    .keyboardShortcut(.return, modifiers: [.command]).buttonStyle(.borderedProminent)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    result
                    HStack(alignment: .top, spacing: 12) {
                        FigureExcerpt(title: "Original", text: value.original, item: row.original,
                                      tint: .tide, edit: nil)
                        FigureExcerpt(title: "Draft", text: value.draft, item: row.draft, tint: .brand) {
                            desk.open(.correct(row.id), using: value)
                        }
                    }
                    if !row.note.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Your review note", systemImage: "note.text").font(.headline)
                            Text(verbatim: row.note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).panel()
                    }
                    if !row.checked, !row.alternatives.isEmpty || row.repeated {
                        alternatives
                    }
                    Text("The arithmetic checks quantities only. Confirm that both clauses describe the same thing.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 2)
            }.id(row.id)
        }
        .alert("Reopen this decision?", isPresented: $discardNote) {
            Button("Cancel", role: .cancel) {}
            Button("Reopen and clear note", role: .destructive) { verify() }
        } message: {
            Text("Reopening this figure removes your review note. The pairing stays in place.")
        }
    }

    private func move(by delta: Int) {
        guard shown.indices.contains(index + delta) else { return }
        desk.selected = shown[index + delta].id
        desk.notice = nil
    }

    private func separate() {
        do {
            let next = try value.separate(row.id)
            desk.apply(next, select: .init(original: row.id.original, draft: nil),
                       message: "Each figure now needs a counterpart or a note.")
        } catch { desk.failure = error.localizedDescription }
    }

    private func release() {
        do {
            let next = try value.release(row.id)
            desk.apply(next, message: "Unlinked figures have returned to reading order.")
        } catch { desk.failure = error.localizedDescription }
    }

    private func verify() {
        do {
            if row.checked {
                desk.record(try value.reopen(row.id), at: row.id, message: "Reopened this occurrence.")
            } else if row.needsNote {
                desk.open(.verify(row.id), using: value)
            } else {
                let next = try value.check(row.id)
                desk.record(next, at: row.id, message: "Pair confirmed. Save to keep this review.")
            }
        } catch { desk.failure = error.localizedDescription }
    }

    @ViewBuilder private var result: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TagFlow {
                    InfoTag(row.state, symbol: row.icon, color: row.tint)
                    if !row.checked && row.hasPair {
                        InfoTag(row.explicit ? "Paired by you" : "Suggested by order", color: .mutedInk)
                    }
                    if row.repeated { InfoTag("Repeated figure", color: .amber) }
                    if !row.alternatives.isEmpty && row.result.isDifferent { InfoTag("Check order", color: .amber) }
                }
                Spacer(minLength: 0)
            }
            switch row.result {
            case .approval(let unit):
                HStack {
                    Text("Do these words count the same thing in this review?")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(unit.translation ?? "Check units") { desk.open(.units, using: value) }
                }
            case .unitMismatch:
                Text("These units measure different things. Check the wording and pair the right occurrences.")
                    .fixedSize(horizontal: false, vertical: true)
            case .manual:
                Text("Check the notation in context before recording a decision.").fixedSize(horizontal: false, vertical: true)
                Button("Supported figures…") { desk.open(.guide) }
            case .missing:
                Text("This occurrence has no counterpart. Match it by hand or record why it stands alone.")
                    .fixedSize(horizontal: false, vertical: true)
            case .different(let unit, let short, let delta):
                Text("\(short ? "Draft is short by" : "Draft is over by") \(FigureAmount.format(delta)) \(unit.base)")
                    .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                measurements
            case .same:
                Text("Same quantity").font(.system(size: 18, weight: .semibold))
                measurements
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: narrow ? 14 : 18)
    }

    @ViewBuilder private var measurements: some View {
        if let a = row.original?.amount, let b = row.draft?.amount {
            let peak = max(a.value, b.value)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                bar("Original", a, maximum: peak, color: .tide)
                bar("Draft", b, maximum: peak, color: .brand)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bar(_ label: String, _ amount: FigureAmount, maximum: UInt64, color: Color) -> some View {
        GridRow {
            Text(label).font(.callout).foregroundStyle(.mutedInk)
            GeometryReader { bounds in
                let fraction = maximum == 0 ? 0 : CGFloat(amount.value) / CGFloat(maximum)
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.08))
                    Capsule().fill(color).frame(width: bounds.size.width * fraction)
                }
            }.frame(minWidth: 34).frame(height: 7).accessibilityHidden(true)
            Text(verbatim: amount.formatted).font(.callout.weight(.medium)).monospacedDigit()
                .fixedSize().gridColumnAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    private var alternatives: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(row.repeated ? "Check which occurrence belongs here" : "Did two figures change places?",
                  systemImage: "arrow.left.arrow.right").font(.headline)
            if row.alternatives.isEmpty {
                Text("This quantity appears more than once. Check both lines carefully.")
            } else {
                Text("Other draft occurrences with the same value as the original").foregroundStyle(.mutedInk)
                ForEach(row.alternatives.prefix(3), id: \.self) { i in
                    let item = value.draft.items[i]
                    HStack(spacing: 10) {
                        Text("Line \(item.line)").font(.callout.weight(.medium)).monospacedDigit()
                            .frame(width: 72, alignment: .trailing)
                        FigureContext(text: value.draft, item: item, tint: .brand).lineLimit(2)
                    }
                }
            }
            if !row.explicit || !row.hasPair {
                Button("Match occurrences…") { desk.open(.pair(row.id), using: value) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }
}

struct FigureExcerpt: View {
    let title: String
    let text: FigurePassage
    let item: FigureOccurrence?
    let tint: Color
    let edit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer(minLength: 3)
                if let item {
                    Text("Line \(item.line)").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
            if let item {
                FigureContext(text: text, item: item, tint: tint).textSelection(.enabled)
                if let amount = item.amount, amount.arithmetic != item.literal {
                    Divider()
                    Text(verbatim: amount.arithmetic).font(.callout.weight(.medium)).monospacedDigit()
                        .foregroundStyle(tint).textSelection(.enabled)
                } else if let caution = item.caution {
                    Divider()
                    Text(caution.explanation).font(.callout).foregroundStyle(.mutedInk)
                }
                if let edit {
                    Button("Edit figure…", systemImage: "pencil", action: edit)
                        .keyboardShortcut("e", modifiers: [.option, .command])
                }
            } else {
                Text("No matching figure").foregroundStyle(.mutedInk)
            }
        }.fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .topLeading).panel(padding: 14)
    }
}

struct FigureContext: View {
    let text: FigurePassage
    let item: FigureOccurrence
    let tint: Color

    var body: some View {
        if let selected = Range(item.range, in: text.text) {
            let prefix = text.text[..<selected.lowerBound].suffix(81)
            let before = prefix.reversed().prefix(while: { !$0.isNewline }).reversed()
            let after = text.text[selected.upperBound...].prefix(81).prefix(while: { !$0.isNewline })
            // Bound surrounding context but keep the entire literal, including arbitrary Unicode.
            let leading = before.count > 80 ? "…" + String(before.suffix(80)) : String(before)
            let trailing = after.count > 80 ? String(after.prefix(80)) + "…" : String(after)
            (Text(verbatim: leading) + Text(verbatim: item.literal).bold().underline().foregroundColor(tint)
                + Text(verbatim: trailing)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
