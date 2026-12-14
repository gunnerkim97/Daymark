import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct ArchiveSettings: View {
    @EnvironmentObject private var model: Workspace
    @State private var plan: ArchivePreview?
    @State private var exportPlan: ArchiveExport?
    @State private var projects: ProjectFolder?
    @State private var selectedFile = ""
    @State private var working = false
    @State private var message: String?
    @State private var resultURL: URL?

    @State private var backupBusy = false
    @State private var checkExport: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            BackupSettings(saving: $backupBusy, checkExport: $checkExport,
                           export: prepareExport, open: { open(.json) },
                           review: { load($0, format: $1.format, reviewed: $1) })
                .disabled(working)
            archive.disabled(backupBusy)
        }
    }

    private var archive: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Import & export").font(.headline)
                Spacer()
                if working { ProgressView().controlSize(.small) }
            }
            row(.json, icon: "doc.text", color: .brand, title: "Workspace JSON",
                detail: "Choose projects, tasks, notes and planning records to move between Macs.")
            if model.enabled(.projects) && model.enabled(.tasks) {
                Divider()
                row(icon: "folder", color: .tide, title: "Project folder",
                    detail: model.enabled(.library) ? "Read selected projects, tasks and linked notes as Markdown files." :
                        "Read selected projects and tasks as Markdown files.") {
                    Button("Export…") { prepareFolder() }.accessibilityLabel("Export project folder")
                }
            }
            if model.enabled(.tasks) {
                Divider()
                row(.csv, icon: "tablecells", color: .good, title: "Tasks CSV",
                    detail: "Save all tasks for a spreadsheet or import a list from another planner.")
            }
            Divider()
            row(.sqlite, icon: "clock.arrow.circlepath", color: .iris, title: "Recover from a backup",
                detail: "Choose records from a trusted Daymark SQLite backup.")
            Label("Portable files exclude accounts, connections, jobs and agent history.", systemImage: "lock")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let message {
                HStack {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.good).lineLimit(3)
                    Spacer()
                    if let resultURL {
                        if resultURL.pathExtension.lowercased() == "json" {
                            Button("Verify file") { checkExport = resultURL }.disabled(working)
                        }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([resultURL]) }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .sheet(item: $exportPlan) { export in
                ArchiveExportReview(export: export, disabled: model.prefs.disabled) { sections in
                    save(reviewed: export, sections: sections)
                }
            }
            .sheet(item: $projects) { snapshot in
                ArchiveProjectFolder(snapshot: snapshot, location: chooseFolder) { url in
                    projects = nil
                    resultURL = url
                    message = "Saved \(url.lastPathComponent)"
                }
            }
            .sheet(item: $plan) { preview in
                ArchiveReview(preview: preview, filename: selectedFile,
                              disabled: model.prefs.disabled, alerts: model.prefs.alerts) { count, backup in
                    model.reload()
                    message = "Added \(count) \(count == 1 ? "record" : "records"). Backup saved."
                    resultURL = backup
                    plan = nil
                    model.toast("Import complete")
                }
            }
    }

    private func row(_ format: ArchiveFormat, icon: String, color: Color, title: String, detail: String) -> some View {
        row(icon: icon, color: color, title: title, detail: detail) {
            if format == .sqlite {
                Button("Recover…") { open(format) }.accessibilityLabel(title)
            } else {
                Button("Import…") { open(format) }.accessibilityLabel("Import \(title)")
                Button("Export…") {
                    if format == .json { prepareExport() } else { save() }
                }.accessibilityLabel("Export \(title)")
            }
        }
    }

    private func row<Actions: View>(icon: String, color: Color, title: String, detail: String,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.title3).foregroundStyle(color)
                .frame(width: 34, height: 34).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8, content: actions).fixedSize().disabled(working)
        }
    }

    private func open(_ format: ArchiveFormat) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [type(format)]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Preview"
        panel.message = format == .sqlite
            ? "Choose a trusted Daymark backup saved from Settings."
            : format == .csv ? "Choose a UTF-8 CSV with a title, task or name column." : "Choose an exported Daymark workspace."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, format: format)
    }

    private func load(_ url: URL, format: ArchiveFormat, reviewed: BackupReport? = nil) {
        selectedFile = url.lastPathComponent
        working = true
        message = nil
        resultURL = nil
        let dbURL = model.db.url
        Task { @MainActor in
            defer { working = false }
            do {
                plan = try await Task.detached(priority: .userInitiated) {
                    let reader = try Database(url: dbURL)
                    if let reviewed { return try BackupFiles.preview(url, reviewed: reviewed, in: reader) }
                    return try ArchiveIO.preview(file: url, format: format, in: reader)
                }.value
            } catch { model.report(error) }
        }
    }

    private func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Save folder"
        panel.message = "Daymark will create a new folder here. Choose a private location for these readable files."
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func prepareFolder() {
        let dbURL = model.db.url
        let includeLibrary = model.enabled(.library)
        working = true
        message = nil
        resultURL = nil
        Task { @MainActor in
            defer { working = false }
            do {
                projects = try await Task.detached(priority: .userInitiated) {
                    try ProjectFolder(in: Database(url: dbURL), includeLibrary: includeLibrary)
                }.value
            } catch { model.report(error) }
        }
    }

    private func prepareExport() {
        let dbURL = model.db.url
        working = true
        message = nil
        resultURL = nil
        Task { @MainActor in
            defer { working = false }
            do {
                exportPlan = try await Task.detached(priority: .userInitiated) {
                    try ArchiveIO.workspace(in: Database(url: dbURL))
                }.value
            } catch { model.report(error) }
        }
    }

    private func save(reviewed: ArchiveExport? = nil, sections: Set<ArchiveSection> = []) {
        let format: ArchiveFormat = reviewed == nil ? .csv : .json
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type(format)]
        panel.nameFieldStringValue = format == .csv ? "Daymark Tasks.csv" : "Daymark Workspace.json"
        let names = model.enabled(.projects)
        panel.message = format == .csv ?
            (names ? "The CSV contains all tasks, task notes and project names. Choose a private location." :
                "The CSV contains all tasks and task notes. Project names are hidden. Choose a private location.") :
            "This export is readable text. Choose a private location."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportPlan = nil
        let dbURL = model.db.url
        do { try BackupFiles.checkLocation(url, separateFrom: dbURL) }
        catch { model.report(error); return }
        working = true
        message = nil
        resultURL = nil
        Task { @MainActor in
            defer { working = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let data = try reviewed?.data(sections: sections) ??
                        ArchiveIO.taskCSV(from: Database(url: dbURL), includeProjectNames: names)
                    try data.write(to: url, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }.value
                message = "Saved \(url.lastPathComponent)"
                resultURL = url
            } catch { model.report(error) }
        }
    }

    private func type(_ format: ArchiveFormat) -> UTType {
        switch format {
        case .json: return .json
        case .csv: return .commaSeparatedText
        case .sqlite: return UTType(filenameExtension: "sqlite") ?? .data
        }
    }
}

