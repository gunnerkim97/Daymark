import SwiftUI
import DaymarkCore

struct MemorySourceView: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    @Environment(\.dismiss) private var dismiss
    @Environment(\.checkingSavedCopy) private var checkingSavedCopy
    let key: MemorySourceKey
    @State private var source: MemorySourceDetail?
    @State private var busy = false
    @State private var failure: String?
    @State private var offset = 0
    @State private var change: MemoryAccessChange?
    @State private var removing = false
    @State private var selected: MemoryFact?
    @State private var selectedCopies = false
    @State private var replacing: MemoryFile?
    private let length = 20

    var body: some View {
        MemorySheetFrame("Source details", busy: busy, error: failure) {
            if let source {
                VStack(alignment: .leading, spacing: 10) {
                    InfoTag(key.label, symbol: "doc.text", color: .memoryInk)
                    Text(source.summary.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                    MemoryMeasurement("Indexed excerpts", source.summary.count.formatted())
                    if !checkingSavedCopy {
                        Button("Related saved copies", systemImage: "externaldrive") {
                            selectedCopies = true
                        }
                    }
                    DisclosureGroup("Version and ID") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(key.id.uuidString)
                            Text(source.summary.revision)
                        }.font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    }.font(.callout)
                }.panel()
                if let file = source.file {
                    DisclosureGroup("Imported text") {
                        MemoryPagedText(value: file.text)
                    }
                }
                HStack {
                    Text("Relationships").font(.headline)
                    Spacer()
                    MemoryPager(offset: $offset, rows: source.facts.count, page: length)
                }
                if source.facts.isEmpty { Text("No visible relationships.").foregroundStyle(.mutedInk) }
                ForEach(source.facts.prefix(length)) { fact in
                    MemoryClaimRow(fact: fact) { selected = fact }
                    Divider()
                }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 155)
            }
        } actions: {
            if let source, let policy = model.memoryPolicy {
                if key.kind == OutcomeGoal.kind, model.enabled(.goals) {
                    Button("Open goal", systemImage: "target") {
                        dismiss()
                        model.go(.goals, id: key.id)
                    }
                }
                if source.file != nil || source.entry != nil {
                    Button(source.file != nil ? "Delete copy…" : "Delete entry…", role: .destructive) { removing = true }
                }
                Spacer()
                if let file = source.file { Button("Replace copy…") { replacing = file } }
                Button("Exclude…") {
                    let text = key.kind == Project.kind ?
                        "This project and records directly assigned to it will be left out. The originals stay in their own modules." :
                        "The original will stay where it is. Daymark will stop indexing it and any claims that require it."
                    change = .init(title: "Exclude this source?", detail: text, policy: policy.excluding(key))
                }
            }
        }
        .modifier(MemoryAccessConfirmation(change: $change, busy: $busy, error: $failure, completion: { dismiss() }))
        .sheet(isPresented: $selectedCopies) { MemorySheet(panel: .copies(key)) }
        .sheet(item: $selected) { fact in MemorySheet(panel: .fact(fact.id)) }
        .sheet(item: $replacing) { file in MemoryImportForm(previous: file).frame(width: 516, height: 466) }
        .alert(source?.file != nil ? "Delete the imported copy?" : "Delete this memory entry?", isPresented: $removing) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if let source { remove(source) } }
        } message: {
            Text("This removes the record from Daymark. Files on disk and any other independent evidence stay intact.")
        }
        .task(id: "\(model.revision)-\(shelf.revision)-\(offset)") {
            source = nil
            failure = nil
            let scope = desk.project, item = key, start = offset, count = length + 1
            do {
                let result = try await model.memoryJob { try $0.sourceDetail(item, project: scope, limit: count, offset: start) }
                source = result
                if result.facts.isEmpty && start > 0 { offset = 0 }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func remove(_ value: MemorySourceDetail) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { service in
                    if let file = value.file { try service.remove(file) }
                    else if let entry = value.entry { try service.remove(entry) }
                }
                model.reload()
                dismiss()
                model.toast("Removed record")
            } catch { failure = error.localizedDescription }
        }
    }
}

/// Keep arbitrarily long source previews out of individual text layout passes.
struct MemoryPagedText: View {
    let value: String
    @State private var offset = 0
    private let page = 3600
    var body: some View {
        let text = value.dropFirst(offset)
        VStack(alignment: .leading, spacing: 7) {
            MemoryPager(offset: $offset, rows: text.prefix(page + 1).count, page: page)
            Text(verbatim: String(text.prefix(page)))
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(10).background(.memoryInk.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}
