import DaymarkCore
import SwiftUI

struct TrialEditor: View {
    enum Tab: String, CaseIterable { case setup = "Setup", cases = "Cases" }
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private let original: BlindTrial?
    @State private var plan: TrialPlan
    @State private var index: Int
    @State private var tab: Tab
    @State private var issue: String?
    @State private var removeCase = false
    @State private var removed: (TrialCase, Int)?
    @State private var instructions = false
    @State private var copying: PlaybookCopy?
    @FocusState private var titleFocused: Bool

    private struct PlaybookCopy: Identifiable {
        let id: TrialArm
        let playbook: Playbook
    }

    init(_ plan: TrialPlan, replacing original: BlindTrial? = nil, index: Int? = nil) {
        self.original = original
        _plan = State(initialValue: plan)
        _index = State(initialValue: index ?? 0)
        _tab = State(initialValue: index == nil ? .setup : .cases)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(original == nil ? "New trial" : "Edit draft").font(.title2.weight(.semibold))
                Spacer()
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if tab == .setup { setup }
                    else if plan.cases.indices.contains(index) { cases }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
            }.id(tab)
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Label("No model calls", systemImage: "lock").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if tab == .setup {
                    Button("Enter cases") { tab = .cases }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Setup") { tab = .setup }
                    Button("Save draft") { save() }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(19).frame(width: 550, height: 486)
            .onAppear { titleFocused = tab == .setup }
            .onChange(of: plan) { issue = nil }
            .onChange(of: tab) { issue = nil }
            .confirmationDialog("Remove this case and both answers?", isPresented: $removeCase) {
                Button("Remove case", role: .destructive) {
                    guard plan.cases.count > 1, plan.cases.indices.contains(index) else { return }
                    removed = (plan.cases[index], index)
                    let old = index
                    index = max(0, index - 1)
                    plan.cases.remove(at: old)
                }
            }
            .confirmationDialog("Copy the playbook into this trial?", isPresented: Binding(
                get: { copying != nil }, set: { if !$0 { copying = nil } }), presenting: copying) { value in
                Button("Copy and replace candidate") {
                    guard model.enabled(.agents),
                          (try? PlaybookStore(database: model.db).get(value.playbook.id)) == value.playbook else {
                        issue = "This playbook changed. Choose it again."
                        return
                    }
                    plan[value.id] = TrialCandidate(copying: value.playbook)
                    instructions = true
                }
            } message: { value in
                Text("Copy “\(value.playbook.title)” and its role and instructions as a private snapshot. This replaces the \(value.id.label.lowercased()) definition. The copy stays here if the playbook changes or is deleted.")
            }
    }

    @ViewBuilder private var setup: some View {
        TextField("Trial name", text: $plan.title).textFieldStyle(.roundedBorder).focused($titleFocused)
        VStack(alignment: .leading, spacing: 9) {
            Text("What changed?").font(.headline)
            candidate(.baseline)
            candidate(.challenger)
            DisclosureGroup("Instructions or version details", isExpanded: $instructions) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Record the exact prompt or model version. Copying a playbook makes an independent snapshot.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    ForEach(TrialArm.allCases, id: \.self) { arm in
                        Text(arm.label).fontWeight(.medium)
                        TrialTextBox(title: "\(arm.label) instructions", text: $plan[arm].instructions, height: 70)
                    }
                }.padding(.vertical, 6)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("How will you judge?").font(.headline)
                Spacer()
                Button("Add check", systemImage: "plus") { plan.checks.append(.init()) }
                    .disabled(plan.checks.count >= TrialPlan.checkLimit)
            }
            ForEach(plan.checks.indices, id: \.self) { i in
                HStack {
                    TextField("A yes or no question", text: $plan.checks[i].question)
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Check \(i + 1)")
                    Toggle("Required", isOn: $plan.checks[i].required)
                        .accessibilityLabel("Check \(i + 1) is required")
                    IconButton("Remove check \(i + 1)", "minus.circle") {
                        if plan.checks.indices.contains(i) { plan.checks.remove(at: i) }
                    }.disabled(plan.checks.count == 1)
                }
            }
            Text("Each pass earns one point. Missing a required check disqualifies the answer. Use neutral wording so checks and inputs give no clues.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func candidate(_ arm: TrialArm) -> some View {
        HStack {
            Text(arm.label).frame(width: 76, alignment: .leading).foregroundStyle(.mutedInk)
            TextField("Name or version", text: $plan[arm].name)
                .textFieldStyle(.roundedBorder).accessibilityLabel("\(arm.label) name")
            if model.enabled(.agents) {
                let books = model.items(Playbook.self)
                Menu("Copy playbook") {
                    if !books.isEmpty {
                        Section("Saved") { playbooks(books, arm: arm) }
                    }
                    Section("Starters") { playbooks(Playbook.examples, arm: arm) }
                }.fixedSize().accessibilityLabel("Copy playbook for \(arm.label.lowercased())")
            }
        }
    }

    private func playbooks(_ books: [Playbook], arm: TrialArm) -> some View {
        ForEach(books) { book in
            Button(book.title) { copying = PlaybookCopy(id: arm, playbook: book) }
        }
    }

