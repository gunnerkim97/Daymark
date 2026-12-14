import DaymarkCore
import SwiftUI

struct FigureEditor: View {
    @EnvironmentObject private var desk: FigureDesk
    @EnvironmentObject private var model: Workspace
    let current: FigureComparison?
    let reuse: Bool
    let sample: Bool
    @State private var title: String
    @State private var original: String
    @State private var draft: String
    @State private var issue: String?
    @State private var working = false
    @State private var taking: FigureSide?
    @State private var focusOriginal: UUID?
    @State private var focusDraft: UUID?

    init(current: FigureComparison?, sample: Bool = false, reuse: Bool = false) {
        self.current = current
        self.sample = sample
        self.reuse = reuse
        let previous = reuse ? nil : current
        _title = State(initialValue: sample ? "Print order" : (previous?.review.title ?? ""))
        _original = State(initialValue: sample ? "초판 2만 5천 부\n재판 3,000부\n선반 너비 80 cm" : (previous?.original.text ?? ""))
        _draft = State(initialValue: sample ? "First printing 2,500 copies\nReprint 3,000 copies\nShelf width 800 mm" : (previous?.draft.text ?? ""))
    }

    private var heading: String {
        if sample { return "Try a print order" }
        if reuse { return "Start with these count units" }
        return current == nil ? "Compare two passages" : "Edit passages"
    }

    var body: some View {
        if let taking {
            FigureExcerptPicker(side: taking, back: { self.taking = nil }) { excerpt in
                switch taking {
                case .original: original = excerpt
                case .draft: draft = excerpt
                }
                self.taking = nil
            }
        } else {
            FigureSheet(title: heading, failure: issue, height: 512, width: 668) {
                TextField("Review name", text: $title).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Review name")
                HStack(alignment: .top, spacing: 14) {
                    passage(.original, text: $original)
                    passage(.draft, text: $draft)
                }
                if let current, !current.review.approvals.isEmpty {
                    TagFlow {
                        ForEach(FigureUnit.allCases.filter { current.review.approvals.contains($0) }, id: \.self) { unit in
                            InfoTag(unit.translation ?? unit.base, color: .tide)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    if sample {
                        Text("Compare the sample, then approve 부 and copies to see the shortfall in the first printing.")
                    } else if reuse {
                        Text("Only the chosen units carry over. The new review starts with no decisions.")
                    } else if current != nil {
                        Text("Changes clear the pairings and notes on edited lines. Repeated lines may need another check.")
                    } else {
                        Text("Put one fact on each line. Pairings start in reading order. You can match clauses yourself.")
                    }
                    Label("Only Save keeps a local copy. No translation or external requests.", systemImage: "lock")
                        .font(.callout).foregroundStyle(.mutedInk)
                }.fixedSize(horizontal: false, vertical: true)
            } actions: {
                if working { ProgressView().controlSize(.small) }
                Button(current != nil && !reuse ? "Recheck" : "Compare") { compare() }
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                    .disabled(working)
            }
            .disabled(working)
        }
    }

    private func passage(_ side: FigureSide, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    if side == .original { focusOriginal = UUID() } else { focusDraft = UUID() }
                } label: {
                    Label(side.rawValue, systemImage: side.icon).font(.headline).foregroundStyle(side.tint)
                }.buttonStyle(.plain).help("Focus the \(side.key) passage")
                    .keyboardShortcut(side == .original ? "1" : "2", modifiers: [.command, .option])
                Spacer(minLength: 4)
                if model.enabled(.writing) || (model.enabled(.agents) && model.enabled(.tasks)) {
                    Button("Excerpt…") { taking = side }
                        .controlSize(.small).help("Select a passage from a saved local source")
                        .accessibilityLabel("Choose a local passage for the \(side.key)")
                }
            }
            FigureTextView(label: side.rawValue, identifier: side.key, text: text, editable: true,
                           focus: side == .original ? focusOriginal : focusDraft)
                .frame(height: 167).modifier(FigureTextSurface())
            if text.wrappedValue.utf16.count > 10_000 {
                Text("\(text.wrappedValue.utf16.count) of 12,000 UTF-16 units")
                    .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity)
    }

    private func compare() {
        guard !working else { return }
        working = true
        issue = nil
        let ticket = desk.form?.id
        Task { @MainActor [current, reuse, original, draft, title] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    guard let current else { return try FigureComparison(title: title, original: original, draft: draft) }
                    let source = reuse ? try current.copy(title: title) : current
                    return try source.revise(title: title, original: original, draft: draft)
                }
            }.value
            working = false
            guard model.enabled(.figures), ticket == desk.form?.id else { return }
            switch result {
            case .success(let value):
                if let current, !reuse {
                    let reopened = current.counts.checked - value.counts.checked
                    desk.apply(value, message: reopened > 0 ? "Reopened \(reopened) after the edit." : "Compared the updated passages.")
                } else {
                    desk.begin(value, in: model)
                }
            case .failure(let error):
                issue = error.localizedDescription
            }
        }
    }
}

enum FigureSide: String {
    case original = "Original", draft = "Draft"

    var key: String { rawValue.lowercased() }
    var tint: Color { self == .original ? .tide : .brand }
    var icon: String { self == .original ? "doc.text" : "pencil" }
}
