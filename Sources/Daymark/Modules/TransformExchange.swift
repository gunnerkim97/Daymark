import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct TransformCorrection: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: TransformSession
    let source: TableSource
    let item: TransformResult.Row
    let pattern: TransformPattern
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Record \(item.record)").font(.title3.weight(.semibold))
                if item.corrected { InfoTag("Edited", symbol: "pencil", color: .tide, dense: true) }
                if item.duplicate { InfoTag("Repeated", color: .iris, dense: true) }
                Spacer()
                if let caution = item.caution { InfoTag(caution.title, color: .amber) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(source.columns.indices, id: \.self) { index in
                        let column = source.columns[index]
                        let cell = source.rows[item.record - 2][index]
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: column).foregroundStyle(item.missing.contains(column) ? Color.coral : .mutedInk)
                                .frame(width: 128, alignment: .leading)
                            Text(verbatim: cell.isEmpty ? "Empty" : cell).textSelection(.enabled)
                                .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                        }.fixedSize(horizontal: false, vertical: true)
                        Divider()
                    }
                    if item.corrected {
                        let initial = try? TransformResult.preview(source: source, record: item.record, pattern: pattern)
                        Text("Before this edit").font(.headline)
                        Text(verbatim: initial ?? "Missing value").textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.trailing, 6)
            }.panel(padding: 12)
            HStack {
                Text("One-time edit").font(.headline)
                Spacer()
                Text("The rule stays the same.").font(.callout).foregroundStyle(.mutedInk)
            }
            TextEditor(text: $text).font(.body).scrollContentBackground(.hidden).disableAutocorrection(true)
                .accessibilityLabel("Result for this record").frame(height: 54).panel(padding: 10)
            Group {
                if text.utf8.count > 32_768 { Text("Shorten this edit to 32 KB.").foregroundStyle(.coral) }
                else if let flag = TransformResult.caution(text) {
                    Text(flag == .missing ? "Enter a value to use for this record." : flag.reason).foregroundStyle(.amber)
                } else { Text("Only this result will change.").foregroundStyle(.mutedInk) }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                if item.corrected { Button("Reset to rule") { commit(nil) } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use edit") { commit(text) }.keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.utf8.count > 32_768 || TransformResult.caution(text) == .missing || text == item.value)
            }
        }.padding(20).frame(width: 492, height: 475).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { text = item.value ?? "" }
    }

    private func commit(_ value: String?) {
        guard model.enabled(.transforms), session.input?.source.id == source.id,
              session.pattern == pattern, !session.working else { return }
        session.correct(item.record, value: value)
        dismiss()
    }
}

enum TransformExchange {
    @MainActor
    static func put(_ bytes: Data, on pasteboard: NSPasteboard) throws {
        pasteboard.clearContents()
        guard pasteboard.setString(String(decoding: bytes, as: UTF8.self), forType: .string) else {
            throw DaymarkError("Could not put these results on the pasteboard.")
        }
    }

    static func save(_ result: TransformResult, format: TransformResult.Format, to location: URL, database: URL) throws {
        try BackupFiles.checkLocation(location, separateFrom: database)
        let data = try result.encode(format)
        try data.write(to: location, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.path)
    }
}

struct TransformExport: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let result: TransformResult
    @State private var csv: Bool
    @State private var writing = false
    @State private var error: String?

    init(result: TransformResult) {
        self.result = result
        _csv = State(initialValue: result.warnings == 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Export results").font(.title3.weight(.semibold))
                Spacer()
                InfoTag(result.rows.count == 1 ? "1 record" : "\(result.rows.count) records", color: .tide)
            }
            if result.warnings == 0 {
                Picker("Format", selection: $csv) {
                    Text("CSV").tag(true)
                    Text("JSON").tag(false)
                }.pickerStyle(.segmented)
            } else {
                Label("JSON only until all highlighted records are resolved.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.amber)
            }
            VStack(alignment: .leading, spacing: 9) {
                Text(csv ? "One column with a Result header" : "One JSON object per record").font(.headline)
                Text(csv
                     ? "All results in source order, including one-time edits. Import as Text in your spreadsheet to preserve leading zeros."
                     : "All results, record numbers, review flags and names of missing fields. Missing results have no value key. Keep formula-like text out of spreadsheets.")
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
            Text("The file is readable text. Choose a private location.").font(.callout).foregroundStyle(.mutedInk)
            if let error { Text(error).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if writing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose location…") { choose() }.keyboardShortcut(.defaultAction)
            }
        }.disabled(writing).interactiveDismissDisabled(writing).padding(20).frame(width: 441)
            .background(.canvas).foregroundStyle(.ink).tint(.brand)
    }

    private func choose() {
        guard !model.isPreview, !writing, model.enabled(.transforms) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [csv ? .commaSeparatedText : .json]
        panel.nameFieldStringValue = csv ? "Results.csv" : "Results.json"
        guard panel.runModal() == .OK, let url = panel.url, model.enabled(.transforms) else { return }
        writing = true
        let data = result, format: TransformResult.Format = csv ? .csv : .json, dbURL = model.db.url
        Task {
            defer { writing = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try TransformExchange.save(data, format: format, to: url, database: dbURL)
                }.value
                dismiss()
                model.toast("Saved \(url.lastPathComponent)")
            } catch { self.error = error.localizedDescription }
        }
    }
}
