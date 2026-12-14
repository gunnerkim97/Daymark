import SwiftUI
import DaymarkCore

struct BriefVersions: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    @State private var name = ""
    @State private var selected: UUID?
    @State private var showChanges = true
    @State private var error: String?
    @State private var confirm: Choice?
    @State private var differences: [WritingChange]?
    @State private var offset = 0

    private enum Choice: String { case restore, remove }

    private var versions: [BriefVersion] { model.items(BriefVersion.self).filter { $0.brief == reading.id } }

    var body: some View {
        BriefSheet(title: "Local draft versions", error: error, height: 604, cancel: "Done") {
            if let id = selected, let version = versions.first(where: { $0.id == id }) {
                compare(version)
            } else {
                browser
            }
        } actions: {
            if selected != nil {
                Button("All versions") { selected = nil; confirm = nil; error = nil }
            }
        }
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: 12) {
            if reading.review.draft.localText != nil {
                HStack {
                    TextField("Name draft \(reading.review.draftNumber)", text: $name).textFieldStyle(.roundedBorder)
                    Button("Save version") {
                        do {
                            try model.briefService.checkpoint(reading.review, name: name)
                            name = ""
                            error = nil
                            model.reload()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                BriefNotice("Each version keeps a copy of the entire local draft here and in full backups. Requirements, questions and checks remain separate.", symbol: "lock")
            } else {
                BriefNotice("Save linked versions in Writing room. Earlier local copies can still be reviewed or deleted here.")
            }
            ForEach(versions) { version in
                Divider()
                Button {
                    selected = version.id
                    confirm = nil
                    differences = nil
                    offset = 0
                    showChanges = reading.review.draft.localText != nil
                } label: {
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: version.title).lineLimit(1).fontWeight(.medium)
                            Text(version.savedAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.callout).foregroundStyle(.mutedInk)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        InfoTag("Draft \(version.number)", color: .writingInk)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if versions.isEmpty {
                EmptyPanel("No saved versions", symbol: "clock.arrow.circlepath",
                           message: "Daymark keeps previous drafts only when you save a version.").frame(height: 160)
            }
        }
    }

    private func compare(_ version: BriefVersion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: version.title).font(.headline)
            if let confirm {
                BriefNotice(confirm == .restore
                            ? "Restoring replaces the current draft and reopens every check. Save your current draft first if you want to keep it."
                            : "This permanently deletes the saved version from this workspace. Your current draft stays in place.",
                            symbol: "exclamationmark.circle", color: .amber)
                HStack {
                    Button("Go back") { self.confirm = nil }
                    Spacer()
                    Button(confirm == .restore ? "Restore draft" : "Delete version", role: .destructive) {
                        apply(confirm, version: version)
                    }
                }
            } else {
                HStack {
                    Button("Delete version…", role: .destructive) { confirm = .remove }
                    Spacer()
                    Button("Restore…") { confirm = .restore }
                        .disabled(reading.review.draft.localText?.utf8.elementsEqual(version.text.utf8) == true)
                }
            }
            Divider()
            if let current = reading.review.draft.localText {
                Picker("Display", selection: $showChanges) {
                    Text("Changes").tag(true)
                    Text("Saved text").tag(false)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                .task(id: version.id) {
                    let changes = await Task.detached(priority: .userInitiated) {
                        WritingChange.prose(ManuscriptSection(title: "Draft", body: version.text), replacement: current)
                    }.value
                    if !Task.isCancelled { differences = changes }
                }
            }
            if showChanges, reading.review.draft.localText != nil {
                if let differences {
                    if differences.isEmpty { BriefNotice("This text is identical to the current draft.") }
                    else {
                        HStack {
                            IconButton("Previous change", "chevron.left") { offset -= 1 }.disabled(offset == 0)
                            Text("\(offset + 1) of \(differences.count)").monospacedDigit()
                            IconButton("Next change", "chevron.right") { offset += 1 }.disabled(offset + 1 == differences.count)
                        }
                        if differences.indices.contains(offset) {
                            let change = differences[offset]
                            excerpt("Saved", change.before)
                            excerpt("Current", change.after)
                        }
                    }
                } else { ProgressView().controlSize(.small) }
            } else {
                excerpt("Saved", version.text)
            }
        }
    }

    private func excerpt(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            InfoTag(title, color: title == "Saved" ? .writingInk : .good)
            Text(verbatim: value ?? "No text").textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    private func apply(_ choice: Choice, version: BriefVersion) {
        do {
            if choice == .restore {
                try model.briefService.restore(version, to: reading)
                desk.sheet = nil
            } else {
                try model.briefService.delete(version)
                selected = nil
                confirm = nil
            }
            error = nil
            model.reload()
        } catch { self.error = error.localizedDescription }
    }
}

struct BriefSharing: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    @State private var original: BriefAccess?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        BriefSheet(title: "Share these counts for 30 minutes?", error: error, height: 442) {
            Text(verbatim: reading.review.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 9) {
                ForEach(BriefFilter.metrics, id: \.self) { type in
                    HStack {
                        Label(type.label, systemImage: type.icon).foregroundStyle(type.color)
                        Spacer()
                        Text(reading.counts[type].formatted()).fontWeight(.semibold).monospacedDigit()
                    }
                }
            }.panel(padding: 14)
            BriefNotice("Any CLI or MCP client with read access to this tool can receive these three numbers. The title, draft, requirements, questions and notes stay private.",
                        symbol: "lock")
            BriefNotice("Editing the brief, changing settings or updating a linked manuscript stops access. You can revoke access earlier. Clients may retain what they receive.")
            if original != nil { BriefNotice("Sharing replaces the previous permission.", color: .amber) }
        } actions: {
            Button("Share counts") {
                do {
                    try model.briefService.share(reading, replacing: original)
                    desk.sheet = nil
                    model.reload()
                } catch { self.error = error.localizedDescription }
            }.buttonStyle(.borderedProminent).disabled(!loaded || !model.briefPolicy.canShare)
        }
        .onAppear { original = model.briefGrant; loaded = true }
    }
}
