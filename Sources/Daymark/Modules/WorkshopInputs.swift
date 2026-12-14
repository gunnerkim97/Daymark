import DaymarkCore
import SwiftUI

struct WorkshopNotes: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: WorkshopSession
    let catalog: WorkshopCatalog
    @State private var search = ""
    @State private var adding: LibraryDraft?
    @State private var inspecting: UUID?

    var body: some View {
        let automatic = session.recipe.automatic
        let chosen = Set(session.selectedNotes.map(\.id))
        let pinned = Set(session.recipe.noteIDs)
        let missing = pinned.subtracting(catalog.sources.map(\.id))
        let matching = catalog.sources.filter { $0.matches(session.recipe) }
        let available = matching.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose Library notes").font(.system(size: 16, weight: .semibold))
                Spacer()
                if !catalog.sources.isEmpty {
                    Button("New note", systemImage: "plus") { adding = LibraryDraft() }
                }
            }
            Picker("Sources", selection: Binding(get: { automatic }, set: { value in
                if !value && session.recipe.noteIDs.isEmpty {
                    session.recipe.noteIDs = session.selectedNotes.map(\.id)
                }
                if value { session.recipe.noteIDs = [] }
                session.recipe.automatic = value
                search = ""
            })) {
                Text("Latest matches").tag(true)
                Text("Pick by hand").tag(false)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("How to choose notes")
            HStack(alignment: .top, spacing: 15) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Note tag").font(.callout.weight(.medium))
                    WorkshopTagField(value: $session.recipe.tag, hint: "Any tag", tags: catalog.noteTags)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if catalog.allowsProjects || session.recipe.sourceProjectID != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Linked project").font(.callout.weight(.medium))
                        WorkshopProjectMenu(value: $session.recipe.sourceProjectID, catalog: catalog, empty: "Any project")
                            .help("Match a meeting’s agenda project or the project of a note’s linked task.")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text(automatic
                 ? "Use up to \(WorkshopRecipe.batchLimit) matching notes each time, newest first. Change the action type to include other kinds of notes."
                 : "Save up to \(WorkshopRecipe.batchLimit) note links. Filters still apply to picked notes.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if !automatic, !pinned.subtracting(chosen).isEmpty {
                HStack {
                    let count = pinned.subtracting(chosen).count
                    Text("\(count) picked outside this filter or unavailable.")
                        .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if !missing.isEmpty {
                        Button("Remove unavailable") { session.recipe.noteIDs.removeAll(where: missing.contains) }
                    }
                }
            }
        }.panel()
        .sheet(item: $adding) { draft in
            LibraryEditor(draft) { id in
                if !automatic, session.recipe.noteIDs.count < WorkshopRecipe.batchLimit {
                    session.recipe.noteIDs.append(id)
                }
                session.refresh(model)
            }
        }
        if catalog.sources.isEmpty {
            VStack(spacing: 14) {
                EmptyPanel("Start with a note", symbol: "doc.badge.plus",
                           message: "Write a checklist with - [ ] or TODO: in Library, or record an action in a meeting note.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("New meeting") { model.modal = .meeting(MeetingDraft()) }
                    Button("Write a checklist") { adding = LibraryDraft() }
                }
            }.frame(maxWidth: .infinity).panel()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Matching notes").font(.headline)
                    Spacer()
                    if !automatic {
                        Button("Clear picks") { session.recipe.noteIDs = [] }.disabled(pinned.isEmpty)
                    }
                    Text("\(chosen.count) in batch").monospacedDigit().foregroundStyle(.tide)
                }
                if !automatic {
                    TextField("Search matching titles", text: $search).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Search matching titles")
                }
                if available.isEmpty {
                    Text("No matches. Clear a filter or change the action type.").foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(automatic ? session.selectedNotes : available) { source in
                        Divider()
                        sourceRow(source, checked: chosen.contains(source.id), automatic: automatic)
                        if inspecting == source.id, let plan = session.plan {
                            WorkshopActionList(rows: plan.proposals.filter { $0.source.id == source.id }, showSource: false)
                                .padding(.leading, 31)
                        }
                    }
                }
                if catalog.hasMore {
                    Text("Showing the \(WorkshopCatalog.limit) most recently saved eligible notes and any older picks.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            }.panel()
        }
    }

    private func sourceRow(_ source: WorkshopSource, checked: Bool, automatic: Bool) -> some View {
        let caption = source.title.isEmpty ? "Untitled" : source.title
        return HStack(spacing: 10) {
            if !automatic {
                Toggle("Use \(caption)", isOn: Binding(get: { checked }, set: { add in
                    if add {
                        if !session.recipe.noteIDs.contains(source.id) { session.recipe.noteIDs.append(source.id) }
                    } else { session.recipe.noteIDs.removeAll { $0 == source.id } }
                })).labelsHidden().toggleStyle(.checkbox).accessibilityLabel("Use \(caption)")
                    .disabled(!checked && session.recipe.noteIDs.count >= WorkshopRecipe.batchLimit)
            }
            Image(systemName: source.meeting ? "person.2" : "doc.text")
                .foregroundStyle(source.meeting ? Color.iris : .brand).frame(width: 21)
                .accessibilityLabel(source.meeting ? "Meeting" : "Note")
            VStack(alignment: .leading, spacing: 5) {
                Text(caption).font(.body.weight(.medium)).lineLimit(2).help(caption)
                if !source.tags.isEmpty || source.projectID != nil {
                    TagFlow {
                        if let id = source.projectID, let project = catalog.projects.first(where: { $0.id == id }) {
                            InfoTag(project.name, symbol: "folder", color: .mutedInk, dense: true)
                        }
                        ForEach(Array(source.tags.prefix(4).enumerated()), id: \.offset) { _, tag in
                            InfoTag(tag, symbol: "number", color: .tide, dense: true)
                        }
                        if source.tags.count > 4 { InfoTag("+\(source.tags.count - 4)", color: .mutedInk, dense: true) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if checked, let plan = session.plan {
                let count = plan.proposals.filter { $0.source.id == source.id }.count
                Button { inspecting = inspecting == source.id ? nil : source.id } label: {
                    HStack(spacing: 5) {
                        Text(count == 1 ? "1 action" : "\(count) actions")
                        Image(systemName: inspecting == source.id ? "chevron.down" : "chevron.right")
                            .imageScale(.small).frame(width: 12)
                    }.font(.callout.monospacedDigit()).foregroundStyle(count > 0 ? Color.tide : .mutedInk)
                        .frame(width: 98, alignment: .trailing).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(count == 0).help("Inspect actions from \(caption)")
            }
        }.padding(.vertical, 10)
    }
}

struct WorkshopActions: View {
    @ObservedObject var session: WorkshopSession

    var body: some View {
        let mode = session.recipe.extraction
        VStack(alignment: .leading, spacing: 12) {
            Text("Find actions").font(.system(size: 16, weight: .semibold))
            HStack {
                Text("Look for").frame(width: 80, alignment: .leading)
                Picker("Action type", selection: $session.recipe.extraction) {
                    ForEach(WorkshopRecipe.Extraction.allCases, id: \.rawValue) { type in
                        Label(type.title, systemImage: type.symbol).tag(type)
                    }
                }.labelsHidden().accessibilityLabel("Action type")
            }.onChange(of: mode) { _, next in
                let marker = session.recipe.marker
                if next != .actions && next != .marked,
                   marker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || marker.utf8.count > 80 {
                    session.recipe.marker = "TODO:"
                }
            }
            if mode == .actions || mode == .marked {
                HStack {
                    Text("Line marker").frame(width: 80, alignment: .leading)
                    TextField("TODO:", text: $session.recipe.marker).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Line marker")
                }
            }
            Text(mode.explanation).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
        if let plan = session.plan {
            if plan.proposals.isEmpty {
                WorkshopNoMatches(session: session)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Before routing").font(.headline)
                        Spacer()
                        let n = plan.proposals.count
                        Text(n == 1 ? "1 action" : "\(n) actions").foregroundStyle(.iris).monospacedDigit()
                    }
                    WorkshopActionList(rows: plan.proposals)
                }.panel()
            }
        }
    }
}

struct WorkshopActionList: View {
    let rows: [WorkshopProposal]
    var showSource = true

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { proposal in
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(proposal.original.title).lineLimit(3).help(proposal.original.title)
                        if showSource {
                            Text(proposal.source.title).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                .help(proposal.source.title)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(proposal.position).font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                        .frame(width: 105, alignment: .trailing)
                }.padding(.vertical, 10)
            }
        }
    }
}

struct WorkshopNoMatches: View {
    @ObservedObject var session: WorkshopSession
    var body: some View {
        let noNotes = session.selectedNotes.isEmpty
        VStack(spacing: 12) {
            EmptyPanel(noNotes ? "No matching notes" : "No open actions", symbol: "text.magnifyingglass",
                       message: noNotes ? "Choose notes or adjust the source filters." : "Try a different marker or look for list items.")
                .fixedSize(horizontal: false, vertical: true)
            Button(noNotes ? "Choose notes" : "Change action type") {
                session.stage = noNotes ? .notes : .actions
            }
        }.frame(maxWidth: .infinity).panel()
    }
}

extension WorkshopProposal {
    var position: String { actionID == nil ? "Line \(number)" : "Action \(number)" }
}

extension WorkshopCatalog {
    var noteTags: [String] { Set(sources.flatMap(\.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
}
