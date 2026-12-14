import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct ArchiveSettings: View {
    @EnvironmentObject private var model: Workspace
    @State private var plan: ArchivePreview?
    @State private var selectedFile = ""
    @State private var working = false
    @State private var message: String?
    @State private var resultURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Import & export").font(.headline)
                Spacer()
                if working { ProgressView().controlSize(.small) }
            }
            row(.json, icon: "doc.text", color: .brand, title: "Workspace JSON",
                detail: "Move projects, tasks, notes, reflections, focus history and research.")
            Divider()
            row(.csv, icon: "tablecells", color: .good, title: "Tasks CSV",
                detail: "Open tasks in a spreadsheet or bring in a list from another planner.")
            Divider()
            row(.sqlite, icon: "clock.arrow.circlepath", color: .iris, title: "Recover from a backup",
                detail: "Choose records from a trusted Daymark SQLite backup.")
            Label("Imports skip settings, credentials, routines and agent history.", systemImage: "lock")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let message {
                HStack {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.good).lineLimit(3)
                    Spacer()
                    if let resultURL {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([resultURL]) }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .sheet(item: $plan) { preview in
                ArchiveReview(preview: preview, filename: selectedFile) { count, backup in
                    model.reload()
                    message = "Added \(count) \(count == 1 ? "record" : "records"). Backup saved."
                    resultURL = backup
                    plan = nil
                    model.toast("Import complete")
                }
            }
    }

    private func row(_ format: ArchiveFormat, icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon).font(.title3).foregroundStyle(color)
                .frame(width: 34, height: 34).background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if format == .sqlite {
                    Button("Recover…") { open(format) }.accessibilityLabel(title)
                } else {
                    Button("Import…") { open(format) }.accessibilityLabel("Import \(title)")
                    Button("Export…") { save(format) }.accessibilityLabel("Export \(title)")
                }
            }.fixedSize().disabled(working)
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
                    return try ArchiveIO.preview(file: url, format: format, in: reader)
                }.value
            } catch { model.report(error) }
        }
    }

    private func save(_ format: ArchiveFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type(format)]
        panel.nameFieldStringValue = format == .csv ? "Daymark Tasks.csv" : "Daymark Workspace.json"
        panel.message = "This export is readable text. Choose a private location."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let dbURL = model.db.url
        let workspace = dbURL.resolvingSymlinksInPath().path
        guard ![workspace, workspace + "-shm", workspace + "-wal"].contains(url.resolvingSymlinksInPath().path) else {
            model.report(DaymarkError("Choose a location separate from the working database.")); return
        }
        working = true
        message = nil
        resultURL = nil
        Task { @MainActor in
            defer { working = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let data = try ArchiveIO.export(format, from: Database(url: dbURL))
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

private struct ArchiveReview: View {
    @Environment(\.dismiss) private var dismiss
    let preview: ArchivePreview
    let filename: String
    let merged: (Int, URL) -> Void
    @State private var selected = Set(ArchiveSection.allCases)
    @State private var applying = false
    @State private var problem: String?

    private var total: Int {
        preview.counts.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.added }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Review import").font(.title2.bold())
            Label(filename, systemImage: "doc").foregroundStyle(.mutedInk).lineLimit(1).truncationMode(.middle)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    totals
                    details
                }.padding(.vertical, 3).padding(.trailing, 4)
            }.frame(height: 303)
            Divider()
            if let problem {
                Text(problem).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Your current records stay unchanged. Daymark makes a local backup before adding new records.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if applying { ProgressView().controlSize(.small) }
                Spacer()
                Button(total == 0 ? "Close" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction).disabled(applying)
                Button(total == 1 ? "Import 1 record" : "Import \(total) records", action: apply)
                    .keyboardShortcut(.defaultAction).disabled(total == 0 || applying || problem != nil)
            }
        }.padding(24).frame(width: 546).interactiveDismissDisabled(applying)
    }

    private var totals: some View {
        VStack(spacing: 9) {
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
                    Toggle(row.id.rawValue, isOn: Binding(get: { selected.contains(row.id) && row.added > 0 }, set: {
                        if $0 { selected.insert(row.id) } else { selected.remove(row.id) }
                    })).frame(maxWidth: .infinity, alignment: .leading).disabled(row.added == 0 || applying)
                    Text("\(row.added)").frame(width: 55, alignment: .trailing)
                        .foregroundStyle(selected.contains(row.id) && row.added > 0 ? Color.brand : .mutedInk)
                    Text("\(row.unchanged)").frame(width: 72, alignment: .trailing)
                    Text("\(row.conflicts)").frame(width: 71, alignment: .trailing)
                        .foregroundStyle(row.conflicts > 0 ? Color.amber : .mutedInk)
                }.monospacedDigit().accessibilityElement(children: .combine)
                    .accessibilityValue("\(row.added) new, \(row.unchanged) identical, \(row.conflicts) conflicts")
            }
        }.panel(padding: 14)
    }

    @ViewBuilder private var details: some View {
        let missing = preview.unresolvedLinks(in: selected)
        if missing > 0 {
            Label("\(missing) \(missing == 1 ? "link needs" : "links need") records outside this selection. Import the related records to reconnect them.",
                  systemImage: "link").foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
        }
        if !preview.conflicts.isEmpty {
            Text("Conflicts keep your local version.").fontWeight(.medium)
            ForEach(preview.conflicts.indices, id: \.self) { index in
                let item = preview.conflicts[index]
                HStack {
                    InfoTag(item.section.rawValue, color: .amber, dense: true)
                    Text(item.title).lineLimit(1).foregroundStyle(.mutedInk)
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
        if preview.skippedTimers > 0 {
            Text("Unfinished focus sessions are skipped.").foregroundStyle(.mutedInk)
        }
        if selected.contains(.tasks) && !preview.samples.isEmpty {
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
        let plan = preview
        applying = true
        Task { @MainActor in
            do {
                let file = try await Task.detached(priority: .userInitiated) { try plan.merge(sections: sections) }.value
                merged(count, file)
            } catch {
                problem = error.localizedDescription
                applying = false
            }
        }
    }
}
