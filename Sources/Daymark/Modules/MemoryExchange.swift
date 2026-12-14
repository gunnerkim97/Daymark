import SwiftUI
import DaymarkCore
import CryptoKit
import UniformTypeIdentifiers

struct MemoryExportForm: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    @State private var preview: Review?
    private struct Review: Sendable {
        let digest: SHA256.Digest
        let count: Int
        let bytes: Int
        let project: UUID?
    }

    var body: some View {
        MemorySheetFrame("Export relationships", busy: busy, error: error) {
            Text("Save a JSON Lines file with one relationship per line. Each line includes its ID, validity, trust level and up to 12 supporting sources with quotes.")
                .fixedSize(horizontal: false, vertical: true)
            if let preview {
                VStack(spacing: 12) {
                    MemoryMeasurement("Scope", scopeLabel)
                    MemoryMeasurement("Relationships", preview.count.formatted())
                    MemoryMeasurement("File size", ByteCountFormatter.string(fromByteCount: Int64(preview.bytes), countStyle: .file))
                }.panel()
            } else if error == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 100) }
            MemoryNotice("Includes earlier, rejected and unverified claims along with approved private passages. Anyone who can open the exported file can read them, even if you revoke access later.")
            Text("Search history, credentials and embedding vectors are omitted. Use Backup for a restorable workspace.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button("Cancel") { dismiss() }
            Spacer()
            Button("Save as…") { save() }.disabled((preview?.count ?? 0) == 0).buttonStyle(.borderedProminent)
        }
        .task(id: model.revision) {
            preview = nil
            error = nil
            let project = desk.project
            do {
                preview = try await model.memoryJob { service in
                    let data = try service.export(project: project)
                    return Review(digest: SHA256.hash(data: data), count: data.reduce(0) { $1 == 10 ? $0 + 1 : $0 },
                                  bytes: data.count, project: project)
                }
            } catch let reason { if !Task.isCancelled { error = reason.localizedDescription } }
        }
    }

    private var scopeLabel: String {
        guard let id = desk.project else { return "All indexed sources" }
        return model.projects.first { $0.id == id }?.name ?? "Selected project"
    }

    private func save() {
        guard let preview else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Daymark memory.jsonl"
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                guard url.pathExtension.lowercased() == "jsonl" else { throw DaymarkError("Use the .jsonl file extension.") }
                try await model.memoryJob { service in
                    let data = try service.export(project: preview.project)
                    guard SHA256.hash(data: data) == preview.digest else {
                        throw DaymarkError("Memory changed. Reopen the export to check the current selection.")
                    }
                    try data.write(to: url, options: .atomic)
                }
                dismiss()
                model.toast("Saved \(url.lastPathComponent)")
            } catch let reason { error = reason.localizedDescription }
        }
    }
}

struct MemoryVectorReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var batch: MemoryVectorBatch?
    @State private var progress: MemoryVectorProgress?
    @State private var failure: String?
    @State private var busy = false
    @State private var ready = false
    @State private var page = 0

    var body: some View {
        MemorySheetFrame("Review embedding batch", busy: busy, error: failure) {
            if let progress {
                HStack {
                    InfoTag("\(progress.newVectors) new vectors", color: .good)
                    InfoTag("\(progress.reusedVectors) reused", color: .memoryInk)
                    Spacer()
                    Text("\(progress.remaining.formatted()) left").monospacedDigit()
                }
            }
            if let batch {
                MemoryNotice("A server may retain or forward this text. Review each passage before sending. This approval applies to one batch only.")
                MemoryMeasurement("Relationships", batch.numberOfFacts.formatted())
                if batch.texts.isEmpty {
                    Text("Daymark can process this batch without sending any text.")
                } else {
                    MemoryTransmission(settings: batch.settings, texts: batch.texts, use: .passage)
                }
            } else if ready && failure == nil {
                EmptyPanel("No batch waiting", symbol: "checkmark.circle", message: "All supported passages are up to date or automatic indexing is enabled.")
                    .frame(minHeight: 166)
            } else if failure == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 150) }
        } actions: {
            Button("Close") { dismiss() }
            Spacer()
            if let batch {
                Button(batch.texts.isEmpty ? "Apply locally" : "Send \(batch.texts.count) texts") { send(batch) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task(id: "\(model.revision)-\(page)") {
            ready = false
            failure = nil
            batch = nil
            do {
                let next = try await model.memoryJob { try $0.prepareVectors(limit: 6) }
                if next?.requiresReview == true { batch = next }
                ready = true
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func send(_ value: MemoryVectorBatch) {
        busy = true
        Task {
            defer { busy = false }
            do {
                progress = try await model.memoryJob { try await $0.embed(value, approved: true) }
                model.refreshMemory(scheduled: true)
                page += 1
            } catch { failure = error.localizedDescription }
        }
    }
}