struct ArchiveReview: View {
    @Environment(\.dismiss) private var dismiss
    let preview: ArchivePreview
    let filename: String
    let merged: (Int, URL) -> Void
    let disabled: Set<ModuleID>
    let alerts: Bool
    @State private var selected: Set<ArchiveSection>
    @State private var restoreReminders: Bool
    @State private var showDetails = false
    @State private var applying = false
    @State private var problem: String?

    init(preview: ArchivePreview, filename: String, disabled: Set<ModuleID>, alerts: Bool,
         merged: @escaping (Int, URL) -> Void) {
        self.preview = preview
        self.filename = filename
        self.disabled = disabled
        self.alerts = alerts
        self.merged = merged
        let defaults = preview.counts.filter { $0.added > 0 && !disabled.contains($0.id.module) }.map(\.id)
        _selected = State(initialValue: Set(defaults))
        _restoreReminders = State(initialValue: !alerts)
    }

    private var hasDetails: Bool {
        !preview.conflicts.isEmpty || !preview.ignoredColumns.isEmpty || preview.skippedTimers > 0 || preview.ignoredRunLinks > 0 ||
        (selected.contains(.tasks) && !disabled.contains(.tasks) && !preview.samples.isEmpty)
    }

    private var total: Int {
        preview.counts.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.added }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                Text("Review import").font(.title2.bold()).fixedSize()
                Spacer(minLength: 0)
                Label(filename, systemImage: "doc").foregroundStyle(.mutedInk)
                    .lineLimit(1).truncationMode(.middle).help(filename)
                if hasDetails && preview.counts.count > 7 {
                    Button("Inspect records") { showDetails = true }
                        .popover(isPresented: $showDetails) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 9) {
                                    details
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                            }.frame(width: 360, height: 276)
                        }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    totals
                    if preview.counts.count <= 7 { details }
                }.padding(.vertical, 3).padding(.trailing, 4)
            }.frame(height: preview.counts.count > 7 ? CGFloat(preview.counts.count) * 22 + 60 : 285)
            ArchiveLinkNotice(missing: preview.unresolvedLinks(in: selected),
                              related: preview.missingSections(in: selected), selected: $selected)
                .disabled(applying)
            if preview.reminderCount > 0 && selected.contains(.tasks) {
                Toggle("Keep reminders for open tasks (\(preview.reminderCount))", isOn: $restoreReminders)
                    .help(alerts ? "Task notifications are on. Kept reminders may send alerts." :
                            "Task notifications are off. This preserves reminder times without enabling alerts.")
                    .disabled(applying)
            }
            Divider()
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else if preview.additions == 0 {
                Label("No new records to add. Your workspace will stay unchanged.", systemImage: "info.circle")
                    .foregroundStyle(.mutedInk)
            } else {
                Text("Your current records stay unchanged. Daymark makes a local backup before adding new records.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if applying { ProgressView().controlSize(.small) }
                Spacer()
                Button(preview.additions == 0 ? "Close" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(applying)
                if preview.additions > 0 {
                    Button(total == 1 ? "Import 1 record" : "Import \(total) records", action: apply)
                        .keyboardShortcut(.defaultAction).disabled(total == 0 || applying || problem != nil)
                }
            }
        }.padding(22).frame(width: 546).interactiveDismissDisabled(applying)
    }

    private var totals: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Content").frame(maxWidth: .infinity, alignment: .leading)
                Text("New").frame(width: 55, alignment: .trailing)
                Text("Identical").frame(width: 72, alignment: .trailing)
                Text("Conflicts").frame(width: 71, alignment: .trailing)
            }.foregroundStyle(.mutedInk).font(.system(size: 12, weight: .medium))
            if preview.counts.isEmpty {
                Text("No restorable records in this file.").frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(preview.counts) { row in
                HStack {
                    Toggle(isOn: Binding(get: { selected.contains(row.id) && row.added > 0 }, set: {
                        if $0 { selected.insert(row.id) } else { selected.remove(row.id) }
                    })) {
                        HStack(spacing: 6) {
                            Text(row.id.rawValue)
                            if disabled.contains(row.id.module) {
                                InfoTag("Module off", color: .mutedInk, dense: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).disabled(row.added == 0 || applying)
                    Text("\(row.added)").frame(width: 55, alignment: .trailing)
                        .foregroundStyle(selected.contains(row.id) && row.added > 0 ? Color.brand : .mutedInk)
                    Text("\(row.unchanged)").frame(width: 72, alignment: .trailing)
                    Text("\(row.conflicts)").frame(width: 71, alignment: .trailing)
                        .foregroundStyle(row.conflicts > 0 ? Color.amber : .mutedInk)
                }.monospacedDigit().accessibilityElement(children: .combine)
                    .accessibilityValue("\(row.added) new, \(row.unchanged) identical, \(row.conflicts) conflicts")
            }
        }.panel(padding: 12)
    }

    @ViewBuilder private var details: some View {
        if !preview.conflicts.isEmpty {
            Text("Conflicts keep your local version.").fontWeight(.medium)
            ForEach(preview.conflicts.indices, id: \.self) { index in
                let item = preview.conflicts[index]
                HStack {
                    InfoTag(item.section.rawValue, color: .amber, dense: true)
                    Text(disabled.contains(item.section.module) ? "Module off" : item.title).lineLimit(1).foregroundStyle(.mutedInk)
                }.accessibilityElement(children: .combine)
            }
        }
        if !preview.ignoredColumns.isEmpty {
            Text("Ignored columns").fontWeight(.medium)
            TagFlow {
                ForEach(preview.ignoredColumns.indices, id: \.self) { index in
                    let name = preview.ignoredColumns[index]
                    InfoTag(name.isEmpty ? "Unnamed column" : name, color: .mutedInk)
                }
            }
        }
        if preview.ignoredRunLinks > 0 {
            Text("Imported records skip links to agent runs. Your local links stay unchanged.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
        if preview.skippedTimers > 0 {
            Text("Unfinished focus sessions are skipped.").foregroundStyle(.mutedInk)
        }
        if selected.contains(.tasks) && !disabled.contains(.tasks) && !preview.samples.isEmpty {
            Text("New tasks").fontWeight(.medium)
            ForEach(preview.samples.indices, id: \.self) {
                Label(preview.samples[$0], systemImage: "circle").lineLimit(1).foregroundStyle(.mutedInk)
            }
        }
    }

    private func apply() {
        guard total > 0 && !applying else { return }
        let count = total
        let sections = selected
        let reminders = restoreReminders
        let plan = preview
        applying = true
        Task { @MainActor in
            do {
                let file = try await Task.detached(priority: .userInitiated) { try plan.merge(sections: sections, restoreReminders: reminders) }.value
                merged(count, file)
            } catch {
                problem = error.localizedDescription
                applying = false
            }
        }
    }
}
