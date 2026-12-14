import SwiftUI
import DaymarkCore

struct WaitEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: WaitBoard
    let row: WaitItem?
    private enum Mode { case free, outside, needs }
    @State private var mode: Mode
    @State private var value: WaitRequirement
    @State private var picked = 0
    @State private var failure: String?
    @State private var preview = false

    init(board: WaitBoard, row: WaitItem?) {
        self.board = board
        self.row = row
        let initial = row?.requirement ?? .init("")
        _value = State(initialValue: initial)
        _mode = State(initialValue: initial.outside ? .outside : initial.alternatives.isEmpty ? .free : .needs)
    }

    private var draft: WaitRequirement {
        var rule = value
        rule.outside = mode == .outside
        if mode != .needs { rule.alternatives = [] }
        return rule
    }
    private var change: WaitChange {
        if let row { return .edit(row.id, draft) }
        return .add(draft)
    }
    private var candidates: [WaitItem] { board.items.filter { $0.id != row?.id } }

    var body: some View {
        WaitFrame(title: preview ? "Review requirements" : row == nil ? "New delivery" : "Edit delivery",
                  failure: failure, disabled: draft.title.isEmpty || row?.requirement == draft,
                  action: preview ? "Save delivery" : "Review", save: save) {
            if preview {
                Button("Back to editing", systemImage: "chevron.left") { preview = false }.buttonStyle(.link)
                Text(verbatim: draft.title).font(.headline)
                if !draft.owner.isEmpty { Label(draft.owner, systemImage: "person") }
                if row?.receipt != nil || row?.report != nil || row?.acceptingReports == true {
                    Label("Editing clears this delivery’s receipt, incoming report and ticket. Other receipts can become stale.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                }
                if draft.alternatives.isEmpty {
                    Text(draft.outside ? "Waiting for an outside report." : "Can start without other inputs.")
                }
                ForEach(draft.alternatives.indices, id: \.self) { i in
                    let names = draft.alternatives[i].compactMap { board.item($0)?.title }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Option \(i + 1)").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                        Text(verbatim: names.joined(separator: "\n")).fixedSize(horizontal: false, vertical: true)
                    }
                }
                WaitImpact(board: board, change: change)
            } else {
                fields
            }
        }
    }

    @ViewBuilder private var fields: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            GridRow {
                Text("Delivery")
                TextField("Cover artwork", text: $value.title).textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("Owner")
                TextField("Role or name, optional", text: $value.owner).textFieldStyle(.roundedBorder)
            }
            if model.enabled(.agents) {
                GridRow {
                    Text("Run")
                    let runs = model.waitLinks
                    Picker("Linked run", selection: $value.run) {
                        Text("No link").tag(UUID?.none)
                        if let id = value.run, !runs.contains(where: { $0.id == id }) {
                            Text("Unavailable").tag(Optional(id))
                        }
                        ForEach(runs) { run in
                            Text(verbatim: String(run.title.prefix(55))).tag(Optional(run.id))
                        }
                    }.labelsHidden().help("A shortcut only. No work is shared or marked complete.")
                }
            }
        }
        Picker("Availability", selection: $mode) {
            Text("Can start").tag(Mode.free)
            Text("Outside report").tag(Mode.outside)
            Text("Needs inputs").tag(Mode.needs)
        }.pickerStyle(.segmented).labelsHidden().onChange(of: mode) {
            if mode == .needs && value.alternatives.isEmpty { value.alternatives = [[]] }
        }
        switch mode {
        case .free: Text("Ready to start. Select Record delivery after the work arrives.").foregroundStyle(.mutedInk)
        case .outside: Text("Use for a reply or material that is not part of the team’s work. Nothing can predict its arrival.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        case .needs:
            if candidates.isEmpty {
                Text("Create the other deliveries first. Then return here to choose inputs.").foregroundStyle(.mutedInk)
            } else {
                options
            }
        }
    }

    @ViewBuilder private var options: some View {
        Text("Check every input required together. Add an option for another way to start.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        HStack {
            Picker("Option", selection: $picked) {
                ForEach(value.alternatives.indices, id: \.self) { i in
                    Text("Option \(i + 1) of \(value.alternatives.count)").tag(i)
                }
            }.labelsHidden().frame(width: 144)
            Button("Add option", systemImage: "plus") {
                value.alternatives.append([])
                picked = value.alternatives.count - 1
            }.disabled(value.alternatives.count >= WaitBoard.routeLimit)
            Button("Remove option", systemImage: "minus") {
                guard value.alternatives.indices.contains(picked), value.alternatives.count > 1 else { return }
                value.alternatives.remove(at: picked)
                picked = max(0, picked - 1)
            }.disabled(value.alternatives.count < 2)
        }
        if value.alternatives.indices.contains(picked) {
            ForEach(candidates) { item in
                Toggle(isOn: binding(item.id, option: picked)) {
                    HStack(spacing: 7) {
                        Text(verbatim: item.title).lineLimit(2)
                        Spacer()
                        Text(verbatim: item.owner).lineLimit(1).foregroundStyle(.mutedInk)
                    }
                }
            }
        }
    }

    private func binding(_ id: UUID, option: Int) -> Binding<Bool> {
        Binding(get: {
            value.alternatives.indices.contains(option) && value.alternatives[option].contains(id)
        }, set: { checked in
            guard value.alternatives.indices.contains(option) else { return }
            value.alternatives[option].removeAll { $0 == id }
            if checked { value.alternatives[option].append(id) }
        })
    }

    private func save() {
        failure = nil
        do {
            if mode == .needs && draft.alternatives.isEmpty { throw DaymarkError("Choose the required inputs.") }
            if !preview {
                _ = try board.applying(change)
                preview = true
                return
            }
            let saved = try WaitService(model.db).apply(change, to: board)
            model.reload()
            dismiss()
            if let id = row?.id ?? saved.items.last?.id {
                model.go(.waits, id: saved.id, section: .waitDelivery(id))
            }
        } catch { failure = error.localizedDescription }
    }
}

