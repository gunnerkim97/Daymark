import SwiftUI
import DaymarkCore

enum BackupAction {
    case save, export, verify, importJSON, preview(URL, BackupReport)
}

enum TransferStep: Int, CaseIterable {
    case copy, export, verify, bringIn, reconnect

    var title: String {
        switch self {
        case .copy: return "Keep a full copy"
        case .export: return "Choose what to move"
        case .verify: return "Check the transferred file"
        case .bringIn: return "Review the import"
        case .reconnect: return "Reconnect on the new Mac"
        }
    }

    var detail: String {
        switch self {
        case .copy: return "Finish any running timer. Save a SQLite backup on a private drive you’ll keep."
        case .export: return "Select Workspace JSON categories and include related records. Move this file privately."
        case .verify: return "Verify the JSON on both Macs. Confirm that the SHA-256 values match."
        case .bringIn: return "On the new Mac, import the JSON. Check conflicts, links and reminders."
        case .reconnect: return "Review calendar access, model accounts, routines and notification settings."
        }
    }

    var button: (String, BackupAction)? {
        switch self {
        case .copy: return ("Save backup…", .save)
        case .export: return ("Export JSON…", .export)
        case .verify: return ("Verify file…", .verify)
        case .bringIn: return ("Import JSON…", .importJSON)
        case .reconnect: return nil
        }
    }

    static var text: String {
        let heading = "Move Daymark to another Mac\nOpen Settings → Data & tools.\n\n"
        return heading + allCases.map { "\($0.rawValue + 1). \($0.title)\n\($0.detail)" }.joined(separator: "\n\n")
    }
}

extension BackupCategory {
    var title: String {
        if let portable { return portable.rawValue }
        switch self {
        case .liveShow: return "Live cue clock"
        case .writingHistory: return "Writing versions and reviews"
        case .diaryDrafts: return "Unpublished diary drafts"
        case .connections: return "Profiles and team"
        case .proposals: return "Agent proposals"
        case .workerQuestions: return "Worker questions and replies"
        case .runs: return "Agent history"
        case .routines: return "Routines and reading"
        case .usage: return "Usage settings and imports"
        case .preferences: return "Preferences"
        case .layouts: return "Saved layouts"
        case .packs: return "Reading packs and answers"
        case .memory: return "Memory sources, rules and permissions"
        case .updates: return "Decision participants and recorded conversations"
        case .before: return "Personal checks, Memory references, responses and sharing choices"
        case .waits: return "Delivery boards, dependencies, reports and invitation digests"
        case .trials: return "Blind trials, private answers, grades and sharing choices"
        case .days: return "Shared breaks, personal schedules and pins"
        case .planB: return "Plan B comparisons, alternate times and reservation links"
        case .returnWindows: return "Return visits, ready marks, timing rules and sharing choices"
        case .dispatch: return "Trips, stops and reservation links"
        case .figures: return "Paired passages, count units, figure decisions and editor notes"
        case .briefReview: return "Brief requirements, local drafts, checks, saved versions and count access"
        case .paperReturn: return "Printed checklists, sharing and confirmation history"
        case .watchlist: return "Watchlist snapshots, links and reviews"
        case .workshop: return "Workshop recipes and batch history"
        case .listeningFiles: return "Audio references and captions"
        case .proofs: return "Proofs and images"
        case .desks: return "Desks and local bookmarks"
        case .tables: return "Tables and findings"
        default: return "Other local data"
        }
    }
}

struct BackupGuide: View {
    enum Page: String, CaseIterable {
        case checklist = "Transfer checklist", scope = "What travels", receipt = "Last backup"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var page: Page
    @Binding private var done: Set<TransferStep>
    @State private var copied = false
    @State private var expanded: Scope? = .portable
    private let status: BackupStatus?
    private let action: (BackupAction) -> Void

