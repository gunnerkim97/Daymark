import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct MemoryLocalQwen: View {
    enum Confirmation: String, Identifiable {
        case download, remove
        var id: String { rawValue }
    }
    @StateObject private var manager = LocalModelManager()
    @State private var confirmation: Confirmation?
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TagFlow {
                InfoTag("Offline search", symbol: "desktopcomputer")
                InfoTag("Multilingual", symbol: "globe", color: .tide)
                InfoTag("639 MB", symbol: "externaldrive", color: .mutedInk)
            }
            Text(manager.status.message)
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let operation = manager.operation {
                HStack {
                    Text(operation).fontWeight(.medium)
                    Spacer()
                    if let progress = manager.progress {
                        Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                    }
                    if manager.canCancel { Button("Cancel") { manager.cancel() } }
                }
                if let progress = manager.progress { ProgressView(value: progress) }
                else { ProgressView().controlSize(.small) }
            } else {
                controls
            }
            if let result = manager.result {
                Label(result, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.tide).fixedSize(horizontal: false, vertical: true)
            }
            if let issue = manager.issue {
                Text(issue).foregroundStyle(.primary).font(.callout)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if manager.status == .installed || manager.status == .notInstalled {
                Divider()
                HStack(spacing: 12) {
                    Text("Qwen3 Embedding 0.6B").fontWeight(.medium)
                    Spacer()
                    Link(destination: LocalQwen.modelCard) { Label("Model details", systemImage: "arrow.up.right") }
                        .help("Open the model page at Hugging Face")
                }
                Text("All Daymark workspaces on this Mac share the installed model. Save settings to start indexing your selected sources.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { manager.cancel() }
        .alert(item: $confirmation) { action in
            switch action {
            case .download:
                return Alert(title: Text("Download Qwen3 from Hugging Face?"),
                    message: Text("Download 639 MB from huggingface.co and its file hosts. They can see your IP address. No workspace text or account details are sent. Keep this tab open until verification finishes."),
                    primaryButton: .default(Text("Download")) { manager.install(nil) },
                    secondaryButton: .cancel())
            case .remove:
                return Alert(title: Text("Remove Qwen3 from this Mac?"),
                    message: Text("This removes the installed model for all Daymark workspaces. Text search stays available. To clear cached vectors, save another model or choose Off and save. Original files stay on disk."),
                    primaryButton: .destructive(Text("Remove model")) { manager.remove() },
                    secondaryButton: .cancel())
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { result in
            if case .success(let file) = result { manager.install(file) }
        }
    }

    @ViewBuilder private var controls: some View {
        switch manager.status {
        case .notInstalled:
            HStack {
                Button("Download…", systemImage: "arrow.down.circle") { confirmation = .download }
                Button("Choose GGUF…") { importing = true }
                    .help("Choose \(LocalQwen.fileName). A private copy will be verified and installed.")
            }
            Text("Already downloaded it? Choose the official Q8_0 file.").font(.callout).foregroundStyle(.mutedInk)
        case .installed:
            HStack {
                Button("Test offline", systemImage: "checkmark.circle") { manager.test() }
                Spacer()
                Button("Remove model…", role: .destructive) { confirmation = .remove }
            }
        case .damaged:
            Button("Show folder in Finder") { NSWorkspace.shared.open(LocalQwen.modelFolder) }
        case .unsupported, .missingHelper:
            EmptyView()
        }
    }
}

@MainActor
private final class LocalModelManager: ObservableObject {
    @Published var status = LocalQwen.status
    @Published var operation: String?
    @Published var result: String?
    @Published var issue: String?
    @Published var progress: Double?
    var canCancel = true
    private var work: Task<Void, Never>?
    private var key = UUID()

    func install(_ file: URL?) {
        let token = begin(file == nil ? "Downloading model" : "Checking model")
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] amount in
            Task { @MainActor [weak self] in
                guard let self, self.key == token, self.operation != nil else { return }
                let last = self.progress ?? 0
                if amount >= last + 0.005 || amount == 1 {
                    self.progress = amount
                    if amount >= 0.9 && file == nil { self.operation = "Checking model" }
                }
            }
        }
        work = Task {
            do {
                if let file {
                    let accessed = file.startAccessingSecurityScopedResource()
                    defer { if accessed { file.stopAccessingSecurityScopedResource() } }
                    try await LocalQwen.install(from: file, progress: report)
                } else {
                    try await LocalQwen.download(progress: report)
                }
                finish(token, success: "Verified and installed")
            } catch { finish(token, error: error) }
        }
    }

    func test() {
        let token = begin("Testing two example searches")
        work = Task {
            do {
                let embedder = MemoryEmbedder(settings: .init(provider: .localQwen))
                let vectors = try await embedder.embed(["Lunch plans", "점심 계획"], use: .query)
                guard vectors.count == 2, vectors.allSatisfy({ $0.count == 1024 }) else {
                    throw MemoryEmbeddingError.invalidVector
                }
                finish(token, success: "English and Korean examples returned 1,024 dimensions each.")
            } catch { finish(token, error: error) }
        }
    }

    func remove() {
        let token = begin("Removing model")
        canCancel = false
        work = Task {
            do {
                try await LocalQwen.remove()
                finish(token, success: "Removed model")
            } catch { finish(token, error: error) }
        }
    }

    func cancel() {
        guard canCancel else { return }
        work?.cancel()
    }

    private func begin(_ action: String) -> UUID {
        key = UUID()
        operation = action
        progress = nil
        result = nil
        issue = nil
        canCancel = true
        return key
    }

    private func finish(_ token: UUID, success: String? = nil, error: Error? = nil) {
        guard token == key else { return }
        status = LocalQwen.status
        operation = nil
        work = nil
        progress = nil
        result = success
        if let error, !Task.isCancelled {
            issue = (error as? LocalQwenError)?.errorDescription ?? LocalQwenError.failed.errorDescription
        }
    }
}
