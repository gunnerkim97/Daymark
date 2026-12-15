import SwiftUI

struct PocketDiaryIdeas: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    let day: Date
    let insert: (DiaryMoment, String) throws -> Void
    @State private var showQuestions = true
    @State private var problem: String?

    var body: some View {
        let timeline = DiaryTimeline(day: day, now: store.now, tasks: store.tasks, focus: store.sessions,
                                     entries: store.journal, projects: store.projects)
        NavigationStack {
            List {
                if timeline.all.isEmpty {
                    ContentUnavailableView {
                        Label("No moments yet", systemImage: "book.closed")
                    } description: {
                        Text("Plan or complete a task, finish a focus session or save an earlier entry for ideas.")
                    }
                } else {
                    Section {
                        Picker("Insert as", selection: $showQuestions) {
                            Text("Question").tag(true)
                            Text("Moment").tag(false)
                        }.pickerStyle(.segmented)
                    } footer: {
                        Text("Tap a plus to add the line and its source. You can edit the wording before saving.")
                    }
                    moments(timeline.happened, title: "Happened", icon: "checkmark.circle.fill", color: .teal)
                    moments(timeline.planned, title: "Planned", icon: "calendar", color: .blue)
                    moments(timeline.earlier, title: "Looking back", icon: "clock.arrow.circlepath", color: .purple)
                }
            }
            .navigationTitle("Writing ideas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .alert("Couldn’t add this line", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
        .privacySensitive()
    }

    @ViewBuilder private func moments(_ items: [DiaryMoment], title: String, icon: String, color: Color) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { moment in
                    let text = showQuestions ? moment.writingPrompt(for: DiaryDay.key(day)) : moment.statement
                    Button {
                        do { try insert(moment, text); dismiss() }
                        catch { problem = error.localizedDescription }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(moment.reason ?? moment.label, systemImage: icon).foregroundStyle(color)
                                    Spacer()
                                    if moment.dayKey != DiaryDay.key(day) {
                                        Text(moment.dayKey).monospacedDigit().foregroundStyle(.secondary)
                                    } else if let time = moment.time {
                                        Text(time).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }.font(.caption.weight(.medium))
                                Text(text)
                            }
                            Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(.purple)
                        }
                        .padding(.vertical, 5).contentShape(Rectangle()).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain).accessibilityHint("Add this line and its source to the draft")
                }
            }
        }
    }
}
