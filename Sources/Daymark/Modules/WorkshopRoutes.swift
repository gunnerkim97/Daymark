import DaymarkCore
import SwiftUI

struct WorkshopRoutes: View {
    @ObservedObject var session: WorkshopSession
    let catalog: WorkshopCatalog
    @State private var inspecting: Rule?

    private enum Rule: Equatable {
        case tagged(UUID)
        case fallback
        var id: UUID? {
            if case .tagged(let id) = self { return id }
            return nil
        }
    }

    var body: some View {
        let tags = catalog.noteTags
        let limit = WorkshopRecipe.routeLimit
        let branches = session.recipe.branches
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Route by note tag").font(.system(size: 16, weight: .semibold))
                Spacer()
                Menu {
                    Button("Custom tag…") { add("") }
                    let used = Set(branches.map { $0.tag.lowercased() })
                    let options = tags.filter { !used.contains($0.lowercased()) }
                    if !options.isEmpty {
                        Divider()
                        ForEach(options.prefix(100), id: \.self) { tag in
                            Button(String(tag.prefix(50))) { add(tag) }
                        }
                    }
                } label: {
                    Label("Add rule", systemImage: "plus")
                }.fixedSize().disabled(branches.count >= limit)
                    .help("Add up to \(limit) rules. The first matching tag wins.")
            }
            Text("Apply the first matching rule to each note. Move a rule up to give it precedence.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Toggle("Copy note tags to tasks", isOn: $session.recipe.copyTags)
        }.panel(padding: 15)
        ForEach($session.recipe.branches) { $branch in
            if let index = branches.firstIndex(where: { $0.id == branch.id }) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 6) {
                        Text("\(index + 1)").font(.callout.bold().monospacedDigit())
                            .foregroundStyle(.tide).frame(width: 23, height: 23)
                            .background(.tide.opacity(0.11), in: Circle())
                        Text("If tagged").font(.body.weight(.medium))
                        WorkshopTagField(value: $branch.tag, hint: "Tag", tags: tags)
                        HStack(spacing: 1) {
                            IconButton("Move rule \(index + 1) up", "arrow.up") { move(branch.id, by: -1) }
                                .disabled(index == 0)
                            IconButton("Move rule \(index + 1) down", "arrow.down") { move(branch.id, by: 1) }
                                .disabled(index == branches.count - 1)
                            IconButton("Remove rule \(index + 1)", "minus.circle") {
                                session.recipe.branches.removeAll { $0.id == branch.id }
                                if session.recipe.branches.isEmpty { session.recipe.includeUnmatched = true }
                            }
                        }.fixedSize()
                        count(.tagged(branch.id))
                    }
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(.tide).frame(width: 23)
                        WorkshopDestinationPicker(destination: $branch.destination, catalog: catalog)
                    }
                    if inspecting == .tagged(branch.id) { inspect(.tagged(branch.id)) }
                }.panel(padding: 15)
            }
        }
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                if branches.isEmpty {
                    Label("All actions", systemImage: "tray.full").font(.headline)
                } else {
                    Toggle("Route unmatched notes", isOn: $session.recipe.includeUnmatched)
                }
                Spacer()
                count(.fallback)
            }
            if session.recipe.includeUnmatched {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(.tide).frame(width: 23)
                    WorkshopDestinationPicker(destination: $session.recipe.fallback, catalog: catalog)
                }
            } else {
                Text("Review will show these actions as skipped.").font(.callout).foregroundStyle(.mutedInk)
            }
            if inspecting == .fallback { inspect(.fallback) }
        }.panel(padding: 15)
    }

    private func add(_ tag: String) {
        let target = session.recipe.includeUnmatched ? session.recipe.fallback : .init()
        session.recipe.branches.append(.init(tag: tag, destination: target))
    }

    private func move(_ id: UUID, by delta: Int) {
        guard let from = session.recipe.branches.firstIndex(where: { $0.id == id }),
              session.recipe.branches.indices.contains(from + delta) else { return }
        session.recipe.branches.swapAt(from, from + delta)
    }

    private func count(_ rule: Rule) -> some View {
        let n = session.plan?.proposals.filter { $0.branchID == rule.id }.count
        let label = n.map { $0 == 1 ? "1 action" : "\($0) actions" } ?? "—"
        return Button { inspecting = inspecting == rule ? nil : rule } label: {
            HStack(spacing: 5) {
                if let n {
                    CountWithUnit(n, "action", "actions").font(.callout)
                } else {
                    Text(label).font(.callout)
                }
                Image(systemName: inspecting == rule ? "chevron.down" : "chevron.right")
                    .imageScale(.small).frame(width: 12)
            }.foregroundStyle((n ?? 0) > 0 ? Color.tide : .mutedInk)
                .frame(width: 93, alignment: .trailing).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled((n ?? 0) == 0)
            .help("Inspect actions before duplicate checks").accessibilityLabel("Inspect \(label)")
    }

    @ViewBuilder private func inspect(_ rule: Rule) -> some View {
        if let rows = session.plan?.proposals.filter({ $0.branchID == rule.id }), !rows.isEmpty {
            LazyVStack(alignment: .leading, spacing: 8) {
                Divider()
                Text("Before duplicate checks").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                WorkshopActionList(rows: rows)
            }
        }
    }
}

