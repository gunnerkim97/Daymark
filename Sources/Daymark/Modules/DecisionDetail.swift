import SwiftUI
import DaymarkCore

struct DecisionDetail: View {
    @EnvironmentObject private var model: Workspace
    let note: Note
    let index: DecisionIndex
    let open: (UUID) -> Void

    var body: some View {
        ScrollView {
            if let record = note.decision {
                VStack(alignment: .leading, spacing: 16) {
                    heading(record)
                    if model.enabled(.updates) {
                        Button("Who needs an update?", systemImage: "megaphone") {
                            model.go(.updates, id: record.seriesID)
                        }.help("Review which version each person heard")
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Why").font(.headline).accessibilityAddTraits(.isHeader)
                        Text(verbatim: note.body).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.panel()
                    if !record.sources.isEmpty || (model.enabled(.tasks) && note.taskID != nil) { evidence(record) }
                    if index.history(of: note).count > 1 || record.number > 1 { history(record) }
                }.frame(maxWidth: 800, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top).padding(.bottom, 8)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func heading(_ record: DecisionRecord) -> some View {
        let status = index.state(of: note)
        return VStack(alignment: .leading, spacing: 12) {
            TagFlow {
                DecisionStatus(note: note, index: index)
                InfoTag("Version \(record.number)", color: .iris)
                if status == .current, let review = record.reviewOn {
                    let due = index.due(note, now: model.now)
                    InfoTag((due ? "Review due " : "Review ") + review.formatted(date: .abbreviated, time: .omitted),
                            symbol: "calendar", color: due ? .amber : .tide)
                }
            }
            Text(record.topic).font(.system(size: 13, weight: .semibold)).foregroundStyle(.tide)
            Text(verbatim: note.title).font(.system(size: 22, weight: .semibold)).tracking(-0.4)
                .lineSpacing(2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            Text(note.createdAt.formatted(date: .long, time: .shortened)).foregroundStyle(.mutedInk).font(.callout)
            if status == .unresolved {
                Text("This topic has conflicting revisions or a missing replacement. Compare its history before relying on it.")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 9) {
                Button("Open note", systemImage: "doc.text") { model.go(.library, id: note.id) }
                Spacer(minLength: 6)
                if status == .current || status == .retired {
                    Button(status == .retired ? "Reopen…" : "Revise…", systemImage: "square.and.pencil") {
                        model.modal = .decision(DecisionDraft(replacing: note))
                    }.buttonStyle(.borderedProminent)
                    if status == .current {
                        Menu {
                            Button("Retire decision…", systemImage: "archivebox") {
                                var draft = DecisionDraft(replacing: note)
                                draft.retired = true
                                draft.title = note.title
                                model.modal = .decision(draft)
                            }
                        } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel("More actions").help("Retire decision")
                    }
                } else if status == .replaced, let latest = index.history(of: note).first, index.state(of: latest) != .unresolved {
                    Button("Latest version", systemImage: "arrow.up.forward") { open(latest.id) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func evidence(_ record: DecisionRecord) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Supporting work").font(.headline).accessibilityAddTraits(.isHeader)
            if model.enabled(.tasks), let id = note.taskID {
                if let task = model.item(WorkItem.self, id: id) {
                    Button { model.editTask(task) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(.brand)
                            Text(task.title).lineLimit(2)
                            Spacer()
                            InfoTag("Task", color: .brand, dense: true)
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open linked task")
                } else { Label("Task unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.amber) }
            }
            ForEach(record.sources) { source in
                if let linked = index.byID[source.id] {
                    Button { model.go(.library, id: linked.id) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: linked.sourceURL == nil ? "doc.text" : "globe").foregroundStyle(.tide)
                            Text(linked.title).lineLimit(2)
                            Spacer(minLength: 4)
                            if source.matches(linked) {
                                InfoTag("As cited", symbol: "checkmark", color: .good, dense: true)
                                    .help("The saved title, text and source URL are unchanged.")
                            } else {
                                InfoTag("Changed", symbol: "exclamationmark.triangle", color: .amber, dense: true)
                            }
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Compare the source with the decision")
                } else {
                    Label("Cited note unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func history(_ record: DecisionRecord) -> some View {
        LazyVStack(alignment: .leading, spacing: 9) {
            Text("History").font(.headline).accessibilityAddTraits(.isHeader)
            if let previous = record.previousID, index.byID[previous] == nil {
                Label("Earlier version unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
            }
            ForEach(index.history(of: note)) { version in
                let selected = version.id == note.id
                Button { if !selected { open(version.id) } } label: {
                    HStack(alignment: .top, spacing: 11) {
                        Text("v\(version.decision?.number ?? 1)").font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(selected ? Color.brand : .mutedInk)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(selected ? Color.brand.opacity(0.1) : .wash, in: RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(version.title).lineLimit(2).multilineTextAlignment(.leading)
                            Text(version.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.callout).foregroundStyle(.mutedInk)
                        }
                        Spacer()
                        Image(systemName: selected ? "checkmark" : "chevron.right").foregroundStyle(selected ? Color.brand : .mutedInk)
                    }.padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}
