import SwiftUI
import DaymarkCore

struct ReadingQueueReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>
    @State private var problem: String?
    let review: ReadingQueueService.Review
    let additional: Int

    init(_ review: ReadingQueueService.Review, additional: Int = 0) {
        self.review = review
        self.additional = additional
        _selected = State(initialValue: Set(review.entries.map(\.id)))
    }

    private var enabled: Bool { model.enabled(.routines) && model.enabled(.library) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("Mark items read", systemImage: "checklist").font(.system(size: 19, weight: .semibold))
            Text("Uncheck anything you still want to read. Only the selected items will change.").foregroundStyle(.mutedInk)
            if additional > 0 {
                Label("\(additional) more unread items will stay in the list.", systemImage: "info.circle")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
            HStack(spacing: 9) {
                InfoTag("\(selected.count) of \(review.entries.count) selected", color: .brand)
                Spacer()
                Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty)
                Button("Select all") { selected = Set(review.entries.map(\.id)) }.disabled(selected.count == review.entries.count)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(review.entries) { entry in
                        if entry.id != review.entries.first?.id { Divider().padding(.leading, 27) }
                        let item = entry.item
                        Toggle(isOn: Binding(get: { selected.contains(entry.id) }, set: { on in
                            if on { selected.insert(entry.id) }
                            else { selected.remove(entry.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 8) {
                                    Text(item.source ?? item.digestTitle).lineLimit(1).foregroundStyle(.mutedInk)
                                    if item.isSaved { InfoTag("In Library", symbol: "bookmark.fill", color: .good, dense: true) }
                                    Spacer(minLength: 4)
                                    Text(item.captured.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.mutedInk)
                                }.font(.callout)
                            }.padding(.leading, 4)
                        }
                        .toggleStyle(.checkbox).padding(.vertical, 10).help(item.title + "\n" + item.digestTitle)
                    }
                }.padding(.horizontal, 12)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 5)
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Mark \(selected.count) read", systemImage: "checkmark", action: apply)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(!enabled || selected.isEmpty).help("Mark only the selected items read (⌘S)")
            }
        }.padding(22).frame(width: 526, height: 488)
    }

    private func apply() {
        guard enabled, !selected.isEmpty else { return }
        do {
            let subset = try ReadingQueueService.Review(review.entries.filter { selected.contains($0.id) })
            let saved = try ReadingQueueService(database: model.db).markRead(subset)
            let count = subset.entries.count
            model.reload()
            dismiss()
            model.toast(count == 1 ? "Marked one item read" : "Marked \(count) items read") { [weak model] in
                model?.write { try ReadingQueueService(database: $0).undo(saved) }
            }
        } catch {
            model.reload()
            problem = error.localizedDescription
        }
    }
}
