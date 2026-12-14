import Foundation
import EventKit
import DaymarkCore

struct ReminderListChoice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let account: String
}

/// Opening the sheet performs no read. The first call follows an explicit
/// choice to see lists. The second always has exactly one selected list.
protocol ReminderReading: Sendable {
    func lists() async throws -> [ReminderListChoice]
    func pending(in list: ReminderListChoice) async throws -> [ReminderCandidate]
}

enum ReminderReadFailure: LocalizedError {
    case permission, source, fetch, timeout, unavailable

    var errorDescription: String? {
        switch self {
        case .permission: return "Allow Daymark in System Settings → Privacy & Security → Reminders, then try again."
        case .source: return "This list changed or is unavailable. Check Reminders and choose a list again."
        case .fetch: return "Daymark couldn’t read this list. Open Reminders to check it, then try again."
        case .timeout: return "Reminders took too long to respond. Try again when your list finishes loading."
        case .unavailable: return "Open the packaged Daymark app to use Apple Reminders."
        }
    }
}

/// Keep the event store and fetch tokens on one actor. Only value projections
/// of pending reminders in the chosen list leave the EventKit callback.
actor AppleReminderReader: ReminderReading {
    private lazy var store = EKEventStore()
    private struct Request {
        let token: Any
        let completion: CheckedContinuation<[ReminderCandidate], Error>
        let timeout: Task<Void, Never>
    }
    private var requests = [UUID: Request]()

    private func requireApp() throws {
        guard ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"] == nil,
              let reason = Bundle.main.object(forInfoDictionaryKey: "NSRemindersFullAccessUsageDescription") as? String,
              !reason.isEmpty else { throw ReminderReadFailure.unavailable }
    }

    private func requirePermission() throws {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            throw ReminderReadFailure.permission
        }
    }

    func lists() async throws -> [ReminderListChoice] {
        try requireApp()
        try Task.checkCancellation()
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined {
            do { _ = try await store.requestFullAccessToReminders() }
            catch { throw ReminderReadFailure.permission }
        }
        try requirePermission()
        try Task.checkCancellation()
        return store.calendars(for: .reminder).map(Self.choice).sorted {
            ($0.account, $0.name, $0.id) < ($1.account, $1.name, $1.id)
        }
    }

    private static func choice(_ calendar: EKCalendar) -> ReminderListChoice {
        ReminderListChoice(id: calendar.calendarIdentifier, name: calendar.title, account: calendar.source?.title ?? "")
    }

    func pending(in list: ReminderListChoice) async throws -> [ReminderCandidate] {
        try requireApp()
        try requirePermission()
        try Task.checkCancellation()
        // Never pass an empty calendar array, which could widen the query.
        guard let calendar = store.calendars(for: .reminder).first(where: { Self.choice($0) == list }) else {
            throw ReminderReadFailure.source
        }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [calendar])
        let key = UUID()
        let values: [ReminderCandidate] = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                let token = store.fetchReminders(matching: predicate) { @Sendable records in
                    let result = Result { try Self.project(records, list: list) }
                    Task { await self.finish(key, result) }
                }
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(45)) } catch { return }
                    await self?.cancel(key, error: ReminderReadFailure.timeout)
                }
                requests[key] = Request(token: token, completion: continuation, timeout: timeout)
            }
        } onCancel: {
            Task { await self.cancel(key, error: CancellationError()) }
        }
        try Task.checkCancellation()
        try requirePermission()
        return values
    }

    private static func project(_ records: [EKReminder]?, list: ReminderListChoice) throws -> [ReminderCandidate] {
        guard let records else { throw ReminderReadFailure.fetch }
        guard records.count <= ReminderImport.listLimit else {
            throw DaymarkError("Choose a smaller list of up to 10,000 pending reminders.")
        }
        return try records.compactMap { value in
            guard !value.isCompleted, value.calendar?.calendarIdentifier == list.id else { return nil }
            return try ReminderCandidate(identifier: value.calendarItemIdentifier, title: value.title,
                                         due: value.dueDateComponents, priority: value.priority,
                                         repeats: value.hasRecurrenceRules)
        }
    }

    private func finish(_ id: UUID, _ result: Result<[ReminderCandidate], Error>) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.completion.resume(with: result)
    }

    private func cancel(_ id: UUID, error: Error) {
        guard let request = requests.removeValue(forKey: id) else { return }
        store.cancelFetchRequest(request.token)
        request.timeout.cancel()
        request.completion.resume(throwing: error)
    }
}
