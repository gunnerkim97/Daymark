import SwiftUI
import DaymarkCore

struct TransformRuleList: View {
    var choose: (TransformRule) -> Void
    @EnvironmentObject private var model: Workspace
    @State private var sharing: TransformRule?
    @State private var deleting: TransformRule?
    @State private var renaming: TransformRule?
    @State private var query = ""

    var body: some View {
        let rules = model.items(TransformRule.self)
        let visible = rules.filter { rule in
            query.isEmpty || rule.name.localizedCaseInsensitiveContains(query) ||
                rule.pattern.fields.contains { $0.column.localizedCaseInsensitiveContains(query) }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Saved rules").font(.system(size: 15, weight: .semibold))
                InfoTag(rules.count.formatted(), color: .iris, dense: true)
                Spacer()
                if rules.count > 4 || !query.isEmpty {
                    TextField("Find a rule or column", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 224)
                }
            }
            if visible.isEmpty {
                Text(rules.isEmpty ? "Save a pattern from the results to use it again with a different table." : "No matching rules.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(visible) { rule in
                        if rule.id != visible.first?.id { Divider() }
                        HStack(alignment: .center, spacing: 12) {
                            TransformRuleGlyph(count: rule.pattern.fields.count)
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(verbatim: rule.name).fontWeight(.semibold).lineLimit(1).help(rule.name)
                                    if rule.shared {
                                        InfoTag("Shared", symbol: "eye", color: .iris, dense: true).fixedSize()
                                    }
                                }
                                TransformTokens(pattern: rule.pattern)
                            }
                            Spacer(minLength: 8)
                            Button("Use rule…") { choose(rule) }.fixedSize().help("Choose new rows for \(rule.name)")
                            Menu {
                                Button("Rename…", systemImage: "pencil") { renaming = rule }
                                if rule.shared {
                                    Button("Revoke tool access", systemImage: "eye.slash") {
                                        change(rule, to: rule.privateCopy, message: "Tool access revoked")
                                    }
                                } else {
                                    Button("Share with tools…", systemImage: "eye") { sharing = rule }
                                }
                                Divider()
                                Button("Delete rule…", systemImage: "trash", role: .destructive) { deleting = rule }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.system(size: 15))
                            }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden).accessibilityLabel("Options for \(rule.name)")
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .sheet(item: $sharing) { TransformSharing(rule: $0) }
            .sheet(item: $renaming) { TransformNaming(pattern: $0.pattern, rule: $0) }
            .confirmationDialog("Delete this saved rule?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), titleVisibility: .visible, presenting: deleting) { rule in
                Button("Delete rule", role: .destructive) { change(rule, to: nil, message: "Rule deleted") }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("The current session and exported files stay unchanged.") }
    }

    private func change(_ before: TransformRule, to after: TransformRule?, message: String) {
        do { try model.changeTransform(before, to: after, message: message) }
        catch { model.reload(); model.report(error) }
    }
}

struct TransformNaming: View {
    let pattern: TransformPattern
    var rule: TransformRule?
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var issue: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(rule == nil ? "Save rule" : "Rename rule").font(.title3.weight(.semibold))
            TextField("Rule name", text: $name).focused($focused).textFieldStyle(.roundedBorder).controlSize(.large)
            TransformTokens(pattern: pattern)
            Text(rule?.shared == true
                 ? "The new name will also be visible to clients with access to the shared rule."
                 : "Only the name and pattern are saved. Source rows and one-time edits stay in this session.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 445).foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onAppear { name = rule?.name ?? ""; focused = true }
    }

    private func save() {
        var next = rule ?? TransformRule(name: name, pattern: pattern)
        next.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try model.changeTransform(rule, to: next, message: rule == nil ? "Rule saved privately" : "Rule renamed")
            dismiss()
        } catch { model.reload(); issue = error.localizedDescription }
    }
}

struct TransformSharing: View {
    let rule: TransformRule
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Share this rule with tools?").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: rule.name).fontWeight(.semibold).lineLimit(2)
                TransformTokens(pattern: rule.pattern)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
            Text("Clients with transform access can read this name and the pattern, including column names. They can apply it to rows they supply. Your input, results and corrections stay private.")
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Text("Revoke access from Saved rules. Clients can keep earlier copies.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let issue { Text(issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Share rule") {
                    do {
                        var next = rule
                        next.shared = true
                        try model.changeTransform(rule, to: next, message: "Rule shared with tools")
                        dismiss()
                    } catch { model.reload(); issue = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 445).foregroundStyle(.ink).background(.canvas).tint(.brand)
    }
}
