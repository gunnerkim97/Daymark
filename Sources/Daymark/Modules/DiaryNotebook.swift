import SwiftUI
import DaymarkCore

@MainActor
final class DiaryNotebook: ObservableObject {
    @Published private(set) var draft = DiaryDraft(DiaryEntry(day: Date()))
    var day: Date { DiaryDay.date(key) ?? fallbackDay }
    private var fallbackDay = Date()
    @Published private(set) var needsCheckpoint = false
    @Published private(set) var error: String?
    @Published private(set) var generation = UUID()
    @Published var selected: [DiaryMoment] = []
    private var pending: Task<Void, Never>?
    private var cache: (DiaryStamp, DiaryTimeline)?
    private let readTime: @MainActor (Workspace) -> Date

    init(readTime: @escaping @MainActor (Workspace) -> Date = { $0.isPreview ? $0.now : Date() }) {
        self.readTime = readTime
    }

    var key: String { draft.entry.dayKey }
    var editing: Bool { needsCheckpoint || draft.revision != nil }

    func saved(in model: Workspace) -> DiaryEntry? {
        model.item(DiaryEntry.self, id: draft.entry.id)
    }

    func conflicting(in model: Workspace) -> Bool {
        draft.entry.revision != saved(in: model)?.revision
    }

    private struct DiaryStamp: Equatable {
        let day, now: Date
        let entries, tasks, focus, briefs, reflections, projects: UUID?
    }

    func timeline(in model: Workspace) -> DiaryTimeline {
        let tasks = model.enabled(.tasks)
        let focus = model.enabled(.focus)
        let review = model.enabled(.review)
        let briefs = model.enabled(.briefing)
        let projects = tasks && model.enabled(.projects)
        let stamp = DiaryStamp(day: day, now: model.now, entries: model.stamp(DiaryEntry.self),
                               tasks: tasks ? model.stamp(WorkItem.self) : nil,
                               focus: focus ? model.stamp(FocusSession.self) : nil,
                               briefs: briefs ? model.stamp(BriefPlan.self) : nil,
                               reflections: review ? model.stamp(DailyRecord.self) : nil,
                               projects: projects ? model.stamp(Project.self) : nil)
        if let cache, cache.0 == stamp { return cache.1 }
        // The minute tick keeps the cache stable. A changed record can have
        // finished since that tick, so use the actual read time on a miss.
        let value = DiaryTimeline(day: day, now: readTime(model), tasks: tasks ? model.tasks : [],
                                  focus: focus ? model.items(FocusSession.self) : [],
                                  briefings: briefs ? model.items(BriefPlan.self) : [],
                                  reflections: review ? model.items(DailyRecord.self) : [],
                                  entries: model.items(DiaryEntry.self), projects: projects ? model.projects : [])
        cache = (stamp, value)
        return value
    }

    func open(_ date: Date, id: UUID? = nil, in model: Workspace) {
        guard checkpoint(in: model) else { return }
        let blank = DiaryEntry(day: date)
        let saved = model.item(DiaryEntry.self, id: blank.id)
        let drafts = model.items(DiaryDraft.self).filter { $0.entry.id == blank.id }
        let restored = id == nil ? drafts.first : drafts.first { $0.id == id }
        let next = restored ?? DiaryDraft(saved ?? blank)
        fallbackDay = Calendar.current.startOfDay(for: date)
        draft = next
        generation = UUID()
        error = nil
        selected = []
        if id != nil && id != next.id && id != saved?.id {
            model.toast("This version is unavailable. Showing its date.")
        }
    }

    func revise(_ keyPath: WritableKeyPath<DiaryEntry, String>, text: String, in model: Workspace) {
        guard !draft.entry[keyPath: keyPath].utf8.elementsEqual(text.utf8) else { return }
        draft.entry[keyPath: keyPath] = text
        changed(in: model)
    }

    func unlink(_ id: String, in model: Workspace) {
        draft.entry.links.removeAll { $0.id == id }
        changed(in: model)
    }

