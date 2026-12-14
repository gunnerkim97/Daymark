import SwiftUI
import DaymarkCore

struct DecisionStatus: View {
    let note: Note
    let index: DecisionIndex
    var body: some View {
        switch index.state(of: note) {
        case .current: InfoTag("Current", symbol: "checkmark.seal", color: .good)
        case .replaced: InfoTag("Replaced", symbol: "arrow.triangle.swap", color: .mutedInk)
        case .retired: InfoTag("Retired", symbol: "archivebox", color: .mutedInk)
        case .unresolved: InfoTag("Unresolved", symbol: "exclamationmark.triangle", color: .amber)
        }
    }
}

struct DecisionLog: View {
    @EnvironmentObject private var model: Workspace
    @State private var filter = Scope.latest
    @State private var query = ""
    @State private var reading = false
    private enum Scope: String, CaseIterable {
        case latest = "Latest", due = "Review due", retired = "Retired", history = "All versions"
    }

    var body: some View {
        let index = model.decisions
        let choices = filter == .history ? index.entries : index.latest
        let visible = choices.filter { item in
            if filter == .due && !index.due(item, now: model.now) { return false }
            if filter == .retired && index.state(of: item) != .retired { return false }
            return query.isEmpty || item.title.localizedStandardContains(query) ||
                item.decision?.topic.localizedStandardContains(query) == true || item.body.localizedStandardContains(query)
        }
        let selected = visible.first(where: { $0.id == model.selection }) ?? visible.first
        GeometryReader { space in
            let narrow = space.size.width < 676
            let single = narrow && selected != nil && reading
            VStack(alignment: .leading, spacing: 12) {
                ModuleToolbar {
                    if single {
                        Button("All decisions", systemImage: "chevron.left") { reading = false }
                    } else {
                        Button("Library", systemImage: "chevron.left") { model.go(.library) }
                    }
                    Spacer()
                    if !index.entries.isEmpty && !single {
                        Picker("Show", selection: $filter) {
                            ForEach(Scope.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
                        }.labelsHidden().frame(width: 133)
                    }
                    Button("New decision", systemImage: "plus") { model.modal = .decision(DecisionDraft()) }
                        .buttonStyle(.borderedProminent)
                }
                if index.entries.isEmpty {
                    EmptyPanel("Remember why you chose it", symbol: "checkmark.seal",
                               message: "Record a decision with its reasoning, cite notes and set a date to review it. Each change keeps the earlier version.").panel()
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        if !single {
                            list(visible, selected: narrow ? nil : selected, index: index)
                                .frame(width: narrow ? nil : min(300, max(222, space.size.width * 0.317)))
                        }
                        if (!narrow || single), let selected {
                            DecisionDetail(note: selected, index: index) { id in
                                query = ""
                                filter = .history
                                model.openDecisions(id)
                                reading = true
                            }.id(selected.id)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: model.selection, initial: true) { _, id in
            if let id, index.byID[id]?.decision != nil {
                reading = true
                if !visible.contains(where: { $0.id == id }) {
                    query = ""
                    filter = index.latest.contains(where: { $0.id == id }) ? .latest : .history
                }
            } else { reading = false }
        }
    }

    private func list(_ notes: [Note], selected: Note?, index: DecisionIndex) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Search decisions", text: $query).textFieldStyle(.plain)
                    .onExitCommand { query = "" }
                if !query.isEmpty { IconButton("Clear search", "xmark.circle.fill") { query = "" } }
            }
            .padding(.horizontal, 10).frame(height: 34).background(.canvas, in: RoundedRectangle(cornerRadius: 8))
            if notes.isEmpty {
                EmptyPanel(filter == .due && query.isEmpty ? "No reviews due" : "No matches", symbol: "checkmark.seal",
                           message: "Choose Latest to see the last entry for every topic.")
                Button("Reset filters") { filter = .latest; query = "" }.frame(maxWidth: .infinity).padding(.bottom)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(notes) { value in
                                Button {
                                    model.openDecisions(value.id)
                                    reading = true
                                } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        HStack(spacing: 6) {
                                            Text(value.decision?.topic ?? "").font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(.tide).lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text("v\(value.decision?.number ?? 1)").font(.caption.monospacedDigit()).foregroundStyle(.mutedInk)
                                        }
                                        Text(value.title).font(.system(size: 14, weight: .medium)).lineLimit(3)
                                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                        if index.due(value, now: model.now) {
                                            InfoTag("Review due", symbol: "calendar", color: .amber, dense: true)
                                        } else if index.state(of: value) != .current {
                                            DecisionStatus(note: value, index: index)
                                        }
                                    }
                                    .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(value.id == selected?.id ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(value.id)
                            }
                        }
                    }
                    .onChange(of: selected?.id, initial: true) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).panel(padding: 10)
    }
}
