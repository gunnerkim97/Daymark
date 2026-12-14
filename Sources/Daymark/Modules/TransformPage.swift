import DaymarkCore
import SwiftUI

struct TransformPage: View {
    @EnvironmentObject private var model: Workspace
    var body: some View { TransformWorkArea(session: model.transformSession) }
}

private struct TransformWorkArea: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: TransformSession
    @State private var rules = false
    @State private var replaceWithSample = false
    @State private var clearing = false
    @State private var composing = false
    @State private var naming = false

    var body: some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 12) {
                if session.input != nil { toolbar }
                PageScroll {
                    VStack(alignment: .leading, spacing: 15) {
                        if rules || session.input == nil {
                            if session.input == nil { welcome(width: area.size.width) }
                            TransformRuleList { rule in
                                session.request = TransformRequest(rule: rule)
                            }
                        } else if let input = session.input {
                            if let issue = session.error {
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: "exclamationmark.circle")
                                    Text(issue).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }.foregroundStyle(.coral).panel(padding: 13)
                            }
                            if let pattern = session.pattern, let result = session.report {
                                resultPanel(pattern)
                                TransformResults(session: session, source: input.source, result: result, pattern: pattern, width: area.size.width)
                                    .id(pattern)
                            } else if let solver = session.question {
                                TransformChoices(session: session, source: input.source, search: solver)
                            } else {
                                TransformExample(session: session, source: input.source, compose: { composing = true })
                                    .id(input.source.id)
                                TransformSourceRows(session: session, source: input.source, width: area.size.width)
                                    .id(input.source.id)
                            }
                        }
                    }.padding(.bottom, 10).disabled(session.working)
                }.id(viewID)
            }
        }.sheet(item: $session.request) { TransformInputSheet($0) }
            .sheet(isPresented: $composing) {
                if let input = session.input { TransformComposer(session: session, source: input.source) }
            }
            .sheet(isPresented: $naming) {
                if let pattern = session.pattern { TransformNaming(pattern: pattern) }
            }
            .confirmationDialog("Clear the current rows and one-time edits?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Clear session", role: .destructive) { session.clear() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Saved rules and exported files stay in place.") }
            .confirmationDialog("Replace the current session with the example?", isPresented: $replaceWithSample, titleVisibility: .visible) {
                Button("Replace session", role: .destructive) { rules = false; session.sample() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This clears your current rows and one-time edits.") }
            .onChange(of: model.location, initial: true) { _, location in route(location) }
            .onChange(of: session.input?.source.id) { _, _ in rules = false }
            .onChange(of: session.request?.id) { _, id in if id != nil { rules = false } }
    }

    private var viewID: String {
        if rules { return "saved" }
        guard let input = session.input else { return "intro" }
        let root = input.source.id.uuidString
        if session.pattern != nil { return root + "result" }
        return root + String(session.choices.count)
    }

    private func route(_ location: Location) {
        guard location.page == .transforms, model.enabled(.transforms) else { return }
        if let id = location.id {
            model.location = Location(page: .transforms)
            if let rule = model.item(TransformRule.self, id: id) { session.request = TransformRequest(rule: rule) }
            else { model.toast("That saved rule is no longer available") }
            return
        }
        switch location.section {
        case .transformPaste: session.request = TransformRequest()
        case .transformSample:
            if session.input == nil { session.sample() }
            else { replaceWithSample = true }
        case .transformTable(let id, let revision):
            if model.enabled(.tables), let book = model.item(TableWorkbook.self, id: id),
               let version = book.all.first(where: { $0.id == revision }) {
                session.request = TransformRequest(table: book, revision: version)
            } else { model.toast("This Table Lab version is unavailable") }
        default: return
        }
        model.location = Location(page: .transforms)
    }

    private var toolbar: some View {
        ModuleToolbar {
            if rules {
                Button("Current session", systemImage: "chevron.left") { rules = false }
            } else if let input = session.input {
                Text(verbatim: input.title).font(.headline).lineLimit(1).help(input.title)
                InfoTag(input.source.rows.count == 1 ? "1 row" : "\(input.source.rows.count) rows",
                        symbol: "tablecells", color: .tide).fixedSize()
            }
            Spacer(minLength: 0)
            if session.working {
                ProgressView().controlSize(.small)
                Button("Stop") { session.cancel() }
            } else {
                if !rules && !model.items(TransformRule.self).isEmpty {
                    Button("Saved rules", systemImage: "tray.full") { rules = true }.fixedSize()
                }
                Button("New input…", systemImage: "plus") { session.request = TransformRequest() }
                    .keyboardShortcut("n", modifiers: [.command, .option]).fixedSize()
                Menu {
                    Button("Try example", systemImage: "wand.and.rays") { replaceWithSample = true }
                    Divider()
                    Button("Clear session…", systemImage: "trash", role: .destructive) { clearing = true }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15))
                }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden).accessibilityLabel("Session options")
            }
        }
    }

    private func resultPanel(_ pattern: TransformPattern) -> some View {
        let saved = model.items(TransformRule.self).first { $0.pattern == pattern }
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Button { session.back() } label: {
                    Label(session.choices.isEmpty ? "Example" : "Choices", systemImage: "chevron.left")
                }.buttonStyle(.plain).foregroundStyle(.brand).fixedSize()
                Divider().frame(height: 15)
                Text(saved?.name ?? "Column rule").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    .help(saved?.name ?? "Column rule")
                Spacer(minLength: 2)
                Button("Edit rule…", systemImage: "pencil") { composing = true }.fixedSize()
                Button(saved == nil ? "Save rule…" : "Save as…", systemImage: "square.and.arrow.down") { naming = true }
                    .keyboardShortcut("s", modifiers: .command).fixedSize()
            }
            TransformTokens(pattern: pattern)
            if !session.correction.isEmpty {
                Text("One-time edits stay with these rows when you change the rule.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func welcome(width: CGFloat) -> some View {
        HStack(spacing: 26) {
            VStack(alignment: .leading, spacing: 13) {
                Text("Format a column by example").font(.system(size: 20, weight: .semibold))
                Text("Paste a table and show Daymark one finished label. If different rules fit, choose the result you want on a second row.")
                    .lineSpacing(2).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 486, alignment: .leading)
                HStack(spacing: 10) {
                    Button("Choose rows…", systemImage: "plus") { session.request = TransformRequest() }
                        .keyboardShortcut("n", modifiers: [.command, .option]).buttonStyle(TransformAction())
                    Button("Try example", systemImage: "wand.and.rays") { session.sample() }
                }.padding(.top, 4)
            }
            Spacer(minLength: 0)
            if width >= 725 { TransformIllustration().padding(.trailing, 18) }
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}

struct TransformExample: View {
    @ObservedObject var session: TransformSession
    let source: TableSource
    let compose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Show one finished label").font(.system(size: 15, weight: .semibold))
                InfoTag("Record \(session.record)", color: .iris)
                Spacer(minLength: 2)
                Button("Build by hand…", systemImage: "slider.horizontal.3", action: compose).fixedSize()
            }
            Text("Type a result or select values to append them. Try names, initials, email parts or a change of case.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            TransformCells(source: source, record: session.record) { value in
                session.example += value
                focused = true
            }
            HStack(spacing: 10) {
                TextField("Combine up to four fields with spaces or punctuation", text: $session.example)
                    .focused($focused).controlSize(.large).textFieldStyle(.roundedBorder)
                    .disableAutocorrection(true).onSubmit { if !session.example.isEmpty { session.learn() } }
                Button("Find rules", systemImage: "wand.and.rays") { session.learn() }
                    .buttonStyle(TransformAction()).fixedSize().disabled(session.example.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            if !session.correction.isEmpty {
                Text("One-time edits are kept for these rows.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onAppear { focused = true }
    }
}

private struct TransformCells: View {
    let source: TableSource
    let record: Int
    var highlighted: Set<String> = []
    var append: ((String) -> Void)?
    @State private var expanded = false

    private var compactFields: [Int] {
        let all = source.columns.indices
        guard all.count > 6 else { return Array(all) }
        let relevant = all.filter { highlighted.contains(source.columns[$0]) }
        let first = relevant.isEmpty ? Array(all) : relevant
        return Array(first.prefix(6))
    }

    var body: some View {
        let row = source.rows[record - 2]
        let compact = compactFields
        let columns = expanded ? Array(source.columns.indices) : compact
        return TagFlow(gap: 8) {
            ForEach(columns, id: \.self) { index in
                let cell = row[index]
                let name = source.columns[index]
                let display = VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: name).foregroundStyle(.mutedInk).font(.callout)
                    Text(verbatim: cell.isEmpty ? "Empty" : String(cell.prefix(100))).fontWeight(.medium).monospacedDigit()
                        .foregroundStyle(cell.isEmpty ? Color.mutedInk : .ink)
                }.lineLimit(1).frame(minWidth: 76, maxWidth: 190, alignment: .leading)
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                    .help(name + "\n" + String(cell.prefix(500)))
                if let append {
                    Button { append(cell) } label: { display }.buttonStyle(.plain)
                        .disabled(cell.isEmpty || cell.utf8.count > 2048)
                        .accessibilityHint("Append to your example")
                } else { display }
            }
            if compact.count < source.columns.count {
                Button(expanded ? "Show fewer fields" : "Show all \(source.columns.count) fields",
                       systemImage: expanded ? "chevron.up" : "chevron.down") { expanded.toggle() }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(.brand)
                    .padding(.horizontal, 8).frame(height: 53)
            }
        }
    }
}

struct TransformChoices: View {
    @ObservedObject var session: TransformSession
    let source: TableSource
    let search: TransformInference
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    back.fixedSize()
                    Divider().frame(height: 15)
                    example.fixedSize()
                    Spacer()
                    total.fixedSize()
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack { back; Spacer(); total }
                    example
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
            VStack(alignment: .leading, spacing: 14) {
                if let question = search.question, !showAll {
                    HStack {
                        Text("Which result do you want?").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        InfoTag("Record \(question.record)", color: .tide)
                    }
                    TransformCells(source: source, record: question.record,
                                   highlighted: Set(search.patterns.flatMap { $0.fields.map(\.column) }))
                    Divider()
                    ForEach(question.choices) { choice in
                        choiceRow(choice)
                    }
                    Button("Choose the exact rule instead") { showAll = true }
                        .buttonStyle(.plain).foregroundStyle(.brand)
                } else {
                    Text("Choose the exact rule").font(.system(size: 16, weight: .semibold))
                    Text(search.question == nil ?
                         "The complete examples give the same answer. Select the fields to use when the values change." :
                            "Every rule below produces your example. Check the fields before applying one.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    ForEach(search.patterns.indices, id: \.self) { i in
                        let pattern = search.patterns[i]
                        Button { session.use(pattern) } label: {
                            HStack(spacing: 12) {
                                TransformTokens(pattern: pattern, showSpaces: true)
                                Spacer(minLength: 2)
                                Image(systemName: "arrow.right").foregroundStyle(.brand)
                            }.padding(13).background(.canvas, in: RoundedRectangle(cornerRadius: 11))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("Apply this rule to the table")
                    }
                    if search.question != nil {
                        Button("Return to example choices") { showAll = false }.buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
        }
    }

    private var back: some View {
        Button { session.back() } label: {
            Label(session.choices.count > 1 ? "Previous choice" : "Change example", systemImage: "chevron.left")
        }.buttonStyle(.plain).foregroundStyle(.brand)
    }

    private var total: some View {
        InfoTag("\(search.patterns.count) matching rules", symbol: "wand.and.rays", color: .iris)
    }

    private var example: some View {
        HStack(spacing: 10) {
            Text("Example").font(.callout).foregroundStyle(.mutedInk)
            Text(verbatim: session.example).fontWeight(.semibold).monospacedDigit().lineLimit(2)
                .help(session.example)
        }
    }

    private func choiceRow(_ choice: TransformInference.Choice) -> some View {
        Button { session.answer(choice) } label: {
            HStack(spacing: 12) {
                let label = Text(verbatim: choice.text).font(.system(size: 16, weight: .semibold))
                    .monospacedDigit().multilineTextAlignment(.leading)
                if choice.patterns.count == 1, let rule = choice.patterns.first {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 20) {
                            label.fixedSize().frame(minWidth: 113, alignment: .leading)
                            TransformTokens(pattern: rule).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            label.fixedSize(horizontal: false, vertical: true)
                            TransformTokens(pattern: rule)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        label.fixedSize(horizontal: false, vertical: true)
                        Text("\(choice.patterns.count) rules produce this value").font(.callout).foregroundStyle(.mutedInk)
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "arrow.right.circle").font(.system(size: 19)).foregroundStyle(.brand)
            }.padding(.horizontal, 15).padding(.vertical, 13)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Use this result for the selected record")
    }
}
