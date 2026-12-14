import DaymarkCore
import SwiftUI

struct BriefSheet<Content: View, Actions: View>: View {
    @EnvironmentObject private var desk: BriefDesk
    @Environment(\.narrowPage) private var compact
    let title: String
    var error: String?
    var height: CGFloat = 524
    var cancel = "Cancel"
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.weight(.semibold))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4).padding(.vertical, 4)
            }
            if let error { BriefNotice(error, symbol: "exclamationmark.circle", color: .coral) }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button(cancel) { desk.sheet = nil }.keyboardShortcut(.cancelAction)
                actions()
            }
        }
        .padding(22)
        .frame(width: compact ? 522 : 628, height: compact ? min(456, height) : height)
        .background(.canvas)
    }
}

struct BriefTextArea: View {
    let title: String
    let help: String
    @Binding var text: String
    var height: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold))
            TextEditor(text: $text)
                .font(.body).scrollContentBackground(.hidden)
                .padding(5).frame(height: height)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                .accessibilityLabel(title).accessibilityHint(help)
            if !help.isEmpty {
                Text(help).font(.callout).foregroundStyle(.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct BriefReviewEditor: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    @Environment(\.narrowPage) private var narrow
    let reading: BriefReading?
    @State private var title = ""
    @State private var requirements = ""
    @State private var deliveries = ""
    @State private var named = false
    @State private var local = ""
    @State private var linked = false
    @State private var manuscript: UUID?
    @State private var source: BriefSource?
    @State private var error: String?
    @State private var preview: BriefReview?
    @State private var checking = false
    @State private var keep = false
    @State private var checkpoint = ""
    @FocusState private var titleFocused: Bool

    init(reading: BriefReading?) {
        self.reading = reading
        _checkpoint = State(initialValue: reading.map { "Draft \($0.review.draftNumber)" } ?? "")
        _local = State(initialValue: reading?.review.draft.localText ?? "")
        _linked = State(initialValue: reading?.review.draft.source != nil)
        _manuscript = State(initialValue: reading?.review.draft.source?.manuscript)
        if reading?.text != nil { _source = State(initialValue: reading?.review.draft.source) }
    }

    private var allowed: Bool { model.briefPolicy.canLink }
    private var draft: BriefDraft? {
        if !linked { return .written(local) }
        guard allowed, let source, let book = model.item(Manuscript.self, id: source.manuscript),
              book.revision == source.revision, let part = book.draft.section(source.section),
              model.briefPolicy.permits(book, section: part) else { return nil }
        return .section(source)
    }
    private var filled: Bool {
        if reading != nil { return true }
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !requirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (!named || !deliveries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        BriefSheet(title: reading == nil ? "New brief" : "Edit draft", error: error, height: 610) {
            if let preview, let reading {
                revision(preview, current: reading)
            } else {
                if reading == nil {
                    TextField("Brief title", text: $title).textFieldStyle(.roundedBorder).focused($titleFocused)
                        .accessibilityLabel("Brief title")
                    BriefRequirementList(lines: $requirements, names: $deliveries, named: $named)
                }
                if allowed || linked {
                    Picker("Draft source", selection: $linked) {
                        Text("Local draft").tag(false)
                        Text("Writing room").tag(true).disabled(!allowed)
                    }.pickerStyle(.segmented).fixedSize()
                }
                if linked {
                    BriefSourcePicker(manuscript: $manuscript, source: $source)
                } else {
                    BriefTextArea(title: "Working draft", help: "Paste your text or add it later.", text: $local,
                                  height: reading == nil ? (narrow ? 94 : 126) : 258)
                    BriefNotice(reading == nil
                                ? "Briefs are private. Local drafts and questions stay in this workspace and full backups."
                                : "Saving replaces the previous draft. Save a version from the brief menu first if you want to keep it.",
                                symbol: "lock")
                }
            }
        } actions: {
            if preview != nil {
                Button("Keep editing") { preview = nil; error = nil }
            }
            Button(reading == nil ? "Create brief" : (preview == nil ? "Review revision" : "Save revision")) {
                submit()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!filled || draft == nil || checking)
            .help("Command Return")
        }
        .onAppear { if reading == nil { titleFocused = true } }
    }

    private func revision(_ next: BriefReview, current: BriefReading) -> some View {
        let survived = next.requirements.filter { $0.passage != nil }.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review draft \(next.draftNumber)").font(.headline)
                Spacer()
                InfoTag("Replaces draft \(current.review.draftNumber)", color: .writingInk)
            }
            VStack(spacing: 9) {
                stat("Links retained", survived)
                stat("Links to replace", max(0, current.review.requirements.filter { $0.passage != nil }.count - survived))
                stat("Checks reopened", current.review.requirements.filter { $0.check != nil }.count)
            }.panel(padding: 14)
            BriefRevisionImpact(current: current, proposal: next)
            BriefNotice("Every check reopens. Only unique wording on identical lines can keep its link. Changing sources removes every link.")
            if current.review.draft.localText != nil {
                Toggle("Keep a copy of the current draft", isOn: $keep).toggleStyle(.checkbox)
                if keep {
                    TextField("Version name", text: $checkpoint).textFieldStyle(.roundedBorder)
                    BriefNotice("Keep the entire previous text here and in full backups. Remove it later in Versions.", symbol: "lock")
                } else {
                    BriefNotice("The current draft will be replaced. Only versions you already saved remain available.",
                                symbol: "exclamationmark.circle", color: .amber)
                }
            }
            if let text = next.draft.localText {
                Text(verbatim: text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
            } else if let source = next.draft.source, draft?.source == source,
                      let book = model.item(Manuscript.self, id: source.manuscript),
                      let section = book.draft.section(source.section) {
                BriefSourcePreview(book: book, section: section)
            } else {
                BriefNotice("The selected section changed. Choose a current section.", color: .amber)
            }
        }
    }

    private func stat(_ label: String, _ count: Int) -> some View {
        HStack { Text(label); Spacer(); Text(count.formatted()).fontWeight(.semibold).monospacedDigit() }
    }

    private func submit() {
        guard let draft, !checking else { return }
        error = nil
        if let reading, preview == nil {
            checking = true
            Task {
                defer { checking = false }
                do {
                    let next = try await Task.detached(priority: .userInitiated) { try reading.applying(.draft(draft)) }.value
                    guard next.draft == self.draft,
                          next.draft.localText?.utf8.elementsEqual(local.utf8) ?? true else { return }
                    preview = next
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        do {
            let updated: BriefReading
            if let reading, let preview {
                guard preview.draft == draft, preview.draft.localText?.utf8.elementsEqual(local.utf8) ?? true else {
                    throw DaymarkError("Review your latest edits before saving.")
                }
                updated = try model.briefService.replace(reading, with: draft, keepAs: keep ? checkpoint : nil)
            } else {
                let rows = try BriefReview.expand(requirements, deliverables: named ? deliveries : "")
                updated = try model.briefService.create(BriefReview(title: title, draft: draft, requirements: rows))
            }
            desk.sheet = nil
            model.reload()
            model.showBrief(updated.id)
        } catch { self.error = error.localizedDescription }
    }
}

struct BriefRequirementList: View {
    @Binding var lines: String
    @Binding var names: String
    @Binding var named: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            BriefTextArea(title: "Requirements", help: "Use one line per requirement. Pasted checklist marks are ignored.",
                          text: $lines, height: 84)
            HStack {
                Toggle("Repeat for named deliveries", isOn: $named).toggleStyle(.checkbox)
                Spacer()
                if let expanded = try? BriefReview.expand(lines, deliverables: named ? names : ""), !named || !names.isEmpty {
                    InfoTag(expanded.count == 1 ? "1 requirement" : "\(expanded.count) requirements", color: .writingInk)
                }
            }
            if named {
                BriefTextArea(title: "Delivery names", help: "One per line. Each delivery gets its own set of requirements.",
                              text: $names, height: 64)
            }
        }
    }
}