struct WaitAlternative: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: WaitBoard
    let item: WaitItem
    @State private var sample = ""
    @State private var approved = false
    @State private var error: String?

    private var change: WaitChange { .alternative(item.id, sample: sample) }
    private var problem: String? {
        if sample.isEmpty { return nil }
        do { _ = try board.applying(change); return nil }
        catch { return error.localizedDescription }
    }
    var body: some View {
        WaitFrame(title: "Try an alternative", failure: error ?? problem, disabled: !approved || sample.isEmpty || problem != nil,
                  action: "Add approved sample", save: save) {
            Text(verbatim: item.title).font(.headline)
            Text("Suppose an existing sample could replace all required inputs for this delivery. The original options remain available.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Name the sample", text: $sample).textFieldStyle(.roundedBorder)
                .onChange(of: sample) { approved = false; error = nil }
            if sample.isEmpty {
                WaitImpact(board: board, change: .alternative(item.id, sample: suggested))
            } else {
                WaitImpact(board: board, change: change)
            }
            Text("Saving records the sample as received and adds it as an option. The delivery itself remains open. Its existing report and ticket will close.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Toggle("I have this sample and approve using it.", isOn: $approved)
                .disabled(sample.isEmpty || problem != nil)
        }
    }

    private var suggested: String {
        for i in 1...49 where !board.items.contains(where: { $0.title == "Sample \(i)" }) { return "Sample \(i)" }
        return "Sample"
    }

    private func save() {
        guard approved else { return }
        do {
            let saved = try WaitService(model.db).apply(change, to: board)
            model.reload()
            dismiss()
            model.go(.waits, id: saved.id, section: .waitDelivery(item.id))
        } catch { self.error = error.localizedDescription }
    }
}
