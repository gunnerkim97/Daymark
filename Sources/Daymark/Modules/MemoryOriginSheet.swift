import SwiftUI
import DaymarkCore

struct MemoryOriginSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let fact: MemoryFact
    @State private var initial: MemoryOrigins?
    @State private var draft: MemoryOrigins?
    @State private var selected: String?
    @State private var copying = false
    @State private var parents = Set<String>()
    @State private var problem: String?
    @State private var saving = false
    @State private var checking = true
    @State private var search = ""

    private var changed: Bool { draft?.choices != initial?.choices }
    var body: some View {
        MemorySheetFrame(selected == nil ? "Source families" : "Trace this passage", busy: saving || checking, error: problem) {
            if checking {
                ProgressView().frame(maxWidth: .infinity, minHeight: 180)
            } else if let draft {
                if let id = selected, let proof = draft.passage(id) {
                    detail(draft, proof).id(id)
                } else {
                    overview(draft)
                }
            } else {
                EmptyPanel("The passages changed", symbol: "lock", message: "Open the current evidence to review it again.")
            }
        } actions: {
            if let draft, let id = selected {
                Button("Back to sources", systemImage: "chevron.left") { select(nil) }
                Spacer()
                if copying {
                    Button("Cancel links") { copying = false; parents = []; problem = nil }
                    Button("Use \(parents.count) original\(parents.count == 1 ? "" : "s")") {
                        choose(id, .copied(Array(parents)))
                    }.disabled(parents.isEmpty).keyboardShortcut(.defaultAction)
                } else if let index = draft.passages.firstIndex(where: { $0.id == id }) {
                    Button("Previous passage", systemImage: "chevron.left") {
                        if index > 0 { select(draft.passages[index-1].id) }
                    }.labelStyle(.iconOnly).keyboardShortcut("[", modifiers: .command).disabled(index == 0)
                    Text("\(index + 1) of \(draft.passages.count)").monospacedDigit().font(.callout)
                    Button("Next passage", systemImage: "chevron.right") {
                        if index + 1 < draft.passages.count { select(draft.passages[index+1].id) }
                    }.labelStyle(.iconOnly).keyboardShortcut("]", modifiers: .command)
                        .disabled(index + 1 >= draft.passages.count)
                }
            } else if let draft {
                Text(changed ? "Changes pending" : "Only on this Mac").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                if changed { Button("Reset") { self.draft = initial; problem = nil } }
                Button("Save origins") { save(draft) }.keyboardShortcut(.defaultAction).disabled(!changed)
            } else { Button("Close") { dismiss() } }
        }.frame(width: 538, height: 464).background(.canvas)
            .task(id: model.revision) { await load() }
    }

    private func overview(_ value: MemoryOrigins) -> some View {
        let counts = value.summary
        let matches = value.passages.filter { search.isEmpty || $0.title.localizedStandardContains(search) ||
            $0.quote.localizedStandardContains(search) }
        return VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: value.fact.statement).font(.headline).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                metric(value.fact.evidenceCount, "Records", .memoryInk)
                Divider()
                metric(counts.firsthand, "Firsthand", .tide)
                Divider()
                metric(counts.unresolved, "Unresolved", .amber)
            }.fixedSize(horizontal: false, vertical: true).panel(padding: 12)
            Text("Label a firsthand account or connect a copy to its originals. Only records you mark firsthand earn extra weight. Trust stays unchanged.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if value.passages.count > 6 { TextField("Find a passage", text: $search).textFieldStyle(.roundedBorder) }
            if matches.isEmpty { Text("No matching passages").foregroundStyle(.mutedInk) }
            LazyVStack(spacing: 8) {
                ForEach(matches) { item in
                    Button { select(item.id) } label: {
                        HStack(spacing: 11) {
                            Image(systemName: symbol(value, item.id)).foregroundStyle(tint(value, item.id))
                                .frame(width: 19)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: item.title).fontWeight(.medium).lineLimit(1).help(item.title)
                                Text(verbatim: item.location).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(status(value, item.id)).font(.callout.weight(.medium)).foregroundStyle(tint(value, item.id))
                                .frame(width: 114, alignment: .trailing)
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                        }.contentShape(Rectangle()).panel(padding: 12)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func metric(_ number: Int, _ title: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number.formatted()).font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(color)
            Text(title).font(.callout).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func detail(_ value: MemoryOrigins, _ proof: MemoryEvidence) -> some View {
        let current = value.choices[proof.id]
        let matches = Set(value.matching(proof.id).map(\.id))
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: proof.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer()
                InfoTag(status(value, proof.id), color: tint(value, proof.id))
            }
            Text(verbatim: proof.quote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            MemoryMeasurement("Location", proof.location)
        }.panel(padding: 14)
        if copying {
            Text("Select up to four passages this one drew from. Matching text is only a clue.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            LazyVStack(spacing: 9) {
                ForEach(value.passages.filter { $0.id != proof.id }) { item in
                    let checked = parents.contains(item.id)
                    Button {
                        if checked { parents.remove(item.id) }
                        else if parents.count < 4 { parents.insert(item.id) }
                        problem = nil
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .foregroundStyle(checked ? Color.brand : .mutedInk)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(verbatim: item.title).fontWeight(.medium).lineLimit(2)
                                    Spacer()
                                    if matches.contains(item.id) { InfoTag("Same text", color: .memoryInk, dense: true) }
                                }
                                Text(verbatim: item.quote).fixedSize(horizontal: false, vertical: true)
                                MemoryMeasurement("Location", item.location)
                            }
                        }.contentShape(Rectangle()).panel(padding: 12)
                    }.buttonStyle(.plain).accessibilityValue(checked ? "Selected" : "Not selected")
                        .disabled(!checked && parents.count >= 4)
                }
            }
        } else {
            HStack(spacing: 9) {
                Button("Firsthand", systemImage: "person.crop.circle") { choose(proof.id, .firsthand) }
                    .disabled(current == .firsthand)
                Button("Copied from…", systemImage: "arrow.triangle.branch") {
                    if case .copied(let earlier) = current { parents = Set(earlier) }
                    copying = true
                }.disabled(value.passages.count < 2)
                Button("Unknown") { choose(proof.id, nil) }.disabled(current == nil)
            }
            if case .copied(let ids) = current {
                Text("Direct sources").font(.headline)
                ForEach(ids, id: \.self) { id in
                    if let parent = value.passage(id) {
                        Button { select(id) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "arrow.turn.up.right").foregroundStyle(.memoryInk)
                                Text(verbatim: parent.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(status(value, id)).font(.callout).foregroundStyle(tint(value, id))
                                Image(systemName: "chevron.right").font(.caption)
                            }.contentShape(Rectangle()).panel(padding: 11)
                        }.buttonStyle(.plain)
                    }
                }
                if let roots = value.roots(of: proof.id) {
                    MemoryMeasurement("Distinct firsthand records", roots.count.formatted())
                } else {
                    Text("An earlier passage still needs an origin.").font(.callout).foregroundStyle(.amber)
                }
            } else {
                if !matches.isEmpty {
                    Label(matches.count == 1 ? "One other record uses these words." : "\(matches.count) matching passages in other records.",
                          systemImage: "text.quote").foregroundStyle(.memoryInk).font(.callout)
                }
                Text("Choose Firsthand only when this record is an original account. Leave the origin unknown if you cannot tell.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func status(_ value: MemoryOrigins, _ id: String) -> String {
        switch value.choices[id] {
        case .firsthand: "Firsthand"
        case .copied: value.roots(of: id) == nil ? "Unresolved copy" : "Traced copy"
        case nil: "Unknown"
        }
    }
    private func tint(_ value: MemoryOrigins, _ id: String) -> Color {
        switch value.choices[id] {
        case .firsthand: .tide
        case .copied: value.roots(of: id) == nil ? .amber : .memoryInk
        case nil: .mutedInk
        }
    }
    private func symbol(_ value: MemoryOrigins, _ id: String) -> String {
        switch value.choices[id] {
        case .firsthand: "person.crop.circle"
        case .copied: "arrow.triangle.branch"
        case nil: "questionmark.circle"
        }
    }

    private func select(_ id: String?) {
        selected = id
        copying = false
        parents = []
        problem = nil
    }

    private func choose(_ id: String, _ choice: MemoryOrigins.Choice?) {
        do {
            try draft?.mark(id, as: choice)
            copying = false
            parents = []
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func load() async {
        guard !saving else { return }
        checking = true
        do {
            let current = try await model.memoryJob { try $0.sourceOrigins(fact) }
            guard !Task.isCancelled else { return }
            if let initial, current != initial { throw DaymarkError("A second reader updated the source links.") }
            if draft == nil { initial = current; draft = current }
        } catch {
            guard !Task.isCancelled else { return }
            initial = nil
            draft = nil
            search = ""
            select(nil)
            problem = error.localizedDescription
        }
        checking = false
    }

    private func save(_ value: MemoryOrigins) {
        saving = true
        Task {
            do {
                try await model.memoryJob { try $0.saveOrigins(value) }
                model.reload()
                dismiss()
                model.toast("Saved source origins")
            } catch {
                saving = false
                problem = error.localizedDescription
                await load()
            }
        }
    }
}
