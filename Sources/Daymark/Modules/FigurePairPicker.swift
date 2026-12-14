import DaymarkCore
import SwiftUI

struct FigurePairPicker: View {
    @EnvironmentObject private var desk: FigureDesk
    let value: FigureComparison
    @State private var original: NSRange?
    @State private var draft: NSRange?
    @State private var failure: String?

    init(value: FigureComparison, row: FigureRow) {
        self.value = value
        _original = State(initialValue: row.original?.range)
        _draft = State(initialValue: row.draft?.range)
    }

    private var source: FigureOccurrence? { original.flatMap(value.original.occurrence(at:)) }
    private var target: FigureOccurrence? { draft.flatMap(value.draft.occurrence(at:)) }

    var body: some View {
        FigureSheet(title: "Match two occurrences", failure: failure, height: 479, width: 660) {
            Text("Select one underlined figure in each passage. Use the arrows to move between figures in reading order.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 15) {
                FigureClausePicker(side: .original, text: value.original, selection: $original)
                FigureClausePicker(side: .draft, text: value.draft, selection: $draft)
            }
            Text("Choosing a pair may move other suggestions. Existing decisions stay in place.")
                .fixedSize(horizontal: false, vertical: true).font(.callout).foregroundStyle(.mutedInk)
        } actions: {
            Button("Use this pair") {
                guard let source, let target else { return }
                do {
                    let next = try value.pair(original: source.id, draft: target.id)
                    desk.apply(next, select: .init(original: source.id, draft: target.id),
                               message: "Paired these figures. Check the reading before confirming.")
                } catch { failure = error.localizedDescription }
            }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(source == nil || target == nil)
        }.onChange(of: original) { failure = nil }.onChange(of: draft) { failure = nil }
    }
}

private struct FigureClausePicker: View {
    let side: FigureSide
    let text: FigurePassage
    @Binding var selection: NSRange?
    private var selected: FigureOccurrence? { selection.flatMap(text.occurrence(at:)) }
    private var modifiers: EventModifiers { side == .original ? [.command, .option] : [.command, .option, .shift] }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(side.rawValue).font(.headline).foregroundStyle(side.tint)
                Spacer(minLength: 0)
                arrow(-1)
                Text("\((selected?.id ?? -1) + 1) of \(text.items.count)")
                    .font(.callout).monospacedDigit()
                arrow(1)
            }
            FigureTextView(label: side.rawValue, identifier: "pair." + side.key,
                           text: .constant(text.text), highlights: text.items.map(\.range),
                           current: selected?.range, selection: $selection)
                .frame(height: 152).modifier(FigureTextSurface())
            if let item = selected {
                HStack(spacing: 6) {
                    InfoTag("Line \(item.line)", color: side.tint, dense: true)
                    Text(verbatim: item.literal).fontWeight(.medium).monospacedDigit().lineLimit(2)
                }
                if let amount = item.amount {
                    if amount.arithmetic != item.literal {
                        Text(verbatim: amount.arithmetic).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                } else {
                    Text("Check manually").font(.callout).foregroundStyle(.iris)
                }
            } else {
                Text(text.items.isEmpty ? "No figures here" : "Choose a single figure")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func arrow(_ step: Int) -> some View {
        let index = (selected?.id ?? (step < 0 ? text.items.count : -1)) + step
        let label = (step < 0 ? "Previous" : "Next") + " \(side.key) figure"
        return Button {
            guard text.items.indices.contains(index) else { return }
            selection = text.items[index].range
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
        }.disabled(!text.items.indices.contains(index)).controlSize(.small)
            .accessibilityLabel(label).help(label)
            .keyboardShortcut(step < 0 ? .leftArrow : .rightArrow, modifiers: modifiers)
    }
}
