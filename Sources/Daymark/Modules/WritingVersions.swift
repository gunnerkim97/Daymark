import SwiftUI
import DaymarkCore

struct WritingVersions: View {
    @ObservedObject var room: WritingSession
    let book: Manuscript
    let width: CGFloat
    @State private var source: UUID?
    @State private var target: UUID?

    private var from: ManuscriptVersion? {
        room.versions.first { $0.id == source } ?? room.versions.first
    }
    private var to: ManuscriptVersion? { room.versions.first { $0.id == target && $0.id != from?.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Versions").font(.title3.bold())
                Spacer()
                Button("Save version…", systemImage: "plus") { room.present(.version) }
                    .buttonStyle(.borderedProminent)
            }
            if let from {
                HStack(spacing: 9) {
                    Picker("From", selection: Binding(get: { from.id }, set: { source = $0; if target == source { target = nil } })) {
                        ForEach(room.versions) { version in
                            Text(verbatim: name(version)).tag(version.id)
                        }
                    }
                    Image(systemName: "arrow.right").foregroundStyle(.mutedInk).accessibilityHidden(true)
                    Picker("To", selection: $target) {
                        Text("Current draft").tag(UUID?.none)
                        ForEach(room.versions.filter { $0.id != from.id }) { version in
                            Text(verbatim: name(version)).tag(Optional(version.id))
                        }
                    }
                }
                let changes = WritingChange.compare(from.snapshot.draft, to?.snapshot.draft ?? book.draft)
                WritingComparison(changes: changes, width: width)
                    .id(from.id.uuidString + (to?.id.uuidString ?? book.revision.uuidString))
                Divider()
                HStack(spacing: 9) {
                    IconButton("Permanently delete the first selected version", "trash") { delete(from) }
                    Text(verbatim: from.label).lineLimit(1).fontWeight(.medium).help(name(from))
                    Spacer()
                    Button("Restore selected…", systemImage: "arrow.uturn.backward") { room.restore(from) }
                        .help("Save a checkpoint, then restore “\(from.label)”")
                        .disabled(from.snapshot.draft == book.draft)
                }
            } else {
                EmptyPanel("Save a point to return to", symbol: "clock.arrow.circlepath",
                           message: "Autosave keeps your current draft. Name a version to compare later edits or recover an earlier outline.")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: width < 700 ? 14 : 19)
        .onChange(of: room.versionFocus, initial: true) {
            source = room.versionFocus
            if source == target { target = nil }
        }
    }

    private func name(_ version: ManuscriptVersion) -> String {
        version.label + "  (" + version.savedAt.formatted(date: .abbreviated, time: .shortened) + ")"
    }

    private func delete(_ version: ManuscriptVersion) {
        room.confirmation = WritingConfirmation(title: "Delete “\(version.label)”?",
            message: "This permanently removes the saved version. Your current draft stays intact.",
            button: "Delete version") { [weak room] in
                guard let room else { return }
                room.perform { try room.service.deleteVersion(version) }
            }
    }
}

struct WritingComparison: View {
    let changes: [WritingChange]
    let width: CGFloat
    @State private var index = 0

    var body: some View {
        if changes.indices.contains(index) {
            let change = changes[index]
            let spans = change.runs
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    InfoTag(change.kind, color: .writingInk, dense: true)
                    Text(verbatim: change.label).font(.headline).lineLimit(1).help(change.label)
                    Spacer(minLength: 4)
                    IconButton("Previous change", "chevron.left") { index = max(0, index - 1) }
                        .keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(index == 0)
                    Text("\(index + 1) of \(changes.count)").monospacedDigit().fixedSize()
                        .accessibilityLabel("Change \(index + 1) of \(changes.count)")
                    IconButton("Next change", "chevron.right") { index = min(changes.count - 1, index + 1) }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(index == changes.count - 1)
                }
                let layout = width >= 715 ? AnyLayout(HStackLayout(alignment: .top, spacing: 12)) :
                    AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
                layout {
                    side("Before", tint: .coral, symbol: "minus.circle", text: change.before,
                         runs: spans.before)
                    side("After", tint: .good, symbol: "plus.circle", text: change.after,
                         runs: spans.after)
                }.id(index)
            }
        } else {
            EmptyPanel("No changes", symbol: "checkmark.circle", message: "The selected versions have the same content.")
        }
    }

    private func side(_ label: String, tint: Color, symbol: String, text: String?, runs: [WritingChange.Run]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(label, systemImage: symbol).font(.callout.bold()).foregroundStyle(tint)
                Spacer()
                if let text {
                    Text("\(text.count.formatted()) characters").font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
            ScrollView {
                if let text, !text.isEmpty {
                    Text(highlighted(runs, tint: tint))
                        .font(.system(size: 15, design: .serif)).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(text == nil ? "Absent" : "Empty").foregroundStyle(.mutedInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(tint.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }

    private func highlighted(_ runs: [WritingChange.Run], tint: Color) -> AttributedString {
        var value = AttributedString()
        for run in runs {
            var part = AttributedString(run.text)
            if run.changed { part.backgroundColor = tint.opacity(0.19) }
            value.append(part)
        }
        return value
    }
}
