import SwiftUI
import DaymarkCore

struct BackupChecksum: View {
    let digest: String
    var compare: (() -> Void)? = nil
    @State private var copied = false

    var body: some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 5) {
                Text("SHA-256").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.mutedInk)
                Text(verbatim: String(digest.prefix(32)) + "\n" + String(digest.suffix(32)))
                    .font(.system(size: 12, design: .monospaced)).lineSpacing(2)
                    .accessibilityLabel(digest).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let compare {
                Button("Compare…", action: compare).fixedSize().help("Check a SHA-256 from the original Mac")
            }
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(digest, forType: .string)
            }.fixedSize().help("Copy the full SHA-256 checksum")
        }
    }
}

struct BackupResult {
    let file: URL
    let report: BackupReport
    /// A nil value indicates a manual check. Only explicit saves update the receipt.
    let savedReceipt: Bool?
    let priorDigest: String?
}

struct BackupReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let result: BackupResult
    let review: () -> Void
    @State private var expected: String?
    @FocusState private var pasteTarget: Bool

    init(result: BackupResult, expected: String? = nil, review: @escaping () -> Void) {
        self.result = result
        self.review = review
        _expected = State(initialValue: expected)
    }

    private var report: BackupReport { result.report }
    private var saved: Bool { result.savedReceipt != nil }
    private var canReview: Bool { (expected.map(report.compare) ?? .match) == .match }
    private var title: String {
        if expected != nil { return "Compare checksums" }
        if report.recovery == nil { return saved ? "Database saved" : "Checksum matched" }
        return saved ? "Backup verified" : "File verified"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if expected != nil {
                    Image(systemName: "doc.on.doc").foregroundStyle(.brand).font(.title2)
                } else {
                    Image(systemName: report.recovery == nil ? "externaldrive" : "checkmark.seal.fill")
                        .foregroundStyle(report.recovery == nil ? Color.amber : .good).font(.title2)
                }
                Text(title).font(.title2.bold())
                Spacer()
                if expected == nil, !saved, report.format == .sqlite, let prior = result.priorDigest {
                    if report.digest == prior {
                        InfoTag("Matches last backup", symbol: "checkmark.circle", color: .good)
                    } else {
                        InfoTag("Different copy", symbol: "doc.on.doc", color: .mutedInk)
                    }
                }
                InfoTag(report.format == .sqlite ? "SQLite" : "Workspace JSON", color: report.format == .sqlite ? .iris : .brand)
            }
            Text(result.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                .help(result.file.lastPathComponent).foregroundStyle(.mutedInk)
            HStack(spacing: 12) {
                Fact(label: "Test restore", value: report.recovery.map { item in
                    item.total == 1 ? "1 record" : "\(item.total.formatted()) records"
                } ?? "Unavailable", symbol: "tray.and.arrow.down", color: report.recovery == nil ? .amber : .good)
                Divider().frame(height: 34)
                Fact(label: "File size", value: ByteCountFormatter.string(fromByteCount: Int64(report.bytes), countStyle: .file),
                     symbol: "externaldrive")
                Divider().frame(height: 34)
                Fact(label: "Checked", value: report.checkedAt.formatted(date: .omitted, time: .standard), symbol: "clock")
            }.panel(padding: 11)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if result.savedReceipt == false {
                        warning("No new verification receipt was stored. Save this checksum separately.")
                    }
                    if let limitation = report.limitation { warning(limitation) }
                    if let summary = report.recovery { recovery(summary) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
            }
            if let expected {
                compare(expected)
            } else {
                BackupChecksum(digest: report.digest, compare: saved ? nil : { self.expected = "" }).panel(padding: 11)
                Text(saved ? "This backup is unencrypted. Keep it in a private location." :
                        "Compare the checksum with a copy from a trusted source.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if saved {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result.file]) }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                if !saved, let check = report.recovery, check.total > 0 {
                    Button("Review import…") {
                        if canReview { review() }
                    }.buttonStyle(.borderedProminent).disabled(!canReview)
                        .help("Compare this file with the current workspace before adding records")
                }
            }
        }.padding(20).frame(width: 544, height: 494).foregroundStyle(.ink).tint(.brand)
    }

    @ViewBuilder private func compare(_ input: String) -> some View {
        let answer = report.compare(input)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Compare with the original SHA-256").font(.callout.weight(.medium))
                Spacer()
                Button("Clear comparison") { expected = nil }
                    .buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
            }
            TextField("Paste all 64 digits", text: Binding(get: { expected ?? "" }, set: { text in
                expected = text.utf8.count > 256 ? String(text.prefix(256)) + "…" : text
            })).font(.system(size: 12, design: .monospaced)).textFieldStyle(.roundedBorder)
                .focused($pasteTarget).onAppear { pasteTarget = true }
        }.panel(padding: 11)
        Group {
            switch answer {
            case .empty: Text("Paste the checksum you copied on the other Mac.").foregroundStyle(.mutedInk)
            case .invalid: Label("Use 64 hexadecimal digits from a SHA-256 checksum.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber)
            case .different: Label("Checksums differ. Check the source before importing.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.coral)
            case .match: Label("The two checksums match.", systemImage: "checkmark.circle.fill").foregroundStyle(.good)
            }
        }.font(.callout)
    }

    @ViewBuilder private func recovery(_ summary: BackupRecovery) -> some View {
        let categories = ArchiveSection.allCases.filter { summary.counts[$0, default: 0] > 0 }
        VStack(alignment: .leading, spacing: 8) {
            if categories.isEmpty {
                Label("No portable records in this file.", systemImage: "tray").foregroundStyle(.mutedInk)
            } else {
                HStack {
                    Text("Recovered in a temporary workspace").font(.headline)
                    Spacer()
                    if categories.count > 4 {
                        Text("\(categories.count) categories").font(.caption).foregroundStyle(.mutedInk)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(categories, id: \.self) { category in
                        HStack(spacing: 6) {
                            Image(systemName: category.symbol).foregroundStyle(category.module.color)
                                .frame(width: 17).accessibilityHidden(true)
                            Text(category.rawValue).font(.callout).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(summary.counts[category, default: 0].formatted()).monospacedDigit().fontWeight(.medium)
                        }.padding(.horizontal, 9).padding(.vertical, 6)
                            .background(.wash, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            Text("The test workspace was removed. Your current records are unchanged.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if summary.unresolved > 0 || summary.conflicts > 0 || summary.skippedTimers > 0 || summary.skippedRunLinks > 0 {
                TagFlow {
                    if summary.unresolved > 0 {
                        InfoTag("Unresolved links \(summary.unresolved)", symbol: "link", color: .amber)
                    }
                    if summary.conflicts > 0 { InfoTag("Conflicts skipped \(summary.conflicts)", color: .amber) }
                    if summary.skippedTimers > 0 { InfoTag("Unfinished timers skipped \(summary.skippedTimers)", color: .mutedInk) }
                    if summary.skippedRunLinks > 0 { InfoTag("Agent links skipped \(summary.skippedRunLinks)", color: .mutedInk) }
                }
            }
            if report.format == .sqlite {
                Text("Settings, model history and routines stay in the backup. Recovery skips them.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 11)
    }

    private func warning(_ description: String) -> some View {
        Label(description, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
    }
}