struct WorkshopTagField: View {
    @Binding var value: String
    let hint: String
    let tags: [String]

    var body: some View {
        HStack(spacing: 4) {
            TextField(hint, text: $value).textFieldStyle(.roundedBorder).accessibilityLabel(hint)
            Menu {
                Button("Clear tag") { value = "" }.disabled(value.isEmpty)
                Divider()
                ForEach(tags.prefix(100), id: \.self) { tag in
                    Button(String(tag.prefix(50))) { value = tag }
                }
            } label: {
                Image(systemName: "number")
            }.menuIndicator(.visible).fixedSize().help("Choose a Library tag").accessibilityLabel("Choose a Library tag")
        }.frame(maxWidth: .infinity)
    }
}

struct WorkshopProjectMenu: View {
    @Binding var value: UUID?
    let catalog: WorkshopCatalog
    let empty: String

    var body: some View {
        let name = catalog.projects.first { $0.id == value }?.name ?? (value == nil ? empty : "Unavailable project")
        Menu {
            Button(empty) { value = nil }
            if !catalog.projects.isEmpty {
                Divider()
                ForEach(catalog.projects) { project in
                    Button(String(project.name.prefix(100))) { value = project.id }
                }
            }
        } label: {
            Text(name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading).help(name)
            .accessibilityLabel("Project").accessibilityValue(name)
            .disabled(!catalog.allowsProjects && value == nil)
    }
}

struct WorkshopDestinationPicker: View {
    @Binding var destination: WorkshopRecipe.Destination
    let catalog: WorkshopCatalog

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Project").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                WorkshopProjectMenu(value: $destination.projectID, catalog: catalog, empty: "No project")
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text("Estimate").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                HStack(spacing: 5) {
                    TextField("30", value: $destination.minutes, format: .number.grouping(.never))
                        .monospacedDigit().multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder).frame(width: 49).accessibilityLabel("Minutes")
                    Text("min").font(.callout).foregroundStyle(.mutedInk)
                    Stepper("Minutes", value: $destination.minutes, in: 1...1440, step: 5).labelsHidden()
                        .accessibilityLabel("Change estimate by five minutes")
                }
            }.frame(width: 102, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text("Priority").font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                Picker("Priority", selection: $destination.priority) {
                    ForEach(0...3, id: \.self) { value in Text(Self.priority(value)).tag(value) }
                }.labelsHidden()
            }.frame(width: 100, alignment: .leading)
        }
    }

    static func priority(_ value: Int) -> String {
        switch value {
        case 1: "Low"
        case 2: "Medium"
        case 3: "High"
        default: "None"
        }
    }
}
