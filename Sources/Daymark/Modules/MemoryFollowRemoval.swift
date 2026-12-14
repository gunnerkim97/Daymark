import SwiftUI
import DaymarkCore

/// Also available when indexing has been turned off. Never resolves titles,
/// source records or old passages in the removal view.
struct MemoryFollowRemoval: View {
    let questions: [MemoryFollow]
    let busy: Bool
    let done: () -> Void
    let remove: (MemoryFollow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("All saved questions").font(.headline)
                Spacer()
                Button("Done", action: done)
            }
            Text("Includes questions from projects you can no longer open. Removing a question keeps your sources.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ForEach(questions) { item in
                Divider()
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: item.question).lineLimit(3).help(item.question)
                        HStack {
                            Text(verbatim: item.project.map { "Project " + $0.uuidString.prefix(8) } ?? "All projects")
                            Spacer(minLength: 2)
                            Text(item.accepted, format: .dateTime.year().month().day())
                                .monospacedDigit()
                        }.font(.caption).foregroundStyle(.mutedInk)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    IconButton("Stop following question", "trash") { remove(item) }
                        .accessibilityLabel("Stop following \(item.question)")
                }
            }
        }.panel().disabled(busy)
    }
}

struct MemoryFollowCleanup: View {
    @EnvironmentObject private var model: Workspace
    @State private var managing = false
    @State private var removing: MemoryFollow?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        let saved = model.items(MemoryFollow.self)
        if let failure { MemoryNotice(failure) }
        if !saved.isEmpty {
            if managing {
                MemoryFollowRemoval(questions: saved, busy: busy, done: { managing = false }) { removing = $0 }
                    .confirmationDialog("Stop following this question?", isPresented: Binding(
                        get: { removing != nil }, set: { if !$0 { removing = nil } }
                    ), presenting: removing) { item in
                        Button("Stop following", role: .destructive) { delete(item) }
                    } message: { _ in
                        Text("This removes the saved question and its comparison. Your original records stay in place.")
                    }
            } else {
                Button("Manage saved questions", systemImage: "text.magnifyingglass") { managing = true }
            }
        }
    }

    private func delete(_ item: MemoryFollow) {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            defer { busy = false; model.reload() }
            do {
                try await model.memoryJob { try $0.stopFollowing(item) }
            } catch { failure = error.localizedDescription }
        }
    }
}