    func append(_ text: String, moments: [DiaryMoment], in model: Workspace) throws {
        guard model.enabled(.diary) else { throw DaymarkError("Diary is off.") }
        try model.db.transaction {
            for item in moments {
                guard model.enabled(item.link.module), try item.matchesCurrent(in: model.db) else {
                    throw DaymarkError("A selected record changed. Choose the latest material before inserting.")
                }
            }
            var value = draft.entry
            try value.append(text, sources: moments.map(\.link))
            draft.entry = value
        }
        changed(in: model)
        if checkpoint(in: model) { model.toast("Added to the diary draft") }
    }

    private func changed(in model: Workspace) {
        needsCheckpoint = true
        pending?.cancel()
        pending = Task { [weak self, weak model] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, let model else { return }
            self.checkpoint(in: model)
        }
    }

    @discardableResult func checkpoint(in model: Workspace) -> Bool {
        pending?.cancel()
        pending = nil
        guard needsCheckpoint else { return true }
        do {
            draft = try draft.checkpoint(in: model.db)
            needsCheckpoint = false
            error = nil
            model.reload()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func keepSeparate(in model: Workspace) {
        draft = DiaryDraft(draft.entry)
        needsCheckpoint = true
        checkpoint(in: model)
    }

    func save(in model: Workspace, resolving: DiaryDraft? = nil) {
        guard model.enabled(.diary) else { return }
        pending?.cancel()
        do {
            let entry = try (resolving ?? draft).commit(in: model.db)
            draft = DiaryDraft(entry)
            error = nil
            needsCheckpoint = false
            model.reload()
            model.toast("Diary entry saved")
        } catch {
            if needsCheckpoint, !checkpoint(in: model) { return }
            self.error = error.localizedDescription
            model.reload()
        }
    }

    func discard(in model: Workspace) {
        pending?.cancel()
        do {
            try draft.discard(in: model.db)
            needsCheckpoint = false
            model.reload()
            open(day, in: model)
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ entry: DiaryEntry, in model: Workspace) {
        guard !editing else { return }
        if model.write({ try entry.delete(in: $0) }) {
            open(day, in: model)
            model.toast("Deleted the saved entry")
        }
    }
}

extension DiaryLink {
    var module: ModuleID {
        switch kind {
        case .completed, .planned: return .tasks
        case .focus: return .focus
        case .intention: return .briefing
        case .highlight, .nextStep: return .review
        case .entry: return .diary
        }
    }

    @MainActor func current(in model: Workspace) -> DiaryMoment? {
        guard model.enabled(module) else { return nil }
        switch kind {
        case .completed, .planned: return model.item(WorkItem.self, id: sourceID).flatMap { DiaryMoment(task: $0) }
        case .focus: return model.item(FocusSession.self, id: sourceID).flatMap { DiaryMoment(session: $0) }
        case .intention: return model.item(BriefPlan.self, id: sourceID).flatMap { DiaryMoment(plan: $0) }
        case .highlight, .nextStep:
            return model.item(DailyRecord.self, id: sourceID).flatMap { DiaryMoment(reflection: $0, next: kind == .nextStep) }
        case .entry: return model.item(DiaryEntry.self, id: sourceID).flatMap { DiaryMoment(entry: $0) }
        }
    }

    @MainActor func open(in model: Workspace) {
        guard model.enabled(module), let day = DiaryDay.date(dayKey) else { return }
        switch kind {
        case .completed, .planned:
            if let task = model.item(WorkItem.self, id: sourceID) { model.editTask(task) }
        case .focus:
            if model.enabled(.review) { model.go(.review, date: day, section: .reviewFocus) }
            else { model.go(.focus) }
        case .intention: model.go(.briefing, date: day)
        case .highlight, .nextStep: model.go(.review, date: day)
        case .entry: model.go(.diary, id: sourceID, date: day)
        }
    }
}