    init(page: Page, status: BackupStatus?, done: Binding<Set<TransferStep>>,
         action: @escaping (BackupAction) -> Void) {
        self.status = status
        self.action = action
        _page = State(initialValue: page)
        _done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Backup & transfer").font(.title2.bold())
                Spacer()
                if page == .checklist {
                    InfoTag("\(done.count) of \(TransferStep.allCases.count)", symbol: "checklist", color: .tide)
                }
            }
            Picker("Backup details", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch page {
                    case .checklist: checklist
                    case .scope: scope
                    case .receipt:
                        if let status, let receipt = status.receipt {
                            BackupComparison(status: status, receipt: receipt)
                        } else {
                            EmptyPanel("No verified backup on record", symbol: "externaldrive",
                                       message: "Save a full backup to record the check time and compare changes later.")
                                .frame(height: 245)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2).padding(.trailing, 4)
            }.id(page)
            Divider()
            HStack {
                if page == .checklist {
                    Button(copied ? "Steps copied" : "Copy steps", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(TransferStep.text, forType: .string)
                    }.help("Copy the instructions without any workspace details")
                } else if page == .scope {
                    if expanded == .database {
                        Button("Save backup…") { action(.save) }
                    } else if expanded == .outside {
                        Button("Show transfer steps") { page = .checklist }
                    } else {
                        Button("Choose JSON categories…") { action(.export) }
                    }
                } else if status?.receipt != nil {
                    Button("Verify a file…") { action(.verify) }
                } else {
                    Button("Save backup…") { action(.save) }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 544, height: 494).foregroundStyle(.ink).tint(.brand)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(TransferStep.allCases, id: \.self) { step in
                if step != .copy { Divider().padding(.vertical, 9) }
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(get: { done.contains(step) }, set: {
                        if $0 { done.insert(step) } else { done.remove(step) }
                    })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).fontWeight(.semibold)
                            Text(step.detail).font(.callout).foregroundStyle(.mutedInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.checkbox)
                    if let (label, request) = step.button {
                        Button(label) { action(request) }.fixedSize()
                    }
                }
            }
        }.padding(.horizontal, 3)
    }

    private enum Scope: String, CaseIterable {
        case portable = "Workspace JSON", database = "Full database", outside = "Outside both files"
        var symbol: String {
            switch self {
            case .portable: return "doc.text"
            case .database: return "externaldrive.fill"
            case .outside: return "key"
            }
        }
        var color: Color {
            switch self {
            case .portable: return .brand
            case .database: return .iris
            case .outside: return .tide
            }
        }
        var tag: String {
            switch self {
            case .portable: return "Selective import"
            case .database: return "SQLite"
            case .outside: return "Local setup"
            }
        }
    }

    @ViewBuilder private var scope: some View {
        ForEach(Scope.allCases, id: \.self) { section in
            VStack(alignment: .leading, spacing: 9) {
                Button { expanded = expanded == section ? nil : section } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.symbol).font(.system(size: 15))
                            .foregroundStyle(section.color).frame(width: 20)
                        Text(section.rawValue).font(.headline)
                        Spacer()
                        InfoTag(section.tag, color: section.color, dense: true)
                        Image(systemName: expanded == section ? "chevron.down" : "chevron.right")
                            .foregroundStyle(.mutedInk).frame(width: 16).imageScale(.small)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityValue(expanded == section ? "Expanded" : "Collapsed")
                if expanded == section {
                    switch section {
                    case .portable:
                        Text("Select categories to move. Focus includes finished sessions. Briefings include your intentions and priorities.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 8) {
                            ForEach(ArchiveSection.allCases, id: \.self) { category in
                                HStack(spacing: 5) {
                                    Image(systemName: category.symbol).foregroundStyle(category.module.color)
                                        .frame(width: 16).accessibilityHidden(true)
                                    Text(category.rawValue).font(.callout).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    case .database:
                        Text("The full copy includes disabled modules. Recovery can add the same categories as Workspace JSON.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        Text("Kept in the database copy only").font(.callout.weight(.semibold))
                        TagFlow {
                            ForEach(BackupCategory.allCases.filter { $0.portable == nil && $0 != .other }, id: \.self) { group in
                                InfoTag(group.title, color: .iris, dense: true)
                            }
                        }
                        Text("Also includes active timers, reviewed alerts and local links to agent runs.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    case .outside:
                        Text("Keep access to your accounts and reinstall the tools you use on the new Mac.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        TagFlow {
                            ForEach(["Keychain secrets", "CLI sign-ins", "Calendar access", "System permissions",
                                     "Installed helpers", "Local model files"], id: \.self) { name in
                                InfoTag(name, color: .tide, dense: true)
                            }
                        }
                        Text("Anything you type into a task, note or prompt can appear in a file.")
                            .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.panel(padding: 12)
        }
    }
}

private struct BackupComparison: View {
    let status: BackupStatus
    let receipt: BackupReceipt

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Last verified backup", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Text(receipt.verifiedAt.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
            }
            Text(receipt.testedRecords.map { total in
                if total == 0 { return "The file had no portable records." }
                return total == 1 ? "Tested recovery of 1 portable record." : "Tested recovery of \(total.formatted()) portable records."
            } ?? "Only database integrity was checked. This file exceeded the recovery limit.")
                .font(.callout).foregroundStyle(receipt.testedRecords == nil ? Color.amber : .mutedInk)
            BackupChecksum(digest: receipt.digest)
        }.panel(padding: 13)
        let ordered = status.changed + BackupCategory.allCases.filter { !status.changed.contains($0) && status.count($0) > 0 }
        if !ordered.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Database records").fontWeight(.semibold)
                    Spacer()
                    Text("Backup").frame(width: 64, alignment: .trailing)
                    Text("Now").frame(width: 64, alignment: .trailing)
                }.font(.callout).foregroundStyle(.mutedInk)
                ForEach(ordered, id: \.self) { group in
                    let previous = receipt.count(group), current = status.count(group)
                    HStack {
                        Text(group.title)
                        Spacer(minLength: 4)
                        if status.changed.contains(group) {
                            InfoTag(previous == current ? "Edited" : "Changed", color: .amber, dense: true)
                        }
                        Text(previous.formatted()).frame(width: 64, alignment: .trailing).foregroundStyle(.mutedInk)
                        Text(current.formatted()).frame(width: 64, alignment: .trailing)
                    }.monospacedDigit().accessibilityElement(children: .combine)
                        .accessibilityValue("\(previous) in backup, \(current) now")
                }
            }.panel(padding: 13)
        }
        Text("This receipt uses local counts and checksums. Verify the file again to check the copy you have today.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }
}
