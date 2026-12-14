import AppKit
import DaymarkCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PaperReturnComposer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var stock: PaperChecklist.Stock
    @State private var picked = [WorkItem]()
    @State private var list = Source.day
    @State private var search = ""
    @State private var proof: PaperReturnProof?
    @State private var kept: Bool
    @State private var document: PaperReturnDocument?
    @State private var image: NSImage?
    @State private var zoom = false
    @State private var message: String?
    @State private var saved = false
    @State private var generation = UUID()
    private enum Source { case day, all, picked }
    private struct ListKey: Equatable, Sendable {
        let date: Date
        let revision: Int
        let disabled: Set<ModuleID>
        let all: Bool
    }
    @State private var loaded: (key: ListKey, rows: [WorkItem])?

    init(day: Date, initial: [WorkItem] = []) {
        _date = State(initialValue: day)
        _picked = State(initialValue: initial)
        _list = State(initialValue: initial.isEmpty ? .day : .picked)
        _stock = State(initialValue: .a4)
        _kept = State(initialValue: false)
    }

    init(proof: PaperReturnProof) {
        _date = State(initialValue: proof.page.day)
        _stock = State(initialValue: proof.page.stock)
        _proof = State(initialValue: proof)
        _kept = State(initialValue: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            Divider()
            if let proof {
                preview(proof)
            } else {
                choose
            }
            if let message {
                Label(message, systemImage: saved ? "checkmark.circle" : "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.callout).foregroundStyle(saved ? Color.tide : .amber)
                    .padding(.horizontal, 18).padding(.vertical, 8)
            }
            Divider()
            actions.padding(.horizontal, 18).padding(.vertical, 12)
        }.frame(width: 538, height: 466)
            .background(.canvas)
            .task(id: generation) { await render() }
            .task(id: listKey) { await loadList() }
            .onChange(of: model.revision, initial: true) { _, _ in validate() }
            .onChange(of: model.prefs.disabled) { _, _ in validate() }
    }

    private var top: some View {
        HStack(spacing: 10) {
            if proof != nil && !kept {
                IconButton("Back to tasks", "chevron.left") { resetProof() }
            }
            Text(proof == nil ? "Choose tasks" : kept ? "Print checklist" : "Review the page")
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            if let proof {
                InfoTag(proof.page.label, symbol: "viewfinder", color: .tide)
                IconButton(zoom ? "Show whole page" : "Read at full size",
                           zoom ? "minus.magnifyingglass" : "plus.magnifyingglass") { zoom.toggle() }
                    .disabled(image == nil)
            } else {
                Button { list = .picked } label: {
                    InfoTag("\(picked.count) of \(PaperReturnLayout.capacity) chosen", symbol: "checklist", color: .tide)
                }.buttonStyle(.plain).help("Review selected tasks and change their order")
            }
        }.padding(.horizontal, 18).frame(height: 47)
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                DatePicker("Page date", selection: $date, displayedComponents: .date).datePickerStyle(.compact)
                Spacer(minLength: 1)
                Picker("Paper", selection: $stock) {
                    ForEach(PaperChecklist.Stock.allCases, id: \.self) { value in
                        Text(value.rawValue).tag(value)
                    }
                }.fixedSize()
            }
            HStack(spacing: 10) {
                Picker("Task list", selection: $list) {
                    Text("This day").tag(Source.day)
                    Text("All open").tag(Source.all)
                    Text("Chosen").tag(Source.picked)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if list != .picked {
                    TextField("Find a task", text: $search).textFieldStyle(.roundedBorder)
                } else {
                    Spacer()
                    Text("Page order").font(.callout).foregroundStyle(.mutedInk)
                }
            }
            taskList
            Text("Only the date, page code and selected titles print. Private or excluded tasks stay off the page.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 18).padding(.vertical, 13)
    }

    private var listKey: ListKey? {
        guard list != .picked, proof == nil else { return nil }
        return ListKey(date: date, revision: model.revision, disabled: model.prefs.disabled, all: list == .all)
    }

    /// Project access checks, policy screening and ordering can touch a
    /// whole workspace. Keep them off the UI thread and out of keystrokes.
    private func loadList() async {
        guard let key = listKey, key != loaded?.key else { return }
        loaded = nil
        let policy = model.paperPolicy, tasks = model.tasks, projects = model.projects
        let briefs = model.enabled(.briefing) ? model.items(BriefPlan.self) : []
        let worker = Task.detached(priority: .userInitiated) {
            policy.candidates(tasks: tasks, projects: projects, briefs: briefs, day: key.date, all: key.all)
        }
        let rows = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
        guard key == listKey, !Task.isCancelled else { return }
        loaded = (key, rows)
    }

    private var candidates: [WorkItem] {
        if list == .picked { return picked }
        guard let loaded, loaded.key == listKey else { return [] }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? loaded.rows : loaded.rows.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder private var taskList: some View {
        let items = candidates
        Group {
            if list != .picked, loaded?.key != listKey {
                ProgressView("Finding tasks…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                let noTasks = model.tasks.isEmpty
                VStack(spacing: 9) {
                    Text(noTasks ? "Start with a task" : list == .picked ? "No tasks chosen" :
                            search.isEmpty ? "No eligible tasks here" : "No matching tasks")
                        .font(.headline)
                    if list != .all && !noTasks {
                        Button("Show all open tasks") { search = ""; list = .all }
                    } else if noTasks || search.isEmpty {
                        Button("Add a task") {
                            dismiss()
                            model.newTask(day: date)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { task in
                            let position = picked.firstIndex(where: { $0.id == task.id })
                            HStack(spacing: 5) {
                                Button { toggle(task) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: position == nil ? "square" : "checkmark.square.fill")
                                            .font(.system(size: 15)).foregroundStyle(position == nil ? Color.mutedInk : .brand)
                                            .frame(width: 18)
                                        Text(verbatim: task.title).lineLimit(2).multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading).help(task.title)
                                        if task.isOpenRepeat {
                                            Image(systemName: "repeat").foregroundStyle(.mutedInk)
                                                .accessibilityLabel("Repeating task")
                                        }
                                        Text(position.map { String($0 + 1) } ?? "")
                                            .monospacedDigit().foregroundStyle(.tide).frame(width: 23, alignment: .trailing)
                                    }.frame(minHeight: 36).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .disabled(position == nil && picked.count >= PaperReturnLayout.capacity)
                                    .accessibilityValue(position.map { "Row \($0 + 1)" } ?? "Not selected")
                                if list == .picked, let position {
                                    IconButton("Move up", "arrow.up") { move(task.id, -1) }.disabled(position == 0)
                                    IconButton("Move down", "arrow.down") { move(task.id, 1) }.disabled(position + 1 == picked.count)
                                }
                            }.padding(.vertical, 3)
                            if task.id != items.last?.id { Divider() }
                        }
                    }.padding(.horizontal, 12)
                }
            }
        }.background(.paper, in: RoundedRectangle(cornerRadius: 12))
    }

    private func toggle(_ task: WorkItem) {
        message = nil
        if let index = picked.firstIndex(where: { $0.id == task.id }) {
            picked.remove(at: index)
        } else if picked.count < PaperReturnLayout.capacity {
            picked.append(task)
        }
    }

    private func move(_ id: UUID, _ delta: Int) {
        if let index = picked.firstIndex(where: { $0.id == id }), picked.indices.contains(index + delta) {
            picked.swapAt(index, index + delta)
        }
    }

    @ViewBuilder private func preview(_ proof: PaperReturnProof) -> some View {
        if let image {
            if zoom {
                ScrollView {
                    Image(nsImage: image).resizable().scaledToFit().padding(12)
                }
            } else {
                HStack(alignment: .center, spacing: 18) {
                    Image(nsImage: image).resizable().scaledToFit().shadow(color: .black.opacity(0.12), radius: 4)
                        .accessibilityLabel("Print preview for page " + proof.page.label)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(proof.page.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).font(.headline)
                        HStack {
                            InfoTag(proof.page.stock.rawValue, color: .tide)
                            InfoTag(proof.titles.count == 1 ? "1 task" : "\(proof.titles.count) tasks", color: .brand)
                        }
                        Divider()
                        if kept {
                            Text("Save a PDF or print the page. Use a dark pen and scan the whole sheet when you return.")
                            Text("Anyone with a copy can read the printed titles.").foregroundStyle(.mutedInk)
                        } else {
                            Text("Keep this page on your Mac to link its code to these tasks. Then print or save the PDF.")
                            Text("Long titles may end with an ellipsis. Use the magnifier to check the printout.")
                                .foregroundStyle(.mutedInk)
                        }
                    }.fixedSize(horizontal: false, vertical: true).frame(width: 215, alignment: .leading)
                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ProgressView("Preparing the page").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(kept ? "Done" : "Cancel") { finish() }.keyboardShortcut(.cancelAction)
            Spacer()
            if proof == nil {
                Button("Preview page") { prepare() }.disabled(picked.isEmpty)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else if kept {
                Button("Print…", systemImage: "printer") { printPage() }
                    .disabled(!canOutput).keyboardShortcut("p")
                Button("Save PDF…") { save() }.buttonStyle(.borderedProminent)
                    .disabled(!canOutput).keyboardShortcut("s")
            } else {
                Button("Keep page") { keep() }.disabled(document == nil || image == nil)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func prepare() {
        do {
            let value = try model.paperService.proof(day: date, stock: stock, tasks: picked)
            message = nil
            proof = value
            generation = UUID()
        } catch { message = error.localizedDescription }
    }

    private func resetProof() {
        proof = nil
        document = nil
        image = nil
        message = nil
        zoom = false
        generation = UUID()
    }

    private func render() async {
        guard let proof else { return }
        let worker = Task.detached(priority: .userInitiated) { try PaperReturnDocument(proof) }
        do {
            let result = try await worker.value
            try Task.checkCancellation()
            guard self.proof == proof, let preview = result.thumbnail() else { throw DaymarkError("The preview is unavailable.") }
            if kept { try model.paperService.recheck(proof) }
            document = result
            image = preview
        } catch {
            if Task.isCancelled { return }
            fail(error)
        }
    }

    private func keep() {
        guard let proof, model.canUsePaper, document?.proof == proof else { return }
        do {
            try model.paperService.keep(proof)
            kept = true
            model.reload()
        } catch { fail(error) }
    }

    private func finish() {
        dismiss()
        if kept, let proof { model.openPaper(proof.page.id) }
    }

    private func validate() {
        guard model.canUsePaper else { dismiss(); return }
        if kept, let proof {
            do { try model.paperService.recheck(proof) }
            catch { fail(error) }
            return
        }
        guard !picked.isEmpty else { return }
        let fresh = picked.filter { task in
            model.matchesPaperSelection([task], selected: [task.id]) &&
                model.item(WorkItem.self, id: task.id) == task
        }
        guard fresh.count != picked.count else { return }
        picked = fresh
        resetProof()
        message = "Some tasks changed or became unavailable. Review the remaining selection."
    }

    private func fail(_ error: Error) {
        if kept {
            dismiss()
            model.toast(error.localizedDescription)
        } else {
            resetProof()
            message = error.localizedDescription
        }
    }

    private var canOutput: Bool { model.canUsePaper && !model.isPreview && document != nil && image != nil }

    private func save() {
        guard canOutput, let document else { return }
        let picker = NSSavePanel()
        picker.nameFieldStringValue = "Checklist-" + document.proof.page.label + ".pdf"
        picker.allowedContentTypes = [.pdf]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try model.paperService.recheck(document.proof)
            try document.bytes.write(to: url, options: .atomic)
            saved = true
            message = "Saved the checklist PDF."
        } catch { saved = false; message = error.localizedDescription }
    }

    private func printPage() {
        guard canOutput, let document else { return }
        do {
            try model.paperService.recheck(document.proof)
            guard let pdf = PDFDocument(data: document.bytes),
                  let operation = pdf.printOperation(for: nil, scalingMode: .pageScaleDownToFit, autoRotate: false) else {
                throw DaymarkError("Couldn’t open the print dialog.")
            }
            operation.showsPrintPanel = true
            operation.run()
        } catch { saved = false; message = error.localizedDescription }
    }
}
