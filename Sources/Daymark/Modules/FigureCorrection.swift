import DaymarkCore
import SwiftUI

struct FigureCorrection: View {
    @EnvironmentObject private var desk: FigureDesk
    let value: FigureComparison
    let row: FigureRow
    let item: FigureOccurrence
    @State private var replacement: String
    @State private var issue: String?
    @State private var comparing = false

    init(value: FigureComparison, row: FigureRow, item: FigureOccurrence) {
        self.value = value
        self.row = row
        self.item = item
        _replacement = State(initialValue: item.literal)
    }

    var body: some View {
        FigureSheet(title: "Correct this occurrence", failure: issue, height: 432, width: 532) {
            if let original = row.original {
                context("Original", item: original, passage: value.original, tint: .tide)
            }
            context("Draft", item: item, passage: value.draft, tint: .brand)
            VStack(alignment: .leading, spacing: 6) {
                Text("Replace the underlined text with").font(.headline)
                TextField("Corrected figure and unit", text: $replacement)
                    .textFieldStyle(.roundedBorder).monospacedDigit()
                    .accessibilityLabel("Corrected figure and unit")
            }
            Text("Only this occurrence will change. Pairings and notes on the edited line will reopen. An identical line may also need another check.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } actions: {
            if comparing { ProgressView().controlSize(.small) }
            Button("Replace and recheck") { replace() }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(item.literal.utf8.elementsEqual(replacement.utf8))
        }.disabled(comparing)
    }

    private func context(_ name: String, item: FigureOccurrence, passage: FigurePassage, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Text(name).font(.headline)
                InfoTag("Line \(item.line)", color: tint, dense: true)
                Spacer()
                if let amount = item.amount {
                    Text(verbatim: amount.formatted).fontWeight(.medium).monospacedDigit().foregroundStyle(tint)
                }
            }
            FigureContext(text: passage, item: item, tint: tint)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
    }

    private func replace() {
        guard !comparing else { return }
        guard !replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !replacement.contains(where: \.isNewline) else {
            issue = "Use Edit passages to remove a figure or replace a full line."
            return
        }
        comparing = true
        issue = nil
        let ticket = desk.form?.id
        Task { @MainActor [value, item, replacement] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    let text = try value.draft.replacing(item, with: replacement)
                    return try value.revise(title: value.review.title, original: value.original.text, draft: text)
                }
            }.value
            comparing = false
            guard desk.form?.id == ticket else { return }
            switch result {
            case .success(let next):
                let span = NSRange(location: item.range.location, length: replacement.utf16.count)
                let occurrence = next.draft.occurrence(at: span)
                let address = occurrence.flatMap { target in next.rows.first { $0.id.draft == target.id }?.id }
                let reopened = value.counts.checked - next.counts.checked
                let message = reopened == 0 ? "Draft updated. Check the new pairing." : "Updated this line and reopened \(reopened)."
                desk.apply(next, select: address, message: message)
            case .failure(let error):
                issue = error.localizedDescription
            }
        }
    }
}
