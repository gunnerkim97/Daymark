import SwiftUI
import DaymarkCore

struct TransformComposer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: TransformSession
    let source: TableSource
    @State private var pattern: TransformPattern
    @State private var issue: String?
    @State private var preview = ""
    @State private var missing = false

    init(session: TransformSession, source: TableSource) {
        self.session = session
        self.source = source
        _pattern = State(initialValue: session.pattern ?? TransformPattern([.init(source.columns[0])]))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Build a rule").font(.title3.weight(.semibold))
                Spacer()
                InfoTag("\(pattern.fields.count) / 4 fields", color: .iris)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("Before").frame(width: 73, alignment: .leading)
                    Text("Column").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Use").frame(width: 143, alignment: .leading)
                    Color.clear.frame(width: 28, height: 1)
                }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                ForEach(pattern.fields.indices, id: \.self) { index in
                    field(index)
                }
                HStack {
                    TextField("End", text: $pattern.suffix).frame(width: 73).accessibilityLabel("Last separator")
                        .disableAutocorrection(true)
                    Text("After the last field").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    Button("Add field", systemImage: "plus") {
                        let next = source.columns.first { column in !pattern.fields.contains { $0.column == column } }
                        pattern.fields.append(.init(next ?? source.columns[0], before: " "))
                    }.disabled(pattern.fields.count >= TransformPattern.fieldLimit)
                }
            }.panel(padding: 14)
            Text("Use spaces or punctuation before each field. Leave a box empty to join values directly.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Record \(session.record)").font(.headline)
                    if missing { InfoTag("Review needed", symbol: "exclamationmark.circle", color: .amber, dense: true) }
                }
                ScrollView {
                    Text(verbatim: issue ?? preview).monospacedDigit().lineSpacing(2)
                        .foregroundStyle(issue != nil ? Color.coral : .ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel(padding: 13)
            HStack {
                if !session.correction.isEmpty { Text("Keeps one-time edits").font(.callout).foregroundStyle(.mutedInk) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply rule") {
                    guard model.enabled(.transforms), source.id == session.input?.source.id else { return }
                    session.use(pattern)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(issue != nil)
            }
        }.padding(20).frame(width: 542, height: 472).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onChange(of: pattern, initial: true) { _, _ in update() }
    }

    private func field(_ index: Int) -> some View {
        let current = pattern.fields[index]
        let field = Binding<TransformPattern.Field>(get: {
            pattern.fields.indices.contains(index) ? pattern.fields[index] : current
        }, set: { value in
            if pattern.fields.indices.contains(index) { pattern.fields[index] = value }
        })
        return HStack(spacing: 8) {
            TextField("", text: field.before).frame(width: 73)
                .disableAutocorrection(true).accessibilityLabel("Separator before field \(index + 1)")
            Picker("Column \(index + 1)", selection: field.column) {
                ForEach(source.columns, id: \.self) { column in Text(verbatim: column).tag(column) }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            Picker("Use part \(index + 1)", selection: field.part) {
                ForEach(TransformPattern.Part.allCases, id: \.self) { part in Text(part.title).tag(part) }
            }.labelsHidden().frame(width: 143, alignment: .leading)
            IconButton("Remove field \(index + 1)", "minus.circle") {
                guard pattern.fields.count > 1, pattern.fields.indices.contains(index) else { return }
                pattern.fields.remove(at: index)
            }.disabled(pattern.fields.count < 2)
        }
    }

    private func update() {
        guard session.record >= 2, session.record - 2 < source.rows.count else { return }
        do {
            try pattern.validate()
            // Preview one row instead of recomputing the complete report for each keystroke.
            let sample = try TransformResult.preview(source: source, record: session.record, pattern: pattern)
            issue = nil
            missing = sample == nil
            preview = sample ?? "A required value is missing on this record. You can correct it after applying the rule."
        } catch {
            issue = error.localizedDescription
            missing = false
        }
    }
}
