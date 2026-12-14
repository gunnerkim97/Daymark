import SwiftUI
import DaymarkCore

extension MemoryIndexProgress.Phase {
    var label: String {
        switch self {
        case .checking: "Checking for changes"
        case .records: "Checking source records"
        case .names: "Resolving names"
        case .totals: "Counting approved sources"
        case .relationships: "Updating relationships"
        case .lookups: "Building lookups"
        case .compacting: "Saving the search index"
        case .verifying: "Verifying the update"
        }
    }
}

struct MemoryIndexActivity: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var shelf: MemoryShelf
    private var automatic: Bool {
        guard let policy = model.memoryPolicy, policy.enabled, policy.embedding.enabled else { return false }
        let provider = policy.embedding
        return !provider.usesNetwork || (policy.indexOnLoopback && provider.isLoopback &&
                                         provider.service.credentialProfileID == nil)
    }

    var body: some View {
        if let status = shelf.indexing {
            VStack(alignment: .leading, spacing: 11) {
                MemorySourceProgress(status: status)
                if automatic { controls }
            }.panel()
        } else if automatic, shelf.progress != nil || shelf.embeddingsPaused {
            VStack(alignment: .leading, spacing: 12) {
                let remaining = shelf.progress ?? shelf.overview?.stats.pendingVectors
                let paused = shelf.embeddingsPaused
                HStack {
                    Label(paused ? "Background embeddings paused" : "Building semantic search",
                          systemImage: paused ? "pause.circle" : "waveform.path.ecg")
                        .font(.headline).foregroundStyle(.memoryInk)
                    Spacer(minLength: 6)
                    if let remaining {
                        Text("\(remaining.formatted()) left").font(.callout.weight(.medium))
                            .monospacedDigit().fixedSize()
                            .accessibilityLabel("\(remaining) relationships waiting for embeddings")
                    }
                }
                if let remaining, shelf.initialPending >= remaining, shelf.initialPending > 0 {
                    ProgressView(value: Double(shelf.initialPending - remaining),
                                 total: Double(shelf.initialPending))
                        .tint(paused ? Color.mutedInk : Color.memoryInk)
                        .accessibilityLabel("Relationship indexing for this update")
                }
                controls
            }.panel()
        }
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: 15) {
            Text(shelf.embeddingsPaused
                 ? "An active batch can finish. Text and link updates continue. Automatic embeddings resume when you choose Resume or reopen the app."
                 : "Pause after the active batch. You can still search text, follow links and use existing vectors.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if shelf.embeddingsPaused {
                Button("Resume", systemImage: "play.fill") {
                    shelf.resumeEmbeddings(model.db.url, policy: model.memoryPolicy, enabled: model.enabled(.memory))
                }.fixedSize().accessibilityLabel("Resume background embeddings")
            } else {
                Button("Pause", systemImage: "pause.fill") {
                    shelf.pauseEmbeddings()
                }.fixedSize().accessibilityLabel("Pause background embeddings")
            }
        }
    }
}

struct MemorySourceProgress: View {
    let status: MemoryIndexProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                Label(status.phase.label, systemImage: "square.stack.3d.up")
                    .foregroundStyle(.memoryInk).font(.headline)
                Spacer(minLength: 4)
                if let total = status.total {
                    Text("\(status.processed.formatted()) of \(total.formatted())")
                        .font(.callout.weight(.medium)).monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            if let total = status.total, total > 0 {
                ProgressView(value: Double(status.processed), total: Double(total)).tint(.memoryInk)
                    .accessibilityLabel(status.phase.label)
            }
            HStack {
                Text("All projects").fontWeight(.medium)
                Spacer()
                if status.attempt > 1 {
                    Text("Recheck \(status.attempt - 1)").foregroundStyle(.amber)
                }
                Text(elapsed).monospacedDigit().help("Elapsed when Daymark last reported progress")
            }.font(.callout).foregroundStyle(.mutedInk)
            if status.phase == .records || status.phase == .relationships || status.phase == .names {
                Text("This step includes checks for removed or excluded material. Final counts appear after verification.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
    }

    private var elapsed: String {
        let duration = Duration.seconds(status.elapsed)
        return duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated,
                                         maximumUnitCount: 2))
    }
}
