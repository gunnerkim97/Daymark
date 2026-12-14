import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct BackupSettings: View {
    @EnvironmentObject private var model: Workspace
    @Binding var saving: Bool
    @Binding var checkExport: URL?
    let export: () -> Void
    let open: () -> Void
    let review: (URL, BackupReport) -> Void

    private enum Panel: Identifiable {
        case guide(BackupGuide.Page), report(BackupResult)
        var id: String {
            switch self {
            case .guide: return "guide"
            case .report: return "report"
            }
        }
    }
    private struct Input: Equatable {
        let revision: Int
        let refresh: Int
    }

    @State private var panel: Panel?
    @State private var pending: BackupAction?
    @State private var completed = Set<TransferStep>()
    @State private var status: BackupStatus?
    @State private var issue: String?
    @State private var activity: String?
    @State private var refresh = 0

    var body: some View {
        let input = Input(revision: model.revision, refresh: refresh)
        BackupControls(status: status, issue: issue, activity: activity,
                       guide: { panel = .guide($0) }, save: chooseDestination, verify: chooseSource)
            .disabled(saving)
            .task(id: input) {
                let workspace = model.db.url
                if status != nil {
                    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                }
                let job = Task.detached(priority: .utility) { try BackupStatus(workspace: workspace) }
                do {
                    let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                    guard !Task.isCancelled else { return }
                    status = value
                    issue = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    status = nil
                    issue = error.localizedDescription
                }
            }
            .onChange(of: checkExport) { _, url in
                if let url {
                    checkExport = nil
                    verify(url)
                }
            }
            .sheet(item: $panel, onDismiss: continueAfterDismiss) { selection in
                switch selection {
                case .guide(let page):
                    BackupGuide(page: page, status: status, done: $completed, action: continueWith)
                case .report(let result):
                    BackupReportSheet(result: result) { continueWith(.preview(result.file, result.report)) }
                }
            }
    }

    private func continueWith(_ value: BackupAction) {
        pending = value
        panel = nil
    }

    private func continueAfterDismiss() {
        guard let action = pending else { return }
        pending = nil
        switch action {
        case .save: chooseDestination()
        case .export: export()
        case .verify: chooseSource()
        case .importJSON: open()
        case .preview(let file, let report): review(file, report)
        }
    }

    private var sqlite: UTType { UTType(filenameExtension: "sqlite") ?? .database }

    private func chooseDestination() {
        guard !saving else { return }
        let picker = NSSavePanel()
        picker.allowedContentTypes = [sqlite]
        let label = DateFormatter()
        label.locale = Locale(identifier: "en_US_POSIX")
        label.dateFormat = "yyyy-MM-dd HHmmss"
        picker.nameFieldStringValue = "Daymark \(label.string(from: Date())).sqlite"
        picker.message = "Choose a new, private location. This unencrypted database includes all records, settings, agent history and routines. API keys stay in Keychain. Recovery adds portable records only."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        save(url)
    }

    private func chooseSource() {
        guard !saving else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [sqlite, .json]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Verify"
        picker.message = "Choose a trusted SQLite backup or Workspace JSON. Daymark tests recovery in a temporary workspace. Your current records stay unchanged."
        guard picker.runModal() == .OK, let url = picker.url else { return }
        verify(url)
    }

    private func save(_ file: URL) {
        let workspace = model.db.url
        saving = true
        activity = "Saving and checking the database…"
        Task { @MainActor in
            defer { activity = nil; saving = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    guard FileManager.default.fileExists(atPath: workspace.path) else {
                        throw DaymarkError("The workspace moved. Reopen Daymark before saving a backup.")
                    }
                    return try BackupFiles.save(from: Database(url: workspace), to: file)
                }.value
                refresh += 1
                panel = .report(BackupResult(file: file, report: result.report, savedReceipt: result.receiptSaved, priorDigest: nil))
            } catch { model.report(error) }
        }
    }

    private func verify(_ file: URL) {
        guard !saving else { return }
        let workspace = model.db.url
        saving = true
        activity = "Testing a temporary restore…"
        Task { @MainActor in
            defer { activity = nil; saving = false }
            do {
                let report = try await Task.detached(priority: .userInitiated) {
                    try BackupFiles.verify(file, workspace: workspace)
                }.value
                panel = .report(BackupResult(file: file, report: report, savedReceipt: nil, priorDigest: status?.receipt?.digest))
            } catch { model.report(error) }
        }
    }
}

struct BackupControls: View {
    let status: BackupStatus?
    let issue: String?
    let activity: String?
    let guide: (BackupGuide.Page) -> Void
    let save: () -> Void
    let verify: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Backup & transfer").font(.headline)
                Spacer()
                Button("What travels?", systemImage: "info.circle") { guide(.scope) }
                    .buttonStyle(.plain).foregroundStyle(.brand)
            }
            HStack(spacing: 12) {
                if let activity {
                    ProgressView().controlSize(.small)
                    Text(activity).foregroundStyle(.mutedInk)
                } else if let issue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                } else if let status {
                    statusLine(status)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Checking the local receipt…").foregroundStyle(.mutedInk)
                }
            }.frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                actions(showIcons: true).fixedSize()
                actions(showIcons: false).fixedSize()
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Button("Save backup…", action: save).buttonStyle(.borderedProminent)
                        Button("Verify file…", action: verify)
                    }
                    Button("Transfer checklist", systemImage: "checklist") { guide(.checklist) }
                }
            }
            Label("Files are unencrypted. Keep a private copy away from this Mac.", systemImage: "lock")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func actions(showIcons: Bool) -> some View {
        HStack(spacing: 9) {
            Button("Save backup…", systemImage: "externaldrive", action: save)
                .buttonStyle(.borderedProminent).help("Save and verify a complete SQLite copy")
            Button("Verify file…", action: verify).help("Test a SQLite backup or Workspace JSON in a temporary workspace")
            if showIcons {
                Button("Transfer checklist", systemImage: "checklist") { guide(.checklist) }
            } else {
                Button("Transfer checklist") { guide(.checklist) }
            }
        }
    }

    @ViewBuilder private func statusLine(_ status: BackupStatus) -> some View {
        if let receipt = status.receipt {
            let changes = status.changed.count
            let color: Color = changes > 0 || receipt.testedRecords == nil ? .amber : .good
            let title = changes == 0 ? "No changes" : changes == 1 ? "1 category changed" : "\(changes) categories changed"
            Button { guide(.receipt) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.checkmark").foregroundStyle(color)
                        .font(.system(size: 18)).frame(width: 36, height: 36)
                        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(receipt.testedRecords == nil ? "Database check only" : "Last verified backup")
                            .fontWeight(.medium)
                        Text(receipt.verifiedAt.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.mutedInk).font(.callout).monospacedDigit()
                    }
                    Spacer(minLength: 2)
                    InfoTag(title, color: color)
                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).imageScale(.small)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Compare current records with the last verified backup")
        } else {
            Image(systemName: "externaldrive").foregroundStyle(.tide).font(.system(size: 17))
                .frame(width: 36, height: 36).background(Color.tide.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text("No verified backup on record").fontWeight(.medium)
                Text("Save the complete database or use Workspace JSON below to move selected work.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
