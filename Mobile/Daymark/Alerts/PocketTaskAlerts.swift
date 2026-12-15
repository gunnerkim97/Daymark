import Combine
import Foundation
import UserNotifications

/// One local authorization decision per device. Only the explicit Settings
/// action may ask iOS for permission. Preview runs never touch the system queue.
@MainActor
final class PocketTaskAlerts: NSObject, ObservableObject {
    static let shared = PocketTaskAlerts()
    private static let preference = "daymark.mobile.taskAlerts"
    let preview: Bool
    @Published private(set) var enabled: Bool
    @Published private(set) var requesting = false
    @Published private(set) var blocked = false
    @Published private(set) var failed = false
    @Published private(set) var queue: [PocketAlertPlan.Notice] = []
    @Published private(set) var more = false
    @Published var tapped: String?

    private weak var store: PocketStore?
    private var changes: AnyCancellable?
    private var update: Task<Void, Never>?

    private override init() {
        let env = ProcessInfo.processInfo.environment
        var isolated = env["DAYMARK_DATABASE"] != nil || env["DAYMARK_PREVIEW"] != nil
        #if DEBUG
        isolated = isolated || env["DAYMARK_MOBILE_PREVIEW"] == "1"
        #endif
        preview = isolated
        enabled = !isolated && UserDefaults.standard.bool(forKey: Self.preference)
        super.init()
    }

    static func install() {
        guard !shared.preview else { return }
        UNUserNotificationCenter.current().delegate = shared
    }

    func attach(_ store: PocketStore) {
        guard !preview, self.store !== store else { return }
        self.store = store
        changes = store.$tasks.sink { [weak self] tasks in
            guard let self, enabled else { return }
            reconcile(tasks)
        }
        // Finish any outstanding cancellation interrupted by an earlier exit.
        if !enabled { reconcile([]) }
    }

    func enable() {
        guard !preview, !enabled, !requesting else { return }
        requesting = true
        failed = false
        Task {
            defer { requesting = false }
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                blocked = !granted
                if granted {
                    UserDefaults.standard.set(true, forKey: Self.preference)
                    enabled = true
                    refresh()
                }
            } catch { failed = true }
        }
    }

    func disable() {
        guard !preview else { return }
        UserDefaults.standard.removeObject(forKey: Self.preference)
        enabled = false
        blocked = false
        failed = false
        tapped = nil
        queue = []
        more = false
        reconcile([])
    }

    func refresh() {
        guard !preview, enabled, let store else { return }
        reconcile(store.tasks)
    }

    func refillIfNeeded(_ now: Date) {
        if let first = queue.first, first.fireAt <= now { refresh() }
    }

    func currentTask(for identifier: String) -> WorkItem? {
        guard enabled, !blocked, let id = PocketAlertPlan.taskID(in: identifier),
              let task = store?.tasks.first(where: { $0.id == id }),
              PocketAlertPlan.identifier(for: task) == identifier else { return nil }
        return task
    }

    private func reconcile(_ tasks: [WorkItem]) {
        // A late add from an older snapshot must finish before its replacement
        // reads pending requests. A new sync event supersedes the earlier plan.
        let previous = update
        previous?.cancel()
        update = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.apply(tasks)
        }
    }

    private nonisolated static func plan(tasks: [WorkItem], enabled: Bool,
                                         pending: [String], delivered: [String]) async -> PocketAlertPlan {
        PocketAlertPlan(tasks: tasks, enabled: enabled, now: Date(), pending: pending, delivered: delivered)
    }

    private func apply(_ tasks: [WorkItem]) async {
        guard !preview else { return }
        let center = UNUserNotificationCenter.current()
        let allowed: Bool
        if enabled {
            let status = await center.notificationSettings().authorizationStatus
            guard !Task.isCancelled else { return }
            // A restored preference cannot authorize the first prompt.
            if status == .notDetermined {
                disable()
                return
            }
            allowed = status == .authorized || status == .provisional || status == .ephemeral
        } else { allowed = false }
        guard !Task.isCancelled else { return }
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map { $0.request.identifier }
        guard !Task.isCancelled else { return }
        let plan = await Self.plan(tasks: tasks, enabled: allowed, pending: pending, delivered: delivered)
        guard !Task.isCancelled else { return }
        if !plan.cancel.isEmpty { center.removePendingNotificationRequests(withIdentifiers: plan.cancel) }
        if !plan.clear.isEmpty { center.removeDeliveredNotifications(withIdentifiers: plan.clear) }
        if let tapped, currentTask(for: tapped) == nil || !allowed { self.tapped = nil }
        guard enabled else { return }
        blocked = !allowed
        var missed = Set<String>()
        for notice in plan.add {
            guard !Task.isCancelled else { return }
            guard notice.fireAt > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Task reminder"
            content.body = "Open Daymark to review your scheduled task."
            content.sound = .default
            let date = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: notice.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: trigger))
            } catch { missed.insert(notice.identifier) }
        }
        guard !Task.isCancelled else { return }
        failed = !missed.isEmpty
        queue = plan.upcoming.filter { $0.fireAt > Date() && !missed.contains($0.identifier) }
        more = plan.more
    }
}

extension PocketTaskAlerts: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                             withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let identifier = notification.request.identifier
        Task { @MainActor in
            completionHandler(currentTask(for: identifier) != nil ? [.banner, .sound] : [])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                             withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        let open = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if open, enabled, PocketAlertPlan.taskID(in: identifier) != nil { tapped = identifier }
            completionHandler()
        }
    }
}
