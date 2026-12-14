import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var beforeInk: Color { Color.adaptive(0x036857, 0x77D8BD) }
}

extension BeforeMoment {
    var symbol: String { self == .focus ? "timer" : "bubble.left" }
    var tint: Color { self == .focus ? .iris : .tide }
}

extension BeforeCondition {
    var label: String {
        switch self {
        case .task: "This task only"
        case .tag(let value): "#" + value
        case .project: "All project tasks"
        }
    }
    var symbol: String {
        switch self {
        case .task: "checklist"
        case .tag: "number"
        case .project: "folder"
        }
    }
}

extension Workspace {
    var beforeEnabled: Bool { enabled(.before) && enabled(.tasks) }

    /// UI and persisted switches both matter. This check avoids looking up
    /// unrelated guidance on the path to the clock or the request editor.
    func hasBefore(_ task: WorkItem, moment: BeforeMoment) -> Bool {
        guard beforeEnabled, enabled(moment == .agent ? .agents : .focus),
              task.projectID == nil || enabled(.projects) else { return false }
        return items(BeforeRule.self).contains {
            $0.moment == moment && (!$0.fromMemory || enabled(.memory)) && $0.matches(task)
        }
    }

    func beforeDone(_ receipt: BeforeService.Receipt, _ message: String) {
        reload()
        toast(message) { [weak self] in
            guard let self else { return }
            let db = self.db
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try BeforeService(database: db).undo(receipt)
                    }.value
                    self.reload()
                } catch {
                    self.reload()
                    self.report(error)
                }
            }
        }
    }

    func beforeChoose(_ decision: BeforeDecision?, for row: BeforeMatch) {
        let database = db
        Task {
            do {
                let receipt = try await Task.detached(priority: .userInitiated) {
                    try BeforeService(database: database).choose(decision, for: row)
                }.value
                let title: String
                switch decision {
                case .checked: title = "Checked for this task"
                case .skipped: title = "Skipped until the next start or tomorrow"
                case .dismissed: title = "Retired for this task only"
                case nil: title = "Check restored"
                }
                beforeDone(receipt, title)
            } catch {
                reload()
                report(error)
            }
        }
    }
}

/// Keep the last result only while its task, permissions, revision and civil
/// day still match. A timer withdraws a passage at a validity boundary even
/// when no one has edited a record.
struct BeforeLive<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    var taskID: UUID?
    var moment: BeforeMoment?
    @ViewBuilder let content: (BeforeBoard) -> Content

    private struct Key: Equatable {
        let taskID: UUID?
        let moment: BeforeMoment?
        let disabled: Set<ModuleID>
        let day: Date
        let revision: Int
        let refresh: Int
    }
    @State private var result: (Key, BeforeBoard)?
    @State private var failure: Key?
    @State private var refresh = 0

    var body: some View {
        let key = Key(taskID: taskID, moment: moment, disabled: model.prefs.disabled,
                      day: Calendar.current.startOfDay(for: model.now), revision: model.revision, refresh: refresh)
        // Keep the loader attached while a compact cue has no visible body.
        // A conditional Group can collapse to EmptyView before .task runs.
        ZStack {
            if model.beforeEnabled {
                if let (from, board) = result, key == from, board.validUntil.map({ $0 > Date() }) ?? true {
                    content(board)
                } else if failure == key {
                    Button("Retry checks", systemImage: "arrow.clockwise") { refresh += 1 }
                        .help("Review access or try loading checks again")
                } else if moment == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading checks")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: key) {
            result = nil
            failure = nil
            guard model.beforeEnabled else { return }
            let db = model.db
            let now = model.now
            do {
                let board = try await Task.detached(priority: .userInitiated) {
                    try BeforeService(database: db).board(for: key.taskID, moment: key.moment, now: now)
                }.value
                try Task.checkCancellation()
                guard model.revision == key.revision && model.prefs.disabled == key.disabled else { return }
                result = (key, board)
                if let date = board.validUntil {
                    try await Task.sleep(for: .seconds(max(0, min(86_400, date.timeIntervalSinceNow))))
                    try Task.checkCancellation()
                    refresh += 1
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { failure = key }
            }
        }
    }
}

struct BeforeCause: View {
    let rule: BeforeRule
    let project: String?

    var body: some View {
        TagFlow {
            InfoTag(rule.moment.name, symbol: rule.moment.symbol, color: rule.moment.tint)
            InfoTag(project ?? "No project", symbol: "folder", color: .mutedInk)
            InfoTag(rule.condition.label, color: .beforeInk)
        }
    }
}

struct BeforeCitation: View {
    let source: BeforePassage
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Confirmed \(source.label.lowercased())", systemImage: "checkmark.seal")
                .font(.callout.weight(.medium)).foregroundStyle(.beforeInk)
            Text(verbatim: source.quote).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: source.title).fontWeight(.medium).lineLimit(2).help(source.title)
                Spacer(minLength: 4)
                Text(verbatim: source.location).monospacedDigit().lineLimit(2).help(source.location)
                    .multilineTextAlignment(.trailing)
            }.font(.callout).foregroundStyle(.mutedInk)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.wash, in: RoundedRectangle(cornerRadius: 10))
    }
}
