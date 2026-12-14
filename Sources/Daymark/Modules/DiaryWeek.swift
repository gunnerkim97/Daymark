import SwiftUI
import DaymarkCore

extension Color {
    static var diaryInk: Color { .adaptive(0x854259, 0xE9A2B9) }
}

struct DiaryWeek: View {
    @EnvironmentObject var model: Workspace
    let selected: Date
    var small = false
    let open: (Date) -> Void

    var body: some View {
        let strip = DiaryStrip(around: selected, entries: model.items(DiaryEntry.self),
                               drafts: model.items(DiaryDraft.self), trailing: small)
        return HStack(spacing: small ? 3 : 7) {
            ForEach(strip.days) { mark in
                cell(mark)
            }
        }
    }

    private func cell(_ mark: DiaryStrip.Mark) -> some View {
        let date = mark.day
        let chosen = Calendar.current.isDate(selected, inSameDayAs: date)
        let today = Calendar.current.isDate(model.now, inSameDayAs: date)
        let state = mark.drafted ? (mark.saved ? "Saved entry and a draft" : "Draft") : mark.saved ? "Saved entry" : "No entry"
        let label = date.formatted(date: .complete, time: .omitted)
        let ink: Color = chosen ? .paper : .ink
        let tint: Color = chosen ? .paper : .diaryInk
        return Button { open(date) } label: {
            VStack(spacing: 3) {
                if small {
                    Text(date, format: .dateTime.weekday(.narrow))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(chosen ? .paper : .mutedInk)
                } else {
                    Text(date, format: .dateTime.weekday(.abbreviated))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(chosen ? .paper : .mutedInk)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(date, format: .dateTime.day())
                    .font(.system(size: small ? 14 : 19, weight: chosen ? .semibold : .medium)).monospacedDigit()
                    .foregroundStyle(ink)
                HStack(spacing: 3) {
                    if mark.saved { Circle().fill(tint).frame(width: 5, height: 5) }
                    if mark.drafted { Circle().strokeBorder(tint, lineWidth: 1.2).frame(width: 6, height: 6) }
                }.frame(height: 6)
            }
            .frame(maxWidth: .infinity).frame(height: small ? 58 : 66)
            .background(chosen ? Color.diaryInk : small ? .canvas : .paper,
                        in: RoundedRectangle(cornerRadius: small ? 8 : 12))
            .overlay {
                RoundedRectangle(cornerRadius: small ? 8 : 12)
                    .strokeBorder(today && !chosen ? Color.diaryInk : chosen || small ? .clear : .line, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label + "\n" + state)
            .accessibilityLabel(label).accessibilityValue(state)
            .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

struct DiaryWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        let today = model.now
        let key = DiaryDay.key(today)
        let saved = model.items(DiaryEntry.self).contains { $0.dayKey == key }
        let draft = model.items(DiaryDraft.self).contains { $0.entry.dayKey == key }
        let action = draft ? "Continue draft" : saved ? "Read today" : "Write today"
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Last seven days").font(.system(size: 14, weight: .semibold))
                Spacer()
                IconButton("Find a diary entry", "magnifyingglass") { model.go(.diary, section: .diaryFind) }
            }
            DiaryWeek(selected: today, small: true) { model.go(.diary, date: $0) }
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(Color.diaryInk).frame(width: 6, height: 6)
                    Text("Saved")
                }
                HStack(spacing: 5) {
                    Circle().strokeBorder(Color.diaryInk, lineWidth: 1.2).frame(width: 7, height: 7)
                    Text("Draft")
                }
            }.font(.callout).foregroundStyle(.mutedInk)
            Spacer(minLength: 0)
            HStack {
                Button(action, systemImage: draft || !saved ? "square.and.pencil" : "book") {
                    model.go(.diary, date: today)
                }.font(.system(size: 13, weight: .medium)).buttonStyle(.plain).foregroundStyle(Color.diaryInk)
                Spacer()
                IconButton("Writing suggestions for today", "text.bubble") {
                    model.go(.diary, date: today, section: .diarySuggestions)
                }
            }
        }
    }
}
