import SwiftUI
import DaymarkCore

struct DeskDraft: Identifiable {
    let id = UUID()
    var original: WorkDesk?
    var seed: WorkReference?
}

struct DeskEditor: View {
    let original: WorkDesk?
    let saved: (WorkDesk) -> Void
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkDesk
    @State private var choosing = false
    @State private var site: Site?
    @State private var error: String?
    @State private var targeted = false
    @State private var reading = false
    @FocusState private var focusName: Bool

    init(_ input: DeskDraft, saved: @escaping (WorkDesk) -> Void) {
        self.original = input.original
        self.saved = saved
        _draft = State(initialValue: input.original ?? WorkDesk(title: "", start: input.seed))
    }

    private struct Site: Identifiable {
        var id = UUID()
        var original: DeskResource?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(original == nil ? "New desk" : "Edit desk").font(.title3.weight(.semibold))
                Spacer()
                ForEach(WorkDesk.Tint.allCases, id: \.self) { tint in
                    Button { draft.tint = tint } label: {
                        Circle().fill(tint.color).frame(width: 19, height: 19)
                            .overlay {
                                if draft.tint == tint {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                    }.buttonStyle(.plain).accessibilityLabel(tint.rawValue.capitalized)
                        .accessibilityAddTraits(draft.tint == tint ? .isSelected : [])
                }
            }
            VStack(spacing: 8) {
                TextField("Desk name", text: $draft.title).focused($focusName).controlSize(.large)
                TextField("Where did you leave off? (optional)", text: $draft.intent, axis: .vertical)
                    .lineLimit(1...2)
            }.textFieldStyle(.roundedBorder)
            viewOptions
            HStack {
                Text("Resources").font(.headline)
                InfoTag("\(draft.resources.count) / 20", color: .mutedInk, dense: true)
                Spacer()
                if reading { ProgressView().controlSize(.small) }
                Button("Files or folders…", systemImage: "folder") { choose() }
                Button("Website…", systemImage: "globe") { site = Site() }
            }.disabled(draft.resources.count >= 20 || reading)
            resourceList
            Toggle("Let tools read the desk name, counts and view types", isOn: $draft.discloseSummary)
                .toggleStyle(.checkbox)
                .help("Agents cannot see file names, addresses, your instructions or the linked Daymark records through Desks.")
            if let error { Text(error).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Text("External items always wait for review.").foregroundStyle(.mutedInk).font(.callout)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save desk") { save() }.keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent).disabled(reading)
            }
        }.padding(20).frame(width: 550, height: 494)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onAppear { focusName = original == nil }
            .sheet(isPresented: $choosing) { DeskDestination(choice: $draft.start) }
            .sheet(item: $site) { value in
                DeskWebsite(original: value.original) { resource in
                    try insert([resource], replacing: value.original)
                }
            }
    }

