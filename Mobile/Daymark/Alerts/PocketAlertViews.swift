import SwiftUI

struct PocketTaskReminderPicker: View {
    @Binding var item: WorkItem
    @ObservedObject private var alerts = PocketTaskAlerts.shared

    private func label(_ minutes: Int?) -> String {
        switch minutes {
        case nil: "None"
        case 0: "At start"
        case 60: "1 hr before"
        case 1440: "1 day before"
        case .some(let value): "\(value) min before"
        }
    }

    private var guidance: String? {
        guard let offset = item.reminder else { return nil }
        guard Reminder.allowedMinutes.contains(offset) else { return "Choose a reminder up to seven days before the start." }
        guard !item.isDone else { return "Reopen this task to use its reminder." }
        guard let start = item.start else { return "Set a day and start time to use this saved reminder." }
        if start.addingTimeInterval(-Double(offset) * 60) <= Date() { return "This reminder time has passed." }
        if alerts.preview { return "Previews never send notifications." }
        if !alerts.enabled { return "Turn on Task alerts in Daymark Settings to receive reminders on this device." }
        if alerts.blocked { return "Allow Daymark notifications in system Settings." }
        return nil
    }

    var body: some View {
        if item.minute != nil || item.reminder != nil {
            Picker("Remind", selection: $item.reminder) {
                Text("None").tag(Int?.none)
                ForEach(Set([0, 5, 10, 15, 30, 60, 1440, item.reminder ?? 0]).sorted(), id: \.self) { offset in
                    Text(label(offset)).tag(Optional(offset))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("task.reminder")
            .accessibilityValue(label(item.reminder))
            if let guidance { Text(guidance).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

struct PocketTaskAlertSettings: View {
    @ObservedObject private var alerts = PocketTaskAlerts.shared

    var body: some View {
        Section {
            if alerts.enabled {
                if !alerts.blocked {
                    LabeledContent("Scheduled", value: "\(alerts.queue.count)").monospacedDigit()
                    if let first = alerts.queue.first {
                        LabeledContent("Next alert") {
                            Text(first.fireAt, format: .dateTime.month().day().hour().minute())
                                .monospacedDigit()
                        }
                    } else if !alerts.failed {
                        Text("Set a start time and choose Remind in a task to schedule an alert.")
                            .foregroundStyle(.secondary)
                    }
                    if alerts.more {
                        Text("The next \(PocketAlertPlan.limit) alerts fit in the queue. Open Daymark to schedule later ones.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Turn off on this device", systemImage: "bell.slash") { alerts.disable() }
                    .accessibilityIdentifier("alerts.disable")
            } else {
                Button("Enable task alerts", systemImage: "bell") { alerts.enable() }
                    .disabled(alerts.preview || alerts.requesting)
                    .accessibilityIdentifier("alerts.enable")
            }
            if alerts.blocked {
                Text(alerts.enabled ? "Allow notifications in system Settings, then return to Daymark." :
                     "Allow notifications in system Settings, then return here and choose Enable task alerts.")
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link("Open notification settings", destination: url)
                }
            }
            if alerts.failed {
                Text(alerts.enabled ? "Some alerts couldn’t be scheduled." : "Couldn’t request permission. Try again.")
                    .foregroundStyle(.secondary)
                if alerts.enabled { Button("Retry scheduling") { alerts.refresh() } }
            }
        } header: {
            Text("Task alerts")
        } footer: {
            if alerts.preview {
                Text("Notifications are disabled in previews.")
            } else {
                Text("Alerts include reminders from synced tasks and hide task names. Turning them off here clears local alerts and keeps your saved reminder times.")
            }
        }
    }
}

extension View {
    func pocketTaskAlerts() -> some View { modifier(PocketAlertPresentation()) }
}

private struct PocketAlertPresentation: ViewModifier {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var alerts = PocketTaskAlerts.shared
    @State private var review: WorkItem?

    func body(content: Content) -> some View {
        content
            .onAppear { alerts.attach(store) }
            .onChange(of: phase) {
                if phase == .active { alerts.refresh() }
            }
            .onChange(of: store.now) { alerts.refillIfNeeded(store.now) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                // Reload floating civil days against the new local calendar.
                if alerts.enabled { store.attempt { try store.refresh() } }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let identifier = alerts.tapped, let task = alerts.currentTask(for: identifier) {
                    // Preserve a draft in any open editor. Expose the matching
                    // task when the person returns to the underlying workspace.
                    HStack {
                        Button {
                            store.tick()
                            review = alerts.currentTask(for: identifier)
                            alerts.tapped = nil
                        } label: {
                            Label { Text(verbatim: task.title).lineLimit(2) } icon: { Image(systemName: "bell.fill") }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }.accessibilityHint("Open the scheduled task")
                        Button { alerts.tapped = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }.accessibilityLabel("Dismiss reminder")
                    }
                    .padding(.horizontal).background(.bar)
                }
            }
            .sheet(item: $review) { task in PocketTaskEditor(task: task, isNew: false) }
    }
}
