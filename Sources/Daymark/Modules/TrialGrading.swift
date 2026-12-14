import AppKit
import DaymarkCore
import SwiftUI

/// The parent handles saved revisions and navigation. The form has no
/// candidate keys, model identifiers, trial title, source metadata or usage.
struct TrialGradingSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var trial: BlindTrial
    @State private var caseID: UUID
    @State private var issue: String?

    init(_ trial: BlindTrial, caseID: UUID) {
        _trial = State(initialValue: trial)
        _caseID = State(initialValue: caseID)
    }

    var body: some View {
        Group {
            if model.enabled(.trials), let pair = try? model.trialService.pair(trial, caseID: caseID) {
                TrialGradeForm(pair: pair, issue: issue, cancel: { dismiss() }, save: save).id(caseID)
            } else {
                VStack(spacing: 12) {
                    EmptyPanel("Pair unavailable", symbol: "eye.slash",
                               message: "The trial or an answer changed. Return to the case list to review its status.")
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }.padding(18).frame(width: 558, height: 492).navigationTitle("Blind review")
    }

    private func save(_ grade: TrialGrade?) {
        do {
            let oldGrade = trial.grade(for: caseID)
            let saved = try model.trialService.grade(grade, caseID: caseID, in: trial)
            let report = try model.trialService.report(saved)
            model.reload()
            if grade != nil, oldGrade == nil, let next = report.cases(.outcome(.ready)).first {
                trial = saved
                caseID = next.id
                issue = nil
            } else {
                dismiss()
                model.go(.trials, id: saved.id)
            }
        } catch { model.reload(); issue = error.localizedDescription }
    }
}

struct TrialGradeForm: View {
    private enum Mark: String, CaseIterable { case unset = "–", pass = "Pass", fail = "Fail" }
    let pair: BlindPair
    let issue: String?
    let cancel: () -> Void
    let save: (TrialGrade?) -> Void
    @State private var a: [Mark]
    @State private var b: [Mark]
    @State private var criticalA: Bool
    @State private var criticalB: Bool
    @FocusState private var atStart: Bool
    @AccessibilityFocusState private var readingTitle: Bool

    init(pair: BlindPair, issue: String?, cancel: @escaping () -> Void, save: @escaping (TrialGrade?) -> Void) {
        self.pair = pair
        self.issue = issue
        self.cancel = cancel
        self.save = save
        let old: (TrialScore, TrialScore)?
        if case .scored(let x, let y) = pair.grade { old = (x, y) }
        else { old = nil }
        func marks(_ value: TrialScore?) -> [Mark] {
            guard let value, value.passed.count == pair.checks.count else { return Array(repeating: .unset, count: pair.checks.count) }
            return value.passed.map { $0 ? .pass : .fail }
        }
        _a = State(initialValue: marks(old?.0))
        _b = State(initialValue: marks(old?.1))
        _criticalA = State(initialValue: old?.0.criticalError == true)
        _criticalB = State(initialValue: old?.1.criticalError == true)
    }

    private var grade: TrialGrade? {
        guard !a.contains(.unset), !b.contains(.unset) else { return nil }
        return .scored(a: TrialScore(a.map { $0 == .pass }, criticalError: criticalA),
                       b: TrialScore(b.map { $0 == .pass }, criticalError: criticalB))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Case \(pair.index + 1)", systemImage: "eye.slash")
                    .font(.title3.weight(.semibold)).foregroundStyle(.iris)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel("Blind review, case \(pair.index + 1)")
                    .focusable().focused($atStart).accessibilityFocused($readingTitle)
                Spacer()
                if pair.grade == nil && pair.previous == nil { Text("Sides vary by case").font(.callout).foregroundStyle(.mutedInk) }
                if let previous = pair.previous {
                    Button("Restore prior") { save(previous) }
                        .help("Apply the most recent different grade again. The history keeps both judgments.")
                }
                if let previous = pair.grade {
                    InfoTag(previous == .abstain ? "Abstained" : (previous == .identified ? "Identity shown" : "Previously scored"),
                            color: .mutedInk)
                    Button("Clear grade") { save(nil) }
                        .help("Return this case to the review queue. Earlier marks stay in its history.")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: pair.input).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Test input, \(pair.input)")
                    if let reference = pair.expectation, !reference.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Expected behavior").font(.callout).fontWeight(.medium).foregroundStyle(.tide)
                            Text(verbatim: reference).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    }
                    HStack(alignment: .top, spacing: 10) {
                        answer("A", pair.a)
                        answer("B", pair.b)
                    }
                    scoring
                }.padding(3)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.coral) }
            Divider()
            HStack {
                Button("Abstain") { save(.abstain) }.keyboardShortcut("k", modifiers: [.command, .shift])
                    .help("Skip a pair you cannot judge. Exclude it from scores.")
                Button("Flag identity leak") { save(.identified) }.keyboardShortcut("e", modifiers: [.command, .shift])
                    .help("An answer gives away its source. Exclude this pair from scores.")
                Spacer()
                Button("Close") { cancel() }.keyboardShortcut(.cancelAction)
                    .help("Leave without saving this grade")
                Button("Save grade") { if let grade { save(grade) } }
                    .disabled(grade == nil).keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { atStart = true; readingTitle = true }
    }

    private func answer(_ side: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Answer \(side)").font(.headline).foregroundStyle(.iris).accessibilityHidden(true)
            TrialAnswerText(side: side, text: text).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    private var scoring: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Checks").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Text("Answer A").frame(width: 128)
                Text("Answer B").frame(width: 128)
            }.font(.callout).foregroundStyle(.mutedInk)
            ForEach(pair.checks.indices, id: \.self) { i in
                let check = pair.checks[i]
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: check.question).fixedSize(horizontal: false, vertical: true)
                        if check.required { InfoTag("Required", color: .iris, dense: true) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    mark("A", check, $a[i])
                    mark("B", check, $b[i])
                }
                Divider()
            }
            HStack {
                Text("Critical error").frame(maxWidth: .infinity, alignment: .leading)
                critical("A", $criticalA)
                critical("B", $criticalB)
            }
            Text("One point for each pass. A critical error or required miss disqualifies that answer. Equal eligible scores tie.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let verdict = grade?.verdict(pair.checks) {
                InfoTag(verdict.label, color: verdict == .neither ? .coral : .iris)
            } else {
                Text("Mark both answers on every check or choose a reason to skip.")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
        }
    }

    private func mark(_ side: String, _ check: TrialCheck, _ value: Binding<Mark>) -> some View {
        Picker("Answer \(side), \(check.question)", selection: value) {
            ForEach(Mark.allCases, id: \.self) { mark in
                Text(mark.rawValue).tag(mark).accessibilityLabel(mark == .unset ? "Unmarked" : mark.rawValue)
            }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 128)
            .accessibilityLabel("Answer \(side), \(check.required ? "required" : "optional"), \(check.question)")
    }

    private func critical(_ side: String, _ value: Binding<Bool>) -> some View {
        Toggle("Disqualify", isOn: value).frame(width: 128)
            .accessibilityLabel("Critical error in answer \(side)")
    }
}

/// Plain AppKit text gives each answer one explicit accessible name and
/// value. There is no markdown, link detection or source-specific menu.
private struct TrialAnswerText: NSViewRepresentable {
    let side: String
    let text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.isSelectable = false
        field.isEditable = false
        field.maximumNumberOfLines = 0
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.textColor = NSColor(Color.ink)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityElement(true)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.setAccessibilityLabel("Answer \(side)")
        field.setAccessibilityValue(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let cell = nsView.cell else { return nil }
        let bounds = NSRect(x: 0, y: 0, width: width, height: 2_000_000)
        return CGSize(width: width, height: ceil(cell.cellSize(forBounds: bounds).height))
    }
}
