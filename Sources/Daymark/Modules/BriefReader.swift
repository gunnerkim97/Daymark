import SwiftUI
import DaymarkCore

struct BriefReader: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    let row: BriefReading.Row
    @State private var selection: NSRange?
    @State private var suggestions = [BriefExcerpt]()
    @State private var preview: BriefReading.Row?
    @State private var failure: String?
    @State private var pending: NSRange?
    @State private var focus: UUID?

    private var item: BriefRequirement { row.requirement }
    private var position: Int { reading.rows.firstIndex { $0.id == row.id } ?? 0 }
    private var original: Bool { row.passage != nil && selection == row.passage?.range }
    private var ready: Bool { preview?.passage?.range == selection && selection != nil && !original }

    var body: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 12) {
                toolbar
                PageScroll {
                    VStack(alignment: .leading, spacing: 12) {
                        title
                        if let text = reading.text {
                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                BriefNotice("Add your draft to begin selecting passages.")
                                Button("Edit draft") { desk.open(.draft, reading: reading) }
                                evidenceLookup
                            } else if area.size.width >= 815 {
                                HStack(alignment: .top, spacing: 13) {
                                    draft(text, height: max(300, area.size.height - 260))
                                    review.frame(width: min(374, area.size.width * 0.41))
                                }
                            } else {
                                draft(text, height: min(307, max(170, area.size.height * 0.35)))
                                review
                            }
                        } else {
                            BriefSourceNotice(reading: reading)
                        }
                    }.padding(.vertical, 3)
                }
            }
        }
        .onAppear { selection = row.passage?.range }
        .onChange(of: reading.review.revision) {
            selection = row.passage?.range
            pending = nil
        }
        .onChange(of: selection, initial: true) { compare() }
        .task(id: reading.review.revision) {
            suggestions = []
            guard reading.text != nil else { return }
            let job = Task.detached(priority: .userInitiated) { [reading, id = row.id] in
                reading.suggestions(for: id)
            }
            let values = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { suggestions = values }
        }
        .confirmationDialog("Use this passage?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { span in
            Button("Link and reopen affected checks") { link(span) }
        } message: { _ in
            Text("Replacing a checked link removes its check. Other checks covering the same wording will also reopen.")
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            Button("Brief", systemImage: "chevron.left") { model.showBrief(reading.id) }
                .buttonStyle(.plain)
            Spacer(minLength: 0)
            IconButton("Previous requirement", "chevron.up") { step(-1) }.disabled(position == 0)
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Text("\(position + 1) of \(reading.rows.count)").monospacedDigit().font(.callout)
                .foregroundStyle(.mutedInk).lineLimit(1)
            IconButton("Next requirement", "chevron.down") { step(1) }.disabled(position + 1 == reading.rows.count)
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Spacer(minLength: 0)
            if original {
                if row.check != nil {
                    Button("Reopen") {
                        model.applyBriefChange(reading, .reopen(row.id), notice: "Check reopened")
                    }
                } else {
                    Button("Check passage", systemImage: "checkmark") { desk.open(.check(row.id), reading: reading) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            } else {
                Button(row.passage == nil ? "Link selection" : "Replace link", systemImage: "link") {
                    guard ready, let selection else { return }
                    if preview?.shared == true || row.check != nil { pending = selection }
                    else { link(selection) }
                }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!ready)
            }
        }
    }

    private func step(_ direction: Int) {
        let next = position + direction
        guard reading.rows.indices.contains(next) else { return }
        model.selectRequirement(reading.rows[next].id, in: reading.id)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: item.text).font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                InfoTag(row.verdict.label, symbol: row.verdict.icon, color: row.verdict.color)
            }
            TagFlow {
                InfoTag(reading.review.title, color: .writingInk)
                if !item.deliverable.isEmpty { InfoTag(item.deliverable, color: .brand) }
                if let change = item.change { InfoTag(change.label, color: .mutedInk) }
            }
            HStack(spacing: 14) {
                Button(item.question == nil ? "Draft a question" : "Edit question", systemImage: "bubble.left") {
                    desk.open(.question(item.id), reading: reading)
                }
                Button("Edit requirement") { desk.open(.edit(item.id), reading: reading) }
                Spacer(minLength: 2)
                if row.passage != nil {
                    Button("Unlink…", role: .destructive) { desk.open(.clearLink(item.id), reading: reading) }
                }
            }.buttonStyle(.link).font(.callout)
            if let question = item.question {
                Text(verbatim: question).font(.callout).foregroundStyle(.mutedInk).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.panel(padding: 14)
    }

    private func draft(_ text: String, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("Draft \(reading.review.draftNumber)").font(.headline)
                Spacer(minLength: 0)
                if let current = row.passage {
                    Button("Show link") { selection = current.range }
                }
                IconButton("Focus draft (Option Command L)", "character.cursor.ibeam") { focus = UUID() }
                    .keyboardShortcut("l", modifiers: [.option, .command])
                Button("Edit draft") { desk.open(.draft, reading: reading) }
            }
            BriefPassageView(text: text, highlights: reading.rows.compactMap(\.passage?.range),
                             current: row.passage?.range, selection: $selection, focus: focus)
                .frame(height: height)
                .background(Color.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
            Text("Select exact wording. Linked text is tinted and this link is underlined.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(original ? "Linked passage" : "Selection").font(.headline)
                    Spacer()
                    if let link = (original ? row : preview)?.passage {
                        InfoTag(link.location, color: .mutedInk, dense: true)
                    }
                }
                if let failure {
                    BriefNotice(failure, symbol: "exclamationmark.circle", color: .amber)
                } else if let value = original ? row : preview, let link = value.passage,
                          let quote = reading.quote(link) {
                    Text(verbatim: quote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    BriefPassageWarnings(row: value)
                    if let check = value.check {
                        Divider()
                        InfoTag("Checked \(check.checkedAt.formatted(date: .abbreviated, time: .shortened))",
                                symbol: "checkmark.circle.fill", color: .good)
                        if !check.note.isEmpty { Text(verbatim: check.note).font(.callout).textSelection(.enabled) }
                    } else {
                        Text(original ? "Read the passage, then check it yourself." : "Linking saves this range. Checking is a separate step.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    BriefNotice("Select text in the draft or inspect a suggestion below. Use Shift and the arrow keys to refine a selection.")
                }
            }.panel(padding: 14)
            evidenceLookup
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Possible matches").font(.headline)
                    BriefNotice("Local wording clues only. Select a match to see it in context.")
                    ForEach(suggestions) { value in
                        Divider()
                        Button { selection = value.range } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                TagFlow {
                                    InfoTag("Line \(value.line)", color: .mutedInk, dense: true)
                                    ForEach(value.hints, id: \.self) { hint in
                                        InfoTag(hint.label, color: hint == .copy ? .amber : .tide, dense: true)
                                    }
                                }
                                Text(verbatim: value.text).font(.callout).multilineTextAlignment(.leading)
                                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.panel(padding: 14)
            }
        }
    }

    @ViewBuilder private var evidenceLookup: some View {
        if row.passage == nil, reading.text != nil, model.enabled(.memory), model.enabled(.projects),
           let settings = model.memoryPolicy, settings.enabled, settings.providers.contains(.projects) {
            BriefEvidencePanel(shelf: model.memoryShelf, reading: reading, item: item) { selection = $0 }
        }
    }

    private func compare() {
        failure = nil
        preview = nil
        guard let selection, !original else { return }
        do { preview = try reading.selection(selection, for: item.id) }
        catch { failure = error.localizedDescription }
    }

    private func link(_ range: NSRange) {
        guard selection == range else { return }
        model.applyBriefChange(reading, .link(row.id, range: range), notice: "Passage linked. Review it before checking.")
    }
}

struct BriefPassageWarnings: View {
    let row: BriefReading.Row
    var body: some View {
        if row.shared {
            BriefNotice("This wording also supports another requirement.", symbol: "square.on.square", color: .amber)
        }
        if row.passage?.copied == true {
            BriefNotice("The passage repeats the request. Look for the work it asks for.", symbol: "doc.on.doc", color: .amber)
        }
        if row.passage?.repeated == true {
            BriefNotice("These words occur more than once. Verify the selected position.", symbol: "text.magnifyingglass", color: .amber)
        }
    }
}
