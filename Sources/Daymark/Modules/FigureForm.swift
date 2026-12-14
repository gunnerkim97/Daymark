import DaymarkCore
import SwiftUI

struct FigureForm: View {
    @EnvironmentObject private var desk: FigureDesk
    let item: FigureDesk.Presented

    var body: some View {
        Group {
            if let value = item.comparison {
                switch item.form {
                case .passages: FigureEditor(current: value)
                case .pair(let key):
                    if let row = value.row(key) { FigurePairPicker(value: value, row: row) }
                case .correct(let key):
                    if let row = value.row(key), let occurrence = row.draft {
                        FigureCorrection(value: value, row: row, item: occurrence)
                    }
                case .verify(let key):
                    if let row = value.row(key) { FigureDecisionForm(value: value, row: row) }
                case .duplicate: FigureEditor(current: value, reuse: true)
                case .recover: FigureRecovery(value: value)
                case .units: FigureUnitChoices(value: value)
                case .guide: FigureGuide()
                case .sample: FigureEditor(current: nil, sample: true)
                }
            } else {
                switch item.form {
                case .sample: FigureEditor(current: nil, sample: true)
                case .guide: FigureGuide()
                default: FigureEditor(current: nil)
                }
            }
        }
        .foregroundStyle(.ink).tint(.brand)
        .interactiveDismissDisabled()
    }
}

struct FigureSheet<Content: View, Actions: View>: View {
    @EnvironmentObject private var desk: FigureDesk
    @Environment(\.narrowPage) private var narrow
    let title: String
    var failure: String?
    var height: CGFloat = 470
    var width: CGFloat = 606
    var cancel = "Cancel"
    var onCancel: (() -> Void)?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title).font(.title2.weight(.semibold))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.circle").font(.callout)
                    .foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 11) {
                Spacer()
                Button(cancel) {
                    if let onCancel { onCancel() } else { desk.form = nil }
                }.keyboardShortcut(.cancelAction)
                actions()
            }
        }.padding(20)
        .frame(width: narrow ? min(524, width) : width, height: narrow ? min(452, height) : height)
        .background(.canvas)
    }
}

struct FigureUnitChoices: View {
    @EnvironmentObject private var desk: FigureDesk
    let value: FigureComparison
    @State private var chosen: Set<FigureUnit>
    @State private var error: String?

    init(value: FigureComparison) {
        self.value = value
        _chosen = State(initialValue: value.review.approvals)
    }

    private var choices: [FigureUnit] {
        FigureUnit.allCases.filter { value.translationChoices.contains($0) || value.review.approvals.contains($0) }
    }
    private var reopened: Int {
        let changed = value.review.approvals.symmetricDifference(chosen)
        return value.rows.filter { row in
            guard row.checked, let a = row.original?.amount, let b = row.draft?.amount,
                  let family = a.bridge(to: b) else { return false }
            return changed.contains(family)
        }.count
    }

    var body: some View {
        FigureSheet(title: "Count units", failure: error, height: 360, width: 502) {
            Text("Choose words that count the same kind of item in this review. Changing a unit reopens the checked pairs that use it.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 11) {
                ForEach(choices, id: \.self) { unit in
                    HStack {
                        Toggle(unit.translation ?? unit.base, isOn: Binding(get: { chosen.contains(unit) }, set: { selected in
                            if selected { chosen.insert(unit) } else { chosen.remove(unit) }
                        }))
                        Spacer()
                        if value.review.approvals.contains(unit) { InfoTag("Current", color: .tide, dense: true) }
                    }
                }
            }.panel(padding: 14)
            if reopened > 0 { Label("\(reopened) checks will reopen", systemImage: "arrow.uturn.left").foregroundStyle(.amber) }
            Text("Length and weight use fixed metric conversions.").font(.callout).foregroundStyle(.mutedInk)
        } actions: {
            Button("Apply units") {
                do {
                    var result = value
                    for unit in choices where chosen.contains(unit) != value.review.approvals.contains(unit) {
                        result = try result.approve(unit, enabled: chosen.contains(unit))
                    }
                    desk.apply(result, select: desk.selected, message: "Rechecked values with your chosen units.")
                } catch { self.error = error.localizedDescription }
            }.keyboardShortcut(.defaultAction).disabled(chosen == value.review.approvals)
        }
    }
}

struct FigureDecisionForm: View {
    @EnvironmentObject private var desk: FigureDesk
    let value: FigureComparison
    let row: FigureRow
    @State private var note = ""
    @State private var issue: String?

    var body: some View {
        FigureSheet(title: "Record a manual check", failure: issue, height: 396, width: 506) {
            HStack {
                InfoTag(row.state, symbol: row.icon, color: row.tint)
                Text(row.location).font(.callout).foregroundStyle(.mutedInk)
            }
            HStack {
                Text(verbatim: row.original?.literal ?? "Missing").foregroundStyle(.tide)
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                Text(verbatim: row.draft?.literal ?? "Missing").foregroundStyle(.brand)
            }.font(.headline).monospacedDigit()
            Text("Explain why you kept this wording. The arithmetic and any missing figure will remain visible.")
                .fixedSize(horizontal: false, vertical: true)
            FigureTextView(label: "Review note", identifier: "note", text: $note, editable: true)
                .frame(height: 96).modifier(FigureTextSurface())
        } actions: {
            Button("Keep with note") {
                do { desk.record(try value.check(row.id, note: note), at: row.id, message: "Manual check recorded in this comparison.") }
                catch { issue = error.localizedDescription }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

struct FigureRecovery: View {
    @EnvironmentObject private var desk: FigureDesk
    @EnvironmentObject private var model: Workspace
    let value: FigureComparison
    @State private var title = ""
    @State private var issue: String?
    var body: some View {
        FigureSheet(title: "Save a separate copy", failure: issue, height: 287, width: 482) {
            Text("Both passages, count units and decisions will be saved in a new private review. The other saved version remains unchanged.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("New review name", text: $title).textFieldStyle(.roundedBorder)
        } actions: {
            Button("Save a copy") {
                do {
                    let copy = try value.copy(title: title, retainDecisions: true)
                    try model.figureService.save(copy, replacing: nil)
                    desk.clear()
                    model.reload()
                    model.openFigures(copy.review.id)
                } catch { issue = error.localizedDescription }
            }.keyboardShortcut(.defaultAction)
        }
        .onAppear { title = String(value.review.title.prefix(102)) + " copy" }
    }
}

struct FigureGuide: View {
    var body: some View {
        FigureSheet(title: "Supported figures", height: 466, width: 542, cancel: "Done") {
            Group {
                Text("Numbers").font(.headline)
                Text("Use whole numbers with plain digits. Separate thousands with commas. Use explicit Korean groups such as 2만 5천 부, or a word such as 3 thousand copies.")
                Text("Units").font(.headline)
                Text("Length uses mm, cm, m and km. Weight uses g and kg. For counts, choose the equivalent words in this review.")
                TagFlow {
                    ForEach(FigureUnit.allCases.compactMap(\.translation), id: \.self) { choice in
                        InfoTag(choice, color: .tide)
                    }
                }
                Text("Check by hand").font(.headline)
                Text("Review decimals, signs, rates, ranges, dates, spelled-out numbers and unfamiliar units yourself. Values equal by arithmetic can still describe different things. Every repeated figure needs its own decision.")
            }.fixedSize(horizontal: false, vertical: true)
        } actions: {}
    }
}
