import DaymarkCore
import SwiftUI

struct FigureExcerptPicker: View {
    @EnvironmentObject private var model: Workspace
    let side: FigureSide
    let back: () -> Void
    let use: (String) -> Void
    @State private var origin: Origin?
    @State private var choices = [FigureSource]()
    @State private var selected: FigureSource.ID?
    @State private var selection: NSRange?
    @State private var issue: String?
    @State private var loading = false

    private enum Origin: String, CaseIterable, Identifiable {
        case writing = "Writing room", answer = "Task answers"
        var id: Self { self }
    }

    private var allowed: [Origin] {
        Origin.allCases.filter { source in
            switch source {
            case .writing: model.enabled(.writing)
            case .answer: model.enabled(.agents) && model.enabled(.tasks)
            }
        }
    }

    private var source: FigureSource? { choices.first { $0.id == selected } }
    private var preview: String? {
        guard let source, let selection else { return nil }
        return try? source.preview(selection)
    }

    var body: some View {
        FigureSheet(title: "Choose text for the \(side.key)", failure: issue, height: 524, width: 628,
                    cancel: "Back", onCancel: back) {
            if allowed.count > 1 {
                Picker("Source", selection: $origin) {
                    ForEach(allowed) { origin in Text(origin.rawValue).tag(Optional(origin)) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            if loading {
                ProgressView("Checking available passages")
            } else if choices.isEmpty {
                Label(origin == .answer ? "No eligible completed task answers." : "No available saved sections.",
                      systemImage: "doc.text.magnifyingglass")
            } else {
                Picker("From", selection: $selected) {
                    Text("Choose a source…").tag(FigureSource.ID?.none)
                    ForEach(choices) { option in
                        Text(verbatim: option.name).lineLimit(1).tag(Optional(option.id))
                    }
                }.onChange(of: selected) {
                    selection = nil
                    issue = nil
                }
                if let source {
                    FigureTextView(label: "Select a passage", identifier: "source", text: .constant(source.body),
                                   selection: $selection)
                        .frame(height: 128).modifier(FigureTextSurface()).id(source.id)
                    if let preview {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Selected text", systemImage: "text.quote").font(.headline).foregroundStyle(side.tint)
                            Text(verbatim: preview).fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 10)
                    } else if let selection, selection.length > 0 {
                        Text("Choose a shorter passage containing text.").foregroundStyle(.coral)
                    } else {
                        Text("Select the exact passage above using the mouse or Shift and the arrow keys.")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if origin == .answer {
                    Text("Choose up to 2,500 characters from an ordinary task answer. Replies with attached notes or private context are excluded.")
                }
                Text("This replaces the \(side.key) field. Saving the review keeps a separate copy even if you remove or change the source.")
            }.font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Replace \(side.key)") {
                guard let source, let selection, preview != nil else { return }
                do { use(try model.figureService.excerpt(source, selection: selection)) }
                catch { issue = error.localizedDescription }
            }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(preview == nil || loading)
        }.onAppear { origin = allowed.first }
            .task(id: origin) { await refresh() }
            .onChange(of: model.revision) { back() }
    }

    private func refresh() async {
        selected = nil
        selection = nil
        issue = nil
        choices = []
        guard let origin, allowed.contains(origin), model.enabled(.figures) else { return }
        loading = true
        let exclusions = model.items(MemoryPolicy.self).first?.exclusions ?? []
        let books = origin == .writing ? model.items(Manuscript.self) : []
        let runs = origin == .answer ? model.items(AgentRun.self) : []
        let tasks = origin == .answer ? model.items(WorkItem.self) : []
        let rows = await Task.detached(priority: .userInitiated) {
            var rows = [FigureSource]()
            for book in books {
                rows += book.draft.sections.compactMap { FigureSource(book: book, section: $0, exclusions: exclusions) }
            }
            let lookup = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
            for run in runs {
                guard let task = run.taskID.flatMap({ lookup[$0] }),
                      let source = FigureSource(answer: run, task: task, exclusions: exclusions) else { continue }
                rows.append(source)
            }
            return rows
        }.value
        guard !Task.isCancelled else { return }
        choices = rows
        loading = false
    }
}
