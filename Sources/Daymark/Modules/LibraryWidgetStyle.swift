import DaymarkCore
import SwiftUI

/// A filter lives inside the card. Selecting a count never changes the user's
/// saved view, the page's filters or a record in the workspace.
struct WidgetFilter: View {
    let title: String
    let count: Int
    let active: Bool
    let color: Color
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(count.formatted()).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            }.foregroundStyle(active ? color : .mutedInk)
                .lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 27)
                .background(active ? color.opacity(0.09) : .wash, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? color : .clear, lineWidth: 1.3))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityValue("\(count)")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct DecisionWidgetSnapshot: Sendable {
    struct Row: Identifiable, Sendable {
        let id: UUID
        let title: String
        let topic: String
        let version: Int
        let review: Date?
        let due: Bool
        let state: DecisionRecord.State
    }
    let latest: [Row]
    let latestCount: Int
    let due: [Row]
    let dueCount: Int

    init(notes: [Note], now: Date, calendar: Calendar) {
        let index = DecisionIndex(notes: notes)
        var latest = [Row](), due = [Row](), count = 0
        for note in index.latest {
            guard let record = note.decision else { continue }
            let ready = index.due(note, now: now, calendar: calendar)
            if ready { count += 1 }
            guard latest.count < 3 || (ready && due.count < 3) else { continue }
            let item = Row(id: note.id, title: note.title, topic: record.topic, version: record.number,
                           review: record.reviewOn, due: ready, state: index.state(of: note))
            if latest.count < 3 { latest.append(item) }
            if ready, due.count < 3 { due.append(item) }
        }
        self.latest = latest
        self.due = due
        latestCount = index.latest.count
        dueCount = count
    }
}

struct DecisionWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var onlyDue = false

    private struct Key: Equatable {
        let notes: UUID?
        let today: Date
        let calendar: Calendar
    }

    var body: some View {
        let calendar = Calendar.current
        let notes = model.items(Note.self)
        let key = Key(notes: model.stamp(Note.self), today: calendar.startOfDay(for: model.now), calendar: calendar)
        WidgetProjection(key: key, compute: { DecisionWidgetSnapshot(notes: notes, now: key.today, calendar: calendar) }) { value in
            if value.latest.isEmpty {
                Button { model.modal = .decision(DecisionDraft()) } label: {
                    EmptyPanel("Record a decision", symbol: "checkmark.seal",
                               message: "Keep the reasons and sources behind a choice.")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                GeometryReader { area in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            WidgetFilter(title: "Latest", count: value.latestCount, active: !onlyDue, color: .tide) {
                                onlyDue = false
                            }
                            WidgetFilter(title: "Review due", count: value.dueCount, active: onlyDue, color: .amber) {
                                onlyDue = true
                            }
                        }
                        if onlyDue && value.due.isEmpty {
                            Button { onlyDue = false } label: {
                                EmptyPanel("Reviews are up to date", symbol: "checkmark.circle",
                                           message: "Show the latest decisions.")
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        } else {
                            ForEach(onlyDue ? value.due : value.latest) { item in
                                row(item, wide: area.size.width > 430)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func row(_ item: DecisionWidgetSnapshot.Row, wide: Bool) -> some View {
        Button {
            model.openDecisions(item.id)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title).fontWeight(.medium)
                    HStack(spacing: 6) {
                        InfoTag(item.topic, color: .tide, dense: true)
                        if wide {
                            Text("Version \(item.version)").font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize()
                        }
                        status(item, wide: wide).fixedSize()
                    }
                }.lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.mutedInk)
            }.frame(height: 46).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(item.topic + "\n" + item.title)
            .accessibilityHint("Open decision history and evidence")
    }

    @ViewBuilder private func status(_ item: DecisionWidgetSnapshot.Row, wide: Bool) -> some View {
        switch item.state {
        case .current:
            if item.due { InfoTag("Review due", symbol: "calendar", color: .amber, dense: true) }
            else if let day = item.review {
                InfoTag(day.formatted(.dateTime.month(.abbreviated).day()), symbol: "calendar", color: .mutedInk, dense: true)
            } else if wide { InfoTag("Current", symbol: "checkmark.seal", color: .good, dense: true) }
        case .retired: InfoTag("Retired", symbol: "archivebox", color: .mutedInk, dense: true)
        case .unresolved: InfoTag("Unresolved", symbol: "exclamationmark.triangle", color: .amber, dense: true)
        case .replaced: InfoTag("Replaced", color: .mutedInk, dense: true)
        }
    }
}
