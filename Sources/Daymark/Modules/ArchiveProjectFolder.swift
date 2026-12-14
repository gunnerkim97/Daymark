import SwiftUI
import DaymarkCore

/// Choose the projects first. No linked note is selected by that choice.
struct ArchiveProjectFolder: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: ProjectFolder
    let location: () -> URL?
    let saved: (URL) -> Void
    @State private var selected = Set<UUID?>()
    @State private var completed = false
    @State private var taskNotes = false
    @State private var query = ""
    @State private var review: ProjectFolderReview?
    @State private var working = false
    @State private var problem: String?

    private func available(_ group: ProjectFolder.Group) -> Bool {
        group.id != nil || completed || group.openCount > 0
    }

    var body: some View {
        if let review {
            ArchiveFolderFiles(review: review, back: { self.review = nil }, location: location, saved: saved)
        } else {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("Export project folder").font(.title2.bold())
                    Spacer()
                    InfoTag("Markdown", symbol: "folder", color: .tide)
                }
                if snapshot.groups.isEmpty {
                    EmptyPanel("No projects to export", symbol: "folder",
                               message: "Create a project, restore an archived project or add a task to your inbox.")
                        .frame(height: 154).panel()
                } else {
                    Text("Each file includes the project description, open milestones, tasks and checklists.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    choices
                    HStack(spacing: 20) {
                        Toggle("Include completed work", isOn: $completed)
                            .help("Add completed tasks and milestones.")
                            .onChange(of: completed) { _, value in
                                if !value, snapshot.groups.contains(where: { $0.id == nil && $0.openCount == 0 }) {
                                    selected.remove(nil)
                                }
                            }
                        Toggle("Include task notes", isOn: $taskNotes)
                            .help("Add the text in the notes field of each included task.")
                    }.toggleStyle(.checkbox)
                }
                if let problem { Text(problem).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
                Divider()
                HStack {
                    Button(snapshot.groups.isEmpty ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    if !snapshot.groups.isEmpty {
                        Button("Review files", action: prepare).keyboardShortcut(.defaultAction)
                            .disabled(selected.isEmpty)
                    }
                }
            }.padding(22).frame(width: 548).disabled(working).interactiveDismissDisabled(working)
        }
    }

    private var choices: some View {
        let rows = query.isEmpty ? snapshot.groups : snapshot.groups.filter { $0.title.localizedStandardContains(query) }
        let matches = Set(rows.filter(available).map(\.id))
        let all = !matches.isEmpty && matches.isSubset(of: selected)
        return VStack(spacing: 8) {
            HStack {
                Text("\(selected.count) selected").fontWeight(.medium).monospacedDigit().fixedSize()
                Spacer()
                if snapshot.groups.count > 6 {
                    TextField("Find a project", text: $query).textFieldStyle(.roundedBorder)
                        .frame(width: 200).accessibilityLabel("Find a project")
                }
                Button(all ? (query.isEmpty ? "Select none" : "Clear matches") :
                        (query.isEmpty ? "Select all" : "Select matches")) {
                    if all { selected.subtract(matches) } else { selected.formUnion(matches) }
                }.buttonStyle(.plain).foregroundStyle(.brand).disabled(matches.isEmpty)
            }
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        if rows.isEmpty {
                            Text("No matching projects.").foregroundStyle(.mutedInk).padding(.top, 10)
                        }
                        ForEach(rows) { group in
                            Toggle(isOn: Binding(get: { selected.contains(group.id) }, set: { value in
                                if value { selected.insert(group.id) } else { selected.remove(group.id) }
                            })) {
                                HStack(spacing: 10) {
                                    FolderProjectLabel(group: group)
                                    Spacer(minLength: 0)
                                    Text(group.openCount.formatted()).foregroundStyle(.brand)
                                        .frame(width: 55, alignment: .trailing)
                                    Text(group.completedCount.formatted()).foregroundStyle(completed ? Color.good : .mutedInk)
                                        .frame(width: 55, alignment: .trailing)
                                }.monospacedDigit()
                            }.toggleStyle(.checkbox).disabled(!available(group)).frame(height: 33)
                                .accessibilityLabel("\(group.title), \(group.openCount) open tasks, \(group.completedCount) completed tasks")
                        }
                    } header: {
                        VStack(spacing: 6) {
                            HStack(spacing: 10) {
                                Text("Project")
                                Spacer()
                                Text("Open").frame(width: 55, alignment: .trailing)
                                Text("Done").frame(width: 55, alignment: .trailing)
                            }.font(.callout).foregroundStyle(.mutedInk)
                            Divider()
                        }.frame(height: 29).background(.paper)
                    }
                }.padding(.trailing, 5)
            }.frame(height: 29 + min(6, CGFloat(snapshot.groups.count)) * 33).panel(padding: 12)
        }
    }

    private func prepare() {
        guard !selected.isEmpty, !working else { return }
        let snapshot = snapshot, selection = selected, done = completed, details = taskNotes
        problem = nil
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                review = try await Task.detached(priority: .userInitiated) {
                    try snapshot.review(projects: selection, completed: done, taskNotes: details)
                }.value
            } catch { problem = error.localizedDescription }
        }
    }
}

struct FolderProjectLabel: View {
    let group: ProjectFolder.Group
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: group.id == nil ? "tray" : "folder.fill")
                .foregroundStyle(group.color.map(Color.project) ?? .mutedInk)
                .frame(width: 17).accessibilityHidden(true)
            Text(group.title).lineLimit(1).help(group.title)
        }
    }
}