    @ViewBuilder private var cases: some View {
        HStack(spacing: 6) {
            Picker("Case", selection: $index) {
                ForEach(plan.cases.indices, id: \.self) { i in
                    Text("Case \(i + 1)").tag(i)
                }
            }.labelsHidden().frame(width: 94)
            IconButton("Previous case", "chevron.left") { index -= 1 }.disabled(index == 0)
            IconButton("Next case", "chevron.right") { index += 1 }.disabled(index + 1 >= plan.cases.count)
            Spacer()
            if let removed, plan.cases.count < TrialPlan.caseLimit {
                Button("Restore") {
                    let slot = min(plan.cases.count, removed.1)
                    plan.cases.insert(removed.0, at: slot)
                    index = slot
                    self.removed = nil
                }.help("Restore the last removed case")
            }
            Button("Add case", systemImage: "plus") {
                plan.cases.append(.init())
                index = plan.cases.count - 1
            }.disabled(plan.cases.count >= TrialPlan.caseLimit).keyboardShortcut("a", modifiers: [.command, .shift])
            IconButton("Remove case", "trash") { removeCase = true }.disabled(plan.cases.count <= 1)
        }
        let row = plan.cases[index]
        VStack(alignment: .leading, spacing: 6) {
            Text("Same input for both candidates").font(.headline)
            TrialTextBox(title: "Case input", text: $plan.cases[index].input, height: 58)
            DisclosureGroup(row.expectation == nil ? "Add expected behavior" : "Expected behavior supplied") {
                TrialTextBox(title: "Expected behavior", text: Binding(
                    get: { plan.cases.indices.contains(index) ? plan.cases[index].expectation ?? "" : "" },
                    set: { text in
                        if plan.cases.indices.contains(index) { plan.cases[index].expectation = text.isEmpty ? nil : text }
                    }), height: 62)
                Text("A reference for the judge. Keep names and version clues out.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            Text("Blank means missing. Re-enter answers after changing the input or candidate.")
                .foregroundStyle(.mutedInk).font(.callout)
        }.id(row.id)
        HStack(alignment: .top, spacing: 12) {
            ForEach(TrialArm.allCases, id: \.self) { arm in
                TrialAnswerEditor(arm: arm, candidate: plan[arm], input: row.input,
                                  answer: $plan.cases[index][arm])
            }
        }.id(row.id)
    }

    private func save() {
        do {
            try model.saveTrial(plan, replacing: original)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct TrialTextBox: View {
    let title: String
    @Binding var text: String
    let height: CGFloat

    var body: some View {
        TextEditor(text: $text).font(.body)
            .scrollContentBackground(.hidden).padding(5)
            .frame(height: height)
            .background(.paper, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(.line))
            .accessibilityLabel(title)
    }
}

private struct TrialAnswerEditor: View {
    @EnvironmentObject private var model: Workspace
    let arm: TrialArm
    let candidate: TrialCandidate
    let input: String
    @Binding var answer: TrialAnswer?
    @State private var choosing = false
    @State private var replacing: TrialAnswer?

    private var paste: Binding<String> {
        .init(get: {
            if case .supplied(let text, _) = answer?.source { return text }
            return ""
        }, set: { text in
            answer = text.isEmpty ? nil : .supplied(text, input: input, candidate: candidate)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(arm.label).font(.callout).foregroundStyle(.mutedInk)
            Text(verbatim: candidate.name.isEmpty ? "Name in Setup" : candidate.name)
                .fontWeight(.medium).lineLimit(1)
            Group {
                if let answer, !answer.matches(input, candidate: candidate) {
                    warning("Input or version changed. Clear this answer to replace it.")
                } else if case .run(let ref) = answer?.source {
                    if model.enabled(.agents), let run = try? model.trialService.source(ref) {
                        VStack(alignment: .leading, spacing: 5) {
                            InfoTag("Linked run", symbol: "link", color: .good)
                            Text(verbatim: run.title).lineLimit(2)
                            Text(verbatim: run.agent).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else { warning("Source unavailable. Clear to replace it.") }
                } else if answer?.source == .failed {
                    warning("Failed run")
                } else {
                    TrialTextBox(title: "\(arm.label) answer", text: paste, height: 88)
                }
            }.frame(height: 88)
            HStack(spacing: 8) {
                if model.enabled(.agents) {
                    Button("Choose run…") { choosing = true }
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || candidate.name.isEmpty)
                        .accessibilityLabel("Choose \(arm.label.lowercased()) run")
                }
                Spacer(minLength: 1)
                if let answer {
                    Button("Clear") { replacing = answer; self.answer = nil }
                        .accessibilityLabel("Clear \(arm.label.lowercased()) answer")
                } else if let replacing {
                    Button("Restore") { answer = replacing; self.replacing = nil }
                } else {
                    Button("Failed") { answer = .failed(input: input, candidate: candidate) }
                        .disabled(input.isEmpty || candidate.name.isEmpty)
                        .accessibilityLabel("Mark \(arm.label.lowercased()) failed")
                }
            }.controlSize(.small)
            if case .supplied(_, let usage?) = answer?.source {
                Text(usage.totalTokens.map { "\($0) tokens recorded. Editing clears usage." } ?? "Editing clears reported usage.")
                    .font(.caption).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .sheet(isPresented: $choosing) {
                TrialRunPicker(arm: arm, candidate: candidate, input: input) { replacement in
                    replacing = answer
                    answer = replacement
                }
            }
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
