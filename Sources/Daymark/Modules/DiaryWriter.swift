import SwiftUI
import DaymarkCore

@MainActor
final class DiaryWriter: ObservableObject {
    enum Stage { case choose, model, preview, pending, suggestions, edit, sampleResult }
    @Published var stage = Stage.choose
    @Published var choices: [DiaryMoment] = []
    @Published var profileID: UUID?
    @Published var style = DiaryStyle.questions
    @Published var language = DiaryLanguage.match
    @Published var submission: DiarySubmission?
    @Published var acknowledged = false
    @Published var suggestions: [DiarySuggestion] = []
    @Published var issue: String?
    @Published var editing = ""
    @Published var chosen: DiarySuggestion?
    @Published var sample = false
    @Published var rawReply = ""
    private(set) var dayKey = ""
    private var run: UUID?
    private var task: Task<Void, Never>?
    private var worker: AgentService?
    private var retained = [DiaryMoment]()

    func start(_ key: String, selected: [DiaryMoment]) {
        dayKey = key
        choices = selected
    }

    func toggle(_ value: DiaryMoment) {
        issue = nil
        if let index = choices.firstIndex(where: { $0.id == value.id }) {
            choices.remove(at: index)
        } else if choices.count < DiarySubmission.limit {
            choices.append(value)
        } else { issue = "Choose up to 10 moments for this request." }
    }

    func preview(_ profile: AgentProfile?) {
        issue = nil
        acknowledged = false
        guard let profile else { issue = "Choose a connection."; return }
        do {
            submission = try DiarySubmission(dayKey: dayKey, profile: profile, sources: choices,
                                             style: style, language: language)
            stage = .preview
        } catch { issue = error.localizedDescription }
    }

    func example() {
        retained = choices
        sample = true
        let date = DiaryDay.date(dayKey) ?? Date()
        var finished = WorkItem(title: "Pick three portraits for the print review")
        finished.completedAt = Calendar.current.date(bySettingHour: 10, minute: 15, second: 0, of: date)
        var open = WorkItem(title: "Meet with the printmaker")
        open.day = date
        open.minute = 16 * 60
        choices = [finished, open].compactMap { DiaryMoment(task: $0) }
        style = .questions
        language = .english
        preview(AgentProfile(name: "Offline example", provider: .llamaCpp, model: "example"))
    }

    func exampleResponse() {
        guard sample, stage == .preview else { return }
        read("""
        [1] What made those three portraits stand out?
        [2] What would I like to ask the printmaker about the paper?
        [1][2] Which details in the portraits might look different on a printed page?
        """)
    }

    func local() {
        issue = nil
        rawReply = ""
        submission = nil
        suggestions = DiarySuggestion.local(dayKey: dayKey, sources: choices)
        stage = .suggestions
    }

    func edit(_ suggestion: DiarySuggestion) {
        issue = nil
        acknowledged = false
        chosen = suggestion
        editing = suggestion.words
        stage = .edit
    }

    var evidence: [DiaryMoment] {
        chosen?.references.compactMap { choices.indices.contains($0 - 1) ? choices[$0 - 1] : nil } ?? []
    }

    func back() {
        issue = nil
        switch stage {
        case .edit: stage = .suggestions
        case .preview where !sample: stage = .model
        default:
            if sample { choices = retained; retained = []; sample = false }
            stage = .choose
        }
        if stage != .suggestions {
            submission = nil
            rawReply = ""
            suggestions = []
            chosen = nil
            editing = ""
        }
        acknowledged = false
    }

    func suggest(in model: Workspace) {
        guard !sample, !model.isPreview, model.enabled(.diary), model.enabled(.agents),
              stage == .preview, acknowledged, let submission, submission.profile.id == profileID,
              submission.sources.allSatisfy({ model.enabled($0.link.module) }) else { return }
        acknowledged = false
        issue = nil
        do {
            let service = AgentService(database: model.db)
            let ticket = try service.prepareDiary(submission)
            worker = service
            run = ticket.id
            stage = .pending
            model.reload()
            task = Task { [weak self, weak model] in
                do {
                    let output = try await service.executeDiary(ticket)
                    guard !Task.isCancelled, let self, self.run == ticket.id else { return }
                    self.read(output)
                } catch {
                    guard !Task.isCancelled, let self, self.run == ticket.id else { return }
                    self.stage = .preview
                    self.issue = error is CancellationError ? "Request cancelled." : error.localizedDescription
                }
                self?.run = nil
                self?.worker = nil
                self?.task = nil
                model?.reload()
            }
        } catch { issue = error.localizedDescription }
    }

    func cancel(in model: Workspace) {
        guard let run else { return }
        task?.cancel()
        _ = try? worker?.cancel(run)
        self.run = nil
        worker = nil
        task = nil
        stage = .preview
        issue = "Request cancelled. Material already sent can remain with the provider."
        model.reload()
    }

    private func read(_ output: String) {
        rawReply = String(output.prefix(24_000))
        suggestions = DiarySuggestion.read(rawReply, sourceCount: choices.count)
        stage = .suggestions
        issue = suggestions.isEmpty ? "No usable lines were returned. Read the reply or try a local prompt." : nil
    }
}