    private var viewOptions: some View {
        let values = model.items(DashboardLayout.self)
        return Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
            GridRow {
                Label("Start at", systemImage: "arrow.up.forward.app").foregroundStyle(.mutedInk)
                HStack {
                    if let target = draft.start {
                        InfoTag(target.kind.label, symbol: target.kind.symbol, color: target.kind.tint, dense: true)
                        Text(model.deskTitle(target) ?? "Unavailable").lineLimit(1)
                        Spacer(minLength: 3)
                        IconButton("Clear starting point", "xmark.circle") { draft.start = nil }
                    } else {
                        Text("Stay in the current view").foregroundStyle(.mutedInk).lineLimit(1)
                        Spacer()
                    }
                    Button(draft.start == nil ? "Choose…" : "Change…") { choosing = true }
                }
            }
            GridRow {
                Label("Dashboard", systemImage: "square.grid.2x2").foregroundStyle(.mutedInk)
                if values.isEmpty && draft.layout == nil {
                    Text("Save a layout on the Dashboard to use it here.").font(.callout).foregroundStyle(.mutedInk)
                } else {
                    Picker("Dashboard layout", selection: $draft.layout) {
                        Text("Keep current layout").tag(nil as UUID?)
                        if let id = draft.layout, !values.contains(where: { $0.id == id }) {
                            Text("Layout unavailable").tag(Optional(id))
                        }
                        ForEach(values) { value in
                            Text(value.name).tag(Optional(value.id)).disabled(value.applying(to: model.prefs).visibleBoard.isEmpty)
                        }
                    }.labelsHidden()
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
    }

    private var resourceList: some View {
        Group {
            if draft.resources.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "arrow.down.doc").font(.title3).foregroundStyle(draft.tint.color)
                    Text("Drop documents, folders or web links here").font(.headline)
                    Text("Daymark remembers their locations. Files stay where they are.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(draft.resources) { resource in
                            HStack(spacing: 8) {
                                Image(systemName: resource.kind.symbol).frame(width: 22).foregroundStyle(draft.tint.color)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: resource.title).fontWeight(.medium).lineLimit(1)
                                    Text(verbatim: resource.address).font(.caption).foregroundStyle(.mutedInk)
                                        .lineLimit(1).truncationMode(.middle).help(resource.address)
                                }
                                Spacer()
                                IconButton("Choose again", "pencil") {
                                    if resource.kind == .website { site = Site(original: resource) }
                                    else { choose(resource) }
                                }
                                IconButton("Remove from desk", "minus.circle") { draft.resources.removeAll { $0.id == resource.id } }
                            }
                            if resource.id != draft.resources.last?.id { Divider() }
                        }
                    }.padding(.trailing, 7)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 11)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(targeted ? draft.tint.color : .clear, lineWidth: 2))
            .disabled(reading)
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty, !reading, !model.isPreview else { return false }
                load(urls)
                return true
            } isTargeted: { targeted = $0 }
    }

    private func choose(_ original: DeskResource? = nil) {
        guard !model.isPreview, !reading else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = original == nil
        panel.resolvesAliases = false
        panel.prompt = original == nil ? "Add to desk" : "Replace"
        guard panel.runModal() == .OK else { return }
        load(panel.urls, replacing: original)
    }
    private func load(_ urls: [URL], replacing old: DeskResource? = nil) {
        guard urls.count + draft.resources.count <= (old == nil ? 20 : 21) else {
            error = "A desk can hold up to 20 items."
            return
        }
        reading = true
        Task {
            defer { reading = false }
            do {
                let resources = try await Task.detached(priority: .userInitiated) {
                    try urls.map { url in
                        let id = old?.id ?? UUID()
                        return try url.isFileURL ? DeskResource(file: url, id: id)
                                                : DeskResource(website: url.absoluteString, id: id)
                    }
                }.value
                try insert(resources, replacing: old)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func insert(_ resources: [DeskResource], replacing original: DeskResource?) throws {
        var list = draft.resources
        if let original, let index = list.firstIndex(of: original), resources.count == 1 {
            list[index] = resources[0]
        } else { list += resources }
        guard list.count <= 20, Set(list.map(\.address)).count == list.count else {
            throw DaymarkError("Keep up to 20 items with different addresses.")
        }
        error = nil
        draft.resources = list
    }

    private func save() {
        guard !reading else { return }
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.intent = draft.intent.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try model.changeDesk(original, draft, notice: original == nil ? "Desk created" : "Desk saved")
            saved(draft)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct DeskWebsite: View {
    let original: DeskResource?
    let add: (DeskResource) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(original == nil ? "Add website" : "Edit website").font(.title3.weight(.semibold))
            TextField("https://", text: $address)
            TextField("Website label (optional)", text: $name)
            Text("Avoid links with private tokens. Daymark saves the entire address in the local database and full backups.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add website" : "Save website") {
                    do {
                        try add(DeskResource(website: address, label: name, id: original?.id ?? UUID()))
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 424).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { if let original { name = original.title; address = original.address } }
    }
}

private struct DeskDestination: View {
    @Binding var choice: WorkReference?
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var kind: WorkReference.Kind?
    @State private var query = ""
    @FocusState private var focused: Bool

    private struct Row: Identifiable {
        let id: WorkReference
        let title: String
        let detail: String
    }
    private func rows(_ selected: WorkReference.Kind) -> [Row] {
        guard model.enabled(selected.module) else { return [] }
        func row(_ id: UUID, _ title: String, _ detail: String = "") -> Row {
            Row(id: WorkReference(selected, id), title: title, detail: detail)
        }
        switch selected {
        case .project: return model.items(Project.self).map { row($0.id, $0.name, $0.archived ? "Archived" : "") }
        case .task:
            let projects = model.enabled(.projects) ? Dictionary(uniqueKeysWithValues: model.items(Project.self).map { ($0.id, $0.name) }) : [:]
            return model.items(WorkItem.self).map { row($0.id, $0.title, $0.projectID.flatMap { projects[$0] } ?? "") }
        case .note: return model.items(Note.self).map { row($0.id, $0.title) }
        case .question: return model.items(ResearchQuestion.self).map { row($0.id, $0.title) }
        case .routine: return model.items(Routine.self).map { row($0.id, $0.title) }
        case .run: return model.items(AgentRun.self).map { row($0.id, $0.title) }
        }
    }
    var body: some View {
        let options = WorkReference.Kind.allCases.filter { model.enabled($0.module) }
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Starting point").font(.title3.weight(.semibold))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let initial = options.first {
                let current = kind.flatMap { options.contains($0) ? $0 : nil } ?? initial
                HStack {
                    Picker("Category", selection: Binding(get: { current }, set: { kind = $0 })) {
                        ForEach(options, id: \.self) { option in Text(option.label).tag(option) }
                    }.labelsHidden().frame(width: 135)
                    TextField("Find by name", text: $query).focused($focused)
                }
                let matches = rows(current).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty {
                    EmptyPanel("No matches", symbol: current.symbol, message: "Try another category or name.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches) { item in
                                Button {
                                    guard model.deskTitle(item.id) == item.title else { return }
                                    choice = item.id
                                    dismiss()
                                } label: {
                                    HStack {
                                        Image(systemName: current.symbol).frame(width: 22).foregroundStyle(current.tint)
                                        Text(item.title).fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 8)
                                        if !item.detail.isEmpty { InfoTag(item.detail, color: .mutedInk, dense: true) }
                                        if item.id == choice { Image(systemName: "checkmark").foregroundStyle(.brand) }
                                    }.frame(minHeight: 39).contentShape(Rectangle())
                                }.buttonStyle(.plain).help(item.title)
                                Divider()
                            }
                        }.padding(.trailing, 6)
                    }.panel(padding: 10)
                }
            } else {
                Text("Enable Projects, Tasks, Library, Research, Routines or Agents in Settings to choose a starting point.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(20).frame(width: 457, height: 391).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { kind = choice?.kind; focused = true }
    }
}
