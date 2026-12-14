import DaymarkCore
import SwiftUI

struct WorkshopPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var session: WorkshopSession?
    @State private var history = false
    @State private var batch: UUID?
    @State private var missing = false
    @State private var discard = false

    var body: some View {
        Group {
            if !model.workshopAvailable {
                VStack(spacing: 16) {
                    EmptyPanel("Recipes need Library and Tasks", symbol: "lock",
                               message: "Enable both modules to choose notes, review actions and revisit batches.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Modules") { model.go(.settings, section: .modules) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let session {
                WorkshopEditor(session: session, close: {
                    if session.dirty { discard = true } else { returnToShelf() }
                }, finished: { id in showHistory(id) })
                .id(session.id)
            } else if history {
                WorkshopHistory(focus: batch, close: returnToShelf)
            } else {
                WorkshopShelf(missing: missing, open: open, history: { showHistory(nil) })
            }
        }
        .onChange(of: model.location, initial: true) { _, value in
            guard value.page == .workshop, model.workshopAvailable else { return }
            route(value)
        }
        .onChange(of: model.workshopAvailable) { _, enabled in
            if !enabled { shelf() }
        }
        .alert("Leave this recipe?", isPresented: $discard) {
            Button("Discard edits", role: .destructive) { returnToShelf() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Unsaved rules and any one-time edits to the proposed tasks will be lost.")
        }
    }

    private func route(_ location: Location) {
        switch location.section {
        case .workshopHistory: showHistory(location.id)
        case .workshopNew:
            var recipe = WorkshopRecipe(name: "New recipe")
            recipe.automatic = false
            open(recipe, false, .notes)
        default:
            shelf()
            if let id = location.id {
                guard let recipe = model.item(WorkshopRecipe.self, id: id) else { missing = true; return }
                if case .workshopStep(let stage) = location.section { open(recipe, true, stage) }
                else { open(recipe, true, .notes) }
            }
        }
    }

    private func open(_ recipe: WorkshopRecipe, _ saved: Bool, _ stage: WorkshopStage) {
        session = WorkshopSession(recipe, saved: saved, stage: stage, revision: model.revision)
    }

    private func shelf() {
        missing = false
        session = nil
        history = false
        batch = nil
    }

    private func returnToShelf() {
        shelf()
        if model.page == .workshop, model.location != Location(page: .workshop) {
            model.location = Location(page: .workshop)
        }
    }

    private func showHistory(_ id: UUID?) {
        let location = Location(page: .workshop, id: id, section: .workshopHistory)
        if model.location != location { model.location = location }
        session = nil
        batch = id
        history = true
    }
}

private struct WorkshopShelf: View {
    @EnvironmentObject private var model: Workspace
    let missing: Bool
    let open: (WorkshopRecipe, Bool, WorkshopStage) -> Void
    let history: () -> Void
    @State private var deleting: WorkshopRecipe?
    @State private var search = ""

    var body: some View {
        let recipes = model.items(WorkshopRecipe.self)
        let matches = recipes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        GeometryReader { area in
            VStack(spacing: 12) {
                ModuleToolbar {
                    Label("Recipes", systemImage: "square.stack").font(.headline)
                    Spacer()
                    Button("History", systemImage: "clock.arrow.circlepath", action: history)
                    Button("New recipe", systemImage: "plus") {
                        var recipe = WorkshopRecipe(name: "New recipe")
                        recipe.automatic = false
                        open(recipe, false, .notes)
                    }.buttonStyle(.borderedProminent)
                }
                PageScroll {
                    VStack(alignment: .leading, spacing: 17) {
                        if missing {
                            Label("This recipe is no longer available.", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.amber)
                        }
                        if recipes.isEmpty { welcome(width: area.size.width) }
                        if !recipes.isEmpty {
                            if recipes.count > 4 {
                                TextField("Find a recipe", text: $search)
                                    .textFieldStyle(.roundedBorder).accessibilityLabel("Find a recipe")
                            }
                            if matches.isEmpty {
                                EmptyPanel("No matching recipes", symbol: "magnifyingglass", message: "Try a shorter name.")
                                    .frame(height: 110)
                            }
                            ForEach(matches) { recipe in
                                savedRecipe(recipe, narrow: area.size.width < 640)
                            }
                        }
                        templates(width: area.size.width)
                    }.padding(.bottom, 16)
                }
            }
        }
        .alert("Delete this recipe?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { recipe in
            Button("Delete recipe", role: .destructive) {
                if model.write({ try WorkshopService(database: $0).delete(recipe) }) { model.toast("Recipe deleted") }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("All notes, approved tasks and batch history will stay in your workspace.")
        }
    }

    private func welcome(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("From notes to a task list").font(.system(size: 21, weight: .semibold))
            Text("Create a reusable recipe or try one below. Each run starts with a private preview on this Mac.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 7) {
                ForEach(WorkshopStage.allCases) { step in
                    if step != .notes {
                        Image(systemName: "arrow.right").foregroundStyle(.mutedInk).imageScale(.small)
                    }
                    let layout = width >= 645 ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 6))
                    layout {
                        Image(systemName: step.symbol).font(.system(size: 17, weight: .medium))
                        Text(step.title).font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(step.color)
                    .frame(maxWidth: .infinity, minHeight: width >= 645 ? 52 : 65)
                    .background(step.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityElement(children: .combine)
                }
            }.padding(.vertical, 4)
            HStack(spacing: 10) {
                Button("New meeting", systemImage: "person.2") { model.modal = .meeting(MeetingDraft()) }
                Button("Open Library", systemImage: "books.vertical") { model.go(.library) }
            }
        }.panel()
    }

    private func templates(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Start from a template").font(.system(size: 15, weight: .semibold))
            let columns = width >= 735
            let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 13)) : AnyLayout(VStackLayout(spacing: 10))
            layout {
                ForEach(WorkshopStarter.allCases) { starter in
                    let recipe = starter.recipe
                    let content = columns ? AnyLayout(VStackLayout(alignment: .leading, spacing: 11)) :
                        AnyLayout(HStackLayout(alignment: .center, spacing: 13))
                    content {
                        Image(systemName: starter == .mixed ? "arrow.triangle.branch" : recipe.extraction.symbol)
                            .font(.system(size: 17, weight: .medium)).foregroundStyle(starter.color)
                            .frame(width: 36, height: 36)
                            .background(starter.color.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(recipe.name).font(.headline)
                            Text(starter.message).font(.callout).foregroundStyle(.mutedInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, minHeight: columns ? 73 : nil, alignment: .topLeading)
                        Button("Use template") { open(recipe, false, .notes) }
                            .accessibilityLabel("Use \(recipe.name) template")
                    }.panel(padding: 15)
                }
            }
        }.padding(.top, 3)
    }

    private func savedRecipe(_ recipe: WorkshopRecipe, narrow: Bool) -> some View {
        let unavailable = !model.enabled(.projects) && recipe.requiresProjects
        return HStack(spacing: 14) {
            if !narrow {
                Image(systemName: recipe.extraction.symbol).font(.system(size: 18))
                    .foregroundStyle(.tide).frame(width: 40, height: 40)
                    .background(.tide.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(recipe.name).font(.system(size: 15, weight: .semibold)).lineLimit(2).help(recipe.name)
                TagFlow {
                    InfoTag(recipe.extraction.title, color: .iris)
                    InfoTag(recipe.automatic ? "Latest notes" : "Picked notes", color: .tide)
                    if unavailable { InfoTag("Projects off", color: .amber) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !narrow {
                let total = recipe.branches.count + (recipe.includeUnmatched ? 1 : 0)
                Button { open(recipe, true, .route) } label: {
                    CountWithUnit(total, "route", "routes")
                        .font(.callout).foregroundStyle(.tide).frame(width: 72, alignment: .trailing)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Inspect the routing rules for \(recipe.name)")
            }
            HStack(spacing: 8) {
                Button("Preview") { open(recipe, true, .review) }
                    .disabled(unavailable).help("Preview \(recipe.name)")
                IconButton("Edit \(recipe.name)", "slider.horizontal.3") { open(recipe, true, .notes) }
                IconButton("Delete \(recipe.name)", "trash") { deleting = recipe }
            }.fixedSize()
        }.panel(padding: 15)
    }
}
